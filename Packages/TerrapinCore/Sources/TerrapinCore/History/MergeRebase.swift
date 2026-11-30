import Foundation

extension HistoryOperations {
    public struct MergeOptions: Equatable, Sendable {
        public enum FastForward: Equatable, Sendable {
            /// 早送りできるなら早送りする（`--ff`）。
            case allowed
            /// 早送りできてもマージコミットを作る（`--no-ff`）。
            case never
            /// 早送りできるときだけ取り込み、できなければ失敗する（`--ff-only`）。
            case only
        }

        public var fastForward: FastForward
        /// 変更を 1 つにまとめて索引に載せるだけで、コミットもマージ中の状態も作らない（`--squash`）。
        public var squash: Bool
        /// マージの結果をコミットせず、マージ中のまま止める（`--no-commit`）。
        public var noCommit: Bool
        /// マージコミットのメッセージ。nil は git が用意する既定のメッセージ。
        public var message: String?

        public init(fastForward: FastForward = .allowed, squash: Bool = false, noCommit: Bool = false, message: String? = nil) {
            self.fastForward = fastForward
            self.squash = squash
            self.noCommit = noCommit
            self.message = message
        }
    }

    public struct RebaseOptions: Equatable, Sendable {
        /// `fixup!` / `squash!` で始まるコミットを、対象のコミットの後ろへ自動で並べ替えてまとめる。
        /// git 2.43 以前は対話式でしか効かないため、指示を書き換えない対話式として実行する。
        public var autosquash: Bool
        /// ブランチの中のマージを保ったまま付け替える（`--rebase-merges`）。
        public var rebaseMerges: Bool

        public init(autosquash: Bool = false, rebaseMerges: Bool = false) {
            self.autosquash = autosquash
            self.rebaseMerges = rebaseMerges
        }
    }

    // MARK: - Merge

    static func mergeArguments(ref: String, options: MergeOptions) -> [String] {
        var arguments = ["merge", "--no-edit"]
        switch options.fastForward {
        case .allowed: arguments.append("--ff")
        case .never: arguments.append("--no-ff")
        case .only: arguments.append("--ff-only")
        }
        if options.squash { arguments.append("--squash") }
        if options.noCommit { arguments.append("--no-commit") }
        if let message = options.message { arguments += ["-m", message] }
        return arguments + ["--end-of-options", ref]
    }

    /// 現在のブランチに `ref` を取り込む。
    ///
    /// - Returns: 競合したら `.conflicted`。`noCommit` で止めたら `.paused(.merging)`。
    ///   `squash` は変更を索引に載せた時点で `.completed`（コミットは呼び出し側が行う）。
    /// - Throws: 競合以外の失敗（`ff-only` で早送りできない、作業ツリーの変更が上書きされる、など）は `GitError`。
    public func merge(ref: String, options: MergeOptions = MergeOptions()) async throws -> HistoryResult {
        try await runSequenced(Self.mergeArguments(ref: ref, options: options), startsNew: true)
    }

    /// マージを取りやめて、始める前の状態に戻す。
    public func mergeAbort() async throws {
        try await runner.run(["merge", "--abort"], in: root)
    }

    /// 競合を解決して索引に載せた後、マージコミットを作る。メッセージは git が用意したものを使う。
    public func mergeContinue() async throws -> HistoryResult {
        try await runSequenced(["merge", "--continue"], startsNew: false)
    }

    // MARK: - Rebase

    static func rebaseArguments(onto: String?, upstream: String, options: RebaseOptions) -> [String] {
        var arguments = ["rebase"]
        if options.autosquash {
            arguments += ["--interactive", "--autosquash"]
        } else {
            // 利用者の設定（rebase.autoSquash）で並びが変わらないようにする。
            arguments.append("--no-autosquash")
        }
        if options.rebaseMerges { arguments.append("--rebase-merges") }
        if let onto { arguments += ["--onto", onto] }
        return arguments + ["--end-of-options", upstream]
    }

    /// 現在のブランチの `upstream` より後のコミットを、`onto`（nil なら `upstream`）の上に付け替える。
    ///
    /// - Returns: 競合したら `.conflicted`。続きは `rebaseContinue()` / `rebaseSkip()` / `rebaseAbort()`。
    public func rebase(onto: String? = nil, upstream: String, options: RebaseOptions = RebaseOptions()) async throws -> HistoryResult {
        try await runSequenced(Self.rebaseArguments(onto: onto, upstream: upstream, options: options), startsNew: true)
    }

    /// 指示どおりに対話式リベースを行う。
    ///
    /// git が作る指示の一覧（todo）を、`plan` から作った一覧で丸ごと置き換える。置き換えは
    /// `GIT_SEQUENCE_EDITOR` に「用意したファイルを写す」コマンドを渡して行う。
    /// reword は、その後ろに「用意したメッセージでコミットし直す」exec の行を挟んで実現する。
    /// - Returns: 競合で止まったら `.conflicted`、edit で止まったら `.paused(.rebasing(…))`。
    /// - Throws: `plan` のコミットが `upstream..HEAD` のコミットとちょうど一致しない、最初の手順が
    ///   squash / fixup である、などのときは `HistoryError.invalidRebasePlan`（何もせずに投げる）。
    public func rebase(plan: RebasePlan) async throws -> HistoryResult {
        guard let firstKept = plan.steps.first(where: { $0.action != .drop }) else {
            throw HistoryError.invalidRebasePlan(reason: tr("残すコミットが 1 件もない"))
        }
        if firstKept.action == .squash || firstKept.action == .fixup {
            throw HistoryError.invalidRebasePlan(reason: tr("最初に残すコミットを squash / fixup にはできない"))
        }

        // 指示のコミットと、git が並べるコミットが一致することを確かめる（足りないコミットは
        // git が黙って消してしまうため）。--reapply-cherry-picks を付けるので、並ぶのは upstream..HEAD の
        // マージではないコミットすべて。
        var hashes: [String] = []
        for step in plan.steps { hashes.append(try await resolveCommit(step.commit)) }
        let listed = try await runner.run(
            ["rev-list", "--no-merges", "--end-of-options", plan.upstream + "..HEAD"], in: root, readOnly: true
        )
        let expected = String(decoding: listed.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
        guard Set(hashes).count == hashes.count else {
            throw HistoryError.invalidRebasePlan(reason: tr("同じコミットが 2 回以上ある"))
        }
        guard Set(hashes) == Set(expected) else {
            throw HistoryError.invalidRebasePlan(reason: tr("指示のコミットが \(plan.upstream)..HEAD のコミットと一致しない"))
        }

        let directory = try await rebaseWorkDirectory()
        try removeIfPresent(directory)
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let todo = try Self.writeTodo(plan: plan, hashes: hashes, directory: directory, gitPath: runner.gitPath)
            let editorRunner = Self.quietEditorRunner(runner, sequenceEditor: "cp " + Self.shellQuoted(todo))
            var arguments = ["rebase", "--interactive", "--reapply-cherry-picks", "--no-autosquash"]
            if let onto = plan.onto { arguments += ["--onto", onto] }
            arguments += ["--end-of-options", plan.upstream]
            let result = try await runSequenced(arguments, startsNew: true, using: editorRunner)
            try await cleanUpRebaseFilesIfFinished()
            return result
        } catch {
            // 元の失敗を伝えることを優先する。片付けの失敗は、次に片付けるとき（続行・中止の後）にまた試す。
            try? await cleanUpRebaseFilesIfFinished()
            throw error
        }
    }

    /// 競合を解決して索引に載せた後（または edit で止まった後）、リベースを続ける。
    public func rebaseContinue() async throws -> HistoryResult {
        let result = try await runSequenced(["rebase", "--continue"], startsNew: false)
        try await cleanUpRebaseFilesIfFinished()
        return result
    }

    /// 止まっているコミットを取り込まずに、リベースを続ける。
    public func rebaseSkip() async throws -> HistoryResult {
        let result = try await runSequenced(["rebase", "--skip"], startsNew: false)
        try await cleanUpRebaseFilesIfFinished()
        return result
    }

    /// リベースを取りやめて、始める前のブランチに戻す。
    public func rebaseAbort() async throws {
        try await runner.run(["rebase", "--abort"], in: root)
        try await cleanUpRebaseFilesIfFinished()
    }

    /// 指示とメッセージのファイルを置く場所。リベースが止まって続行するときにも読まれるので、
    /// 一時フォルダではなくリポジトリの `.git` の中（作業ツリーごとの場所）に置く。
    func rebaseWorkDirectory() async throws -> String {
        let name = "terrapin-rebase"
        guard let path = try await gitPaths([name])[name] else { throw LogParseError(record: name) }
        return path
    }

    /// リベースが終わっていたら（続行中でなければ）、用意したファイルを消す。
    func cleanUpRebaseFilesIfFinished() async throws {
        if case .rebasing = try await state() { return }
        try removeIfPresent(try await rebaseWorkDirectory())
    }

    private func removeIfPresent(_ path: String) throws {
        if FileManager.default.fileExists(atPath: path) { try FileManager.default.removeItem(atPath: path) }
    }

    /// 指示の一覧とメッセージのファイルを書き、指示のファイルのパスを返す。
    static func writeTodo(plan: RebasePlan, hashes: [String], directory: String, gitPath: String) throws -> String {
        var messages: [Int: String] = [:]
        for (index, step) in plan.steps.enumerated() {
            guard case .reword(let message) = step.action else { continue }
            let file = directory + "/message-\(index).txt"
            try Data(message.utf8).write(to: URL(fileURLWithPath: file))
            messages[index] = file
        }
        let todo = directory + "/todo"
        let text = todoText(plan: plan, hashes: hashes, messageFiles: messages, gitPath: gitPath)
        try Data(text.utf8).write(to: URL(fileURLWithPath: todo))
        return todo
    }

    /// 指示の一覧の本文。`messageFiles` は手順の番号 → reword のメッセージを書いたファイル。
    static func todoText(plan: RebasePlan, hashes: [String], messageFiles: [Int: String], gitPath: String) -> String {
        var lines: [String] = []
        for (index, step) in plan.steps.enumerated() {
            let hash = hashes[index]
            switch step.action {
            case .pick: lines.append("pick " + hash)
            case .squash: lines.append("squash " + hash)
            case .fixup: lines.append("fixup " + hash)
            case .edit: lines.append("edit " + hash)
            case .drop: lines.append("drop " + hash)
            case .reword:
                lines.append("pick " + hash)
                if let file = messageFiles[index] {
                    // 直前に取り込んだコミットを、用意したメッセージで作り直す。エディタは開かない。
                    lines.append(
                        "exec " + shellQuoted(gitPath) + " commit --amend --allow-empty --cleanup=whitespace -F "
                            + shellQuoted(file)
                    )
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
