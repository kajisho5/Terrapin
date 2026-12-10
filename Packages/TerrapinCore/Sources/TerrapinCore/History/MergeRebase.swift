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
        /// 戦略（`-s`）。nil は何も付けない（git の既定。今までと同じ引数）。
        public var strategy: MergeStrategy?
        /// 戦略のオプション（`-X`）。並べた順に付ける。空なら何も付けない。
        public var strategyOptions: [MergeStrategyOption]

        public init(
            fastForward: FastForward = .allowed, squash: Bool = false, noCommit: Bool = false, message: String? = nil,
            strategy: MergeStrategy? = nil, strategyOptions: [MergeStrategyOption] = []
        ) {
            self.fastForward = fastForward
            self.squash = squash
            self.noCommit = noCommit
            self.message = message
            self.strategy = strategy
            self.strategyOptions = strategyOptions
        }
    }

    public struct RebaseOptions: Equatable, Sendable {
        /// `fixup!` / `squash!` で始まるコミットを、対象のコミットの後ろへ自動で並べ替えてまとめる。
        /// git 2.43 以前は対話式でしか効かないため、指示を書き換えない対話式として実行する。
        public var autosquash: Bool
        /// ブランチの中のマージを保ったまま付け替える。true は `--rebase-merges`、false は `--no-rebase-merges`
        /// （利用者の設定 `rebase.rebaseMerges` より優先）、nil は何も付けない（設定があれば、それに従う）。
        /// `--no-rebase-merges` は 2.18 の `--rebase-merges` と一緒に受け付けられる（オプションの読み方が `--no-` の形を
        /// 認める作り。git 2.39.5 で試した）。文書に載ったのは 2.41.0（`rebase.rebaseMerges` の設定と同時）。
        public var rebaseMerges: Bool?
        /// 載せ替える範囲を指しているほかのブランチも一緒に動かす（`--update-refs`。git 2.38 以降）。
        /// true は `--update-refs`、false は `--no-update-refs`（利用者の設定 `rebase.updateRefs` より優先）、
        /// nil は何も付けない（2.38 より前の git はこの指定を知らないので、付けると失敗する）。
        public var updateRefs: Bool?

        public init(autosquash: Bool = false, rebaseMerges: Bool? = nil, updateRefs: Bool? = nil) {
            self.autosquash = autosquash
            self.rebaseMerges = rebaseMerges
            self.updateRefs = updateRefs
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
        if let strategy = options.strategy { arguments += ["-s", strategy.name] }
        for option in options.strategyOptions { arguments += ["-X", option.argument] }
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
        if let rebaseMerges = options.rebaseMerges { arguments.append(rebaseMerges ? "--rebase-merges" : "--no-rebase-merges") }
        if let updateRefs = options.updateRefs { arguments.append(updateRefs ? "--update-refs" : "--no-update-refs") }
        if let onto { arguments += ["--onto", onto] }
        return arguments + ["--end-of-options", upstream]
    }

    // MARK: - 上に積んだブランチ（--update-refs）

    /// 利用者の設定 `rebase.updateRefs` が真か（画面の選択肢の初めの値に使う）。設定が無ければ false。
    public func rebaseUpdateRefsConfigured() async throws -> Bool {
        do {
            let result = try await runner.run(["config", "--type=bool", "--get", "rebase.updateRefs"], in: root, readOnly: true)
            return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "true"
        } catch let error as GitError where error.exitCode == 1 {
            // 設定が無いとき、git config --get は終了コード 1 で何も出さない。
            return false
        }
    }

    /// `git rebase --update-refs <upstream>` が一緒に動かすブランチ（載せ替える順。同じコミットなら名前の順）。
    ///
    /// git と同じ決まりで選ぶ（sequencer.c の `todo_list_add_update_ref_commands`）: 載せ替えるコミット
    /// （`upstream..HEAD` のうちマージでないもの）を指している `refs/heads/` のブランチで、現在のブランチと、
    /// どこかのワークツリーで開いているブランチは除く。
    /// 対話式でない Rebase では、載せ替え先にすでに同じ変更があるコミットを git が飛ばすので、そのコミットだけを
    /// 指しているブランチは実際には動かない（ここでは区別しない）。
    public func stackedBranches(upstream: String) async throws -> [StackedBranch] {
        let listed = try await runner.run(
            ["rev-list", "--no-merges", "--reverse", "--end-of-options", upstream + "..HEAD"], in: root, readOnly: true
        )
        let order = String(decoding: listed.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
        guard !order.isEmpty else { return [] }
        var position: [String: Int] = [:]
        for (index, hash) in order.enumerated() { position[hash] = index }
        // ワークツリーで開いているブランチは、パスそのものではなく「開いているか」だけを受け取る（パスに改行があっても壊れない）。
        let refs = try await runner.run(
            ["for-each-ref", "--format=%(objectname) %(if)%(worktreepath)%(then)1%(else)0%(end) %(refname)", "refs/heads"],
            in: root, readOnly: true
        )
        return Self.parseStackedBranches(String(decoding: refs.stdout, as: UTF8.self), position: position)
    }

    /// `stackedBranches` の for-each-ref の出力（`<ハッシュ> <開いていれば 1> <参照名>` の行）を読む。
    static func parseStackedBranches(_ text: String, position: [String: Int]) -> [StackedBranch] {
        var found: [(order: Int, branch: StackedBranch)] = []
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, fields[1] == "0", fields[2].hasPrefix("refs/heads/") else { continue }
            let hash = String(fields[0])
            guard let order = position[hash] else { continue }
            found.append((order, StackedBranch(name: String(fields[2].dropFirst("refs/heads/".count)), commit: hash)))
        }
        return found.sorted { ($0.order, $0.branch.name) < ($1.order, $1.branch.name) }.map(\.branch)
    }

    // MARK: - マージを保つ（--rebase-merges）

    /// 利用者の設定 `rebase.rebaseMerges` が `--rebase-merges` を付ける値か（画面の選択肢の初めの値に使う）。設定が無ければ false。
    /// 設定は 2.41.0 から（Documentation/config/rebase.txt が v2.41.0 で足された）。それより前の git は設定を読まないので、
    /// 呼び出し側がバージョンを確かめる（`GitFeature.rebaseMergesConfig`）。
    public func rebaseMergesConfigured() async throws -> Bool {
        do {
            let result = try await runner.run(
                ["config", "--type=bool", "--get", "rebase.rebaseMerges"], in: root, readOnly: true
            )
            return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "true"
        } catch let error as GitError where error.exitCode == 1 {
            // 設定が無いとき、git config --get は終了コード 1 で何も出さない。
            return false
        } catch let error as GitError {
            // 値は真偽のほかに rebase-cousins・no-rebase-cousins を取り、そのときは --rebase-merges を付けるのと同じ
            // （git の builtin/rebase.c と文書）。--type=bool はこの 2 つで失敗するので、そのまま読み直して確かめる。
            // それ以外の値なら、git 自身も Rebase を始めずに失敗するので、元の失敗を伝える。
            let raw = try await runner.run(["config", "--get", "rebase.rebaseMerges"], in: root, readOnly: true)
            guard Self.isRebaseMergesMode(String(decoding: raw.stdout, as: UTF8.self)) else { throw error }
            return true
        }
    }

    /// `rebase.rebaseMerges` の真偽でない値のうち、git が受け付けるもの（`--rebase-merges=<mode>` の mode）か。
    static func isRebaseMergesMode(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value == "rebase-cousins" || value == "no-rebase-cousins"
    }

    /// `upstream..HEAD` のコミット（マージも含む）を、親が子より先に来る順（`git rev-list --topo-order --reverse`）で返す。
    /// マージを保つ Rebase の一覧の並び（表示だけに使う）。
    public func rebaseTopologicalOrder(upstream: String) async throws -> [String] {
        let listed = try await runner.run(
            ["rev-list", "--topo-order", "--reverse", "--end-of-options", upstream + "..HEAD"], in: root, readOnly: true
        )
        return String(decoding: listed.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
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
            // 指示を丸ごと置き換えるので、git が足す update-ref の行も消える。一緒に動かすブランチは、こちらの指示に書く。
            var stacked: [StackedBranch] = []
            if plan.updateRefs == true { stacked = try await stackedBranches(upstream: plan.upstream) }
            let todo = try Self.writeTodo(
                plan: plan, hashes: hashes, directory: directory, gitPath: runner.gitPath, stackedBranches: stacked
            )
            let editorRunner = Self.quietEditorRunner(runner, sequenceEditor: "cp " + Self.shellQuoted(todo))
            var arguments = ["rebase", "--interactive", "--reapply-cherry-picks", "--no-autosquash"]
            if let updateRefs = plan.updateRefs { arguments.append(updateRefs ? "--update-refs" : "--no-update-refs") }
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
    static func writeTodo(
        plan: RebasePlan, hashes: [String], directory: String, gitPath: String, stackedBranches: [StackedBranch] = []
    ) throws -> String {
        var messages: [Int: String] = [:]
        for (index, step) in plan.steps.enumerated() {
            guard case .reword(let message) = step.action else { continue }
            let file = directory + "/message-\(index).txt"
            try Data(message.utf8).write(to: URL(fileURLWithPath: file))
            messages[index] = file
        }
        let todo = directory + "/todo"
        let text = todoText(
            plan: plan, hashes: hashes, messageFiles: messages, gitPath: gitPath, stackedBranches: stackedBranches
        )
        try Data(text.utf8).write(to: URL(fileURLWithPath: todo))
        return todo
    }

    /// 指示の一覧の本文。`messageFiles` は手順の番号 → reword のメッセージを書いたファイル。
    ///
    /// `stackedBranches` のブランチは、指していたコミットの手順の後ろに `update-ref` の行を書く（git の `--update-refs` と同じ行）。
    /// そのコミットにまとめる squash / fixup が続くときは、その後ろに書く（git が autosquash で並べ替えたときと同じ位置。
    /// まとめた後のコミットをブランチが指す）。Drop にしたコミットを指していたブランチは、その位置の直前のコミットを指す。
    static func todoText(
        plan: RebasePlan, hashes: [String], messageFiles: [Int: String], gitPath: String, stackedBranches: [StackedBranch] = []
    ) -> String {
        var refsByCommit: [String: [String]] = [:]
        for branch in stackedBranches { refsByCommit[branch.commit, default: []].append(branch.refName) }
        var lines: [String] = []
        /// まだ書いていない update-ref の行（後ろに squash / fixup が続く間は持ち越す）。
        var pendingRefs: [String] = []
        for (index, step) in plan.steps.enumerated() {
            let hash = hashes[index]
            if step.action != .squash && step.action != .fixup {
                lines += pendingRefs.map { "update-ref " + $0 }
                pendingRefs = []
            }
            defer { pendingRefs += refsByCommit[hash] ?? [] }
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
        lines += pendingRefs.map { "update-ref " + $0 }
        return lines.joined(separator: "\n") + "\n"
    }
}
