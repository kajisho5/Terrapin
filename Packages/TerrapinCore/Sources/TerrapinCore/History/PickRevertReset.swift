import Foundation

extension HistoryOperations {
    public struct CherryPickOptions: Equatable, Sendable {
        /// メッセージの末尾に「(cherry picked from commit …)」を書き足す（`-x`）。
        public var recordOrigin: Bool
        /// マージコミットを取り込むとき、どの親との差を取り込むか（1 から数える。`-m`）。
        /// マージコミットを渡すときは必須で、そうでないときは nil にする。
        public var mainline: Int?

        public init(recordOrigin: Bool = false, mainline: Int? = nil) {
            self.recordOrigin = recordOrigin
            self.mainline = mainline
        }
    }

    public struct RevertOptions: Equatable, Sendable {
        /// マージコミットを打ち消すとき、どの親の側に戻すか（1 から数える。`-m`）。
        public var mainline: Int?

        public init(mainline: Int? = nil) {
            self.mainline = mainline
        }
    }

    /// reset でどこまで戻すか。
    public enum ResetMode: Equatable, Sendable {
        /// ブランチの先端だけを動かす。索引と作業ツリーはそのまま（変更はステージ済みとして残る）。
        case soft
        /// ブランチの先端と索引を動かす。作業ツリーはそのまま（変更は未ステージとして残る）。
        case mixed
        /// ブランチの先端・索引・作業ツリーをすべて合わせる。
        case hard
        /// ブランチの先端と索引を動かし、作業ツリーは戻す先との差のあるファイルだけを書き換える（`--keep`）。
        /// まだコミットしていない変更は残す。その変更のあるファイルが、戻す先との差のあるファイルと重なるときは、
        /// git が何もせずに止める（`HistoryError.resetKeepBlocked`）。
        case keep
    }

    // MARK: - Cherry-pick

    static func cherryPickArguments(_ commits: [String], options: CherryPickOptions) -> [String] {
        var arguments = ["cherry-pick"]
        if options.recordOrigin { arguments.append("-x") }
        if let mainline = options.mainline { arguments += ["-m", String(mainline)] }
        return arguments + ["--end-of-options"] + commits
    }

    /// コミットを渡した順に、現在のブランチへ取り込む。
    /// - Returns: 競合したら `.conflicted`。続きは `cherryPickContinue()` / `cherryPickSkip()` / `cherryPickAbort()`。
    /// - Throws: 取り込んだ結果が空になったときなどは `GitError`（途中の状態は残る）。
    public func cherryPick(_ commits: [String], options: CherryPickOptions = CherryPickOptions()) async throws -> HistoryResult {
        try await runSequenced(Self.cherryPickArguments(commits, options: options), startsNew: true)
    }

    public func cherryPickContinue() async throws -> HistoryResult {
        try await runSequenced(["cherry-pick", "--continue"], startsNew: false)
    }

    public func cherryPickSkip() async throws -> HistoryResult {
        try await runSequenced(["cherry-pick", "--skip"], startsNew: false)
    }

    public func cherryPickAbort() async throws {
        try await runner.run(["cherry-pick", "--abort"], in: root)
    }

    // MARK: - Revert（コミットの打ち消し）

    static func revertArguments(_ commits: [String], options: RevertOptions) -> [String] {
        var arguments = ["revert", "--no-edit"]
        if let mainline = options.mainline { arguments += ["-m", String(mainline)] }
        return arguments + ["--end-of-options"] + commits
    }

    /// コミットの変更を打ち消すコミットを、渡した順に作る。メッセージは git の既定のもの。
    public func revert(_ commits: [String], options: RevertOptions = RevertOptions()) async throws -> HistoryResult {
        try await runSequenced(Self.revertArguments(commits, options: options), startsNew: true)
    }

    public func revertContinue() async throws -> HistoryResult {
        try await runSequenced(["revert", "--continue"], startsNew: false)
    }

    public func revertSkip() async throws -> HistoryResult {
        try await runSequenced(["revert", "--skip"], startsNew: false)
    }

    public func revertAbort() async throws {
        try await runner.run(["revert", "--abort"], in: root)
    }

    // MARK: - Reset

    /// 現在のブランチの先端を `target` に動かす。
    ///
    /// `.hard` は、まだコミットしていない変更（索引と作業ツリーの、追跡しているファイルの変更）を
    /// 捨てる。捨てた変更はどこにも記録されないので、取り消せない（動かす前の先端は reflog に残るが、
    /// コミットしていなかった変更は戻らない）。呼び出し側で必ず確認してから使うこと。
    ///
    /// `.keep` は、まだコミットしていない変更のあるファイルが、現在の先端と `target` の差のあるファイルと重なると、
    /// git が何も変えずに止める（https://git-scm.com/docs/git-reset の `--keep` と DISCUSSION の表）。
    /// そのときは重なったファイルを調べて `HistoryError.resetKeepBlocked` を投げる。重なりが見つからない失敗は `GitError` のまま。
    public func reset(to target: String, mode: ResetMode) async throws {
        // reset は `--end-of-options` を受け付けないので、先にハッシュにしてから渡す
        // （`-` で始まる名前をオプションと取り違えさせないため）。末尾の `--` はパスとの取り違えを防ぐ。
        let hash = try await resolveCommit(target)
        let flag: String
        switch mode {
        case .soft: flag = "--soft"
        case .mixed: flag = "--mixed"
        case .hard: flag = "--hard"
        case .keep: flag = "--keep"
        }
        if mode == .keep {
            // `reset --keep` は索引を読み直さない。中身が同じで時刻だけ変わったファイル（保存し直しただけ、など）があると
            // "Entry ... not uptodate. Cannot merge." で止まるので、先に索引の時刻の情報を読み直す。
            // 読み直しが失敗しても（未マージの項目があるときなど）、判断は続く reset に任せる。失敗の理由は reset が出す。
            do {
                try await runner.run(["update-index", "-q", "--refresh"], in: root)
            } catch let error as GitError where error.kind != .launchFailed {}
        }
        do {
            try await runner.run(["reset", "-q", flag, hash, "--"], in: root)
        } catch let error as GitError where mode == .keep && error.kind != .launchFailed {
            let paths = try await keepOverlap(target: hash)
            if paths.isEmpty { throw error }
            throw HistoryError.resetKeepBlocked(paths: paths, underlying: error)
        }
    }

    /// Keep で止まる原因になるファイル: まだコミットしていない変更（索引・作業ツリー・未追跡・未マージ）のあるファイルのうち、
    /// 現在の先端と `target` の差に入っているもの。並びはパスの順。
    func keepOverlap(target: String) async throws -> [String] {
        let diff = try await runner.run(
            // target は `resolveCommit` 済みのハッシュなので、オプションと取り違えられない。
            ["diff", "--name-only", "-z", "--no-renames", "HEAD", target, "--"], in: root, readOnly: true
        )
        let differing = Set(String(decoding: diff.stdout, as: UTF8.self).split(separator: "\0").map(String.init))
        guard !differing.isEmpty else { return [] }
        let status = try await runner.run(
            ["status", "--porcelain=v2", "-z", "-uall", "--ignored=no", "--no-renames"], in: root, readOnly: true
        )
        var local = Set<String>()
        for entry in try StatusParser.parse(status.stdout).entries {
            local.insert(entry.path)
            if let original = entry.originalPath { local.insert(original) }
        }
        return differing.intersection(local).sorted()
    }
}
