import Foundation

/// 途中で止まりうる操作（merge・rebase・cherry-pick・revert）の結果。
///
/// 競合は失敗ではなく通常の途中経過なので、例外ではなくこの値で返す。
public enum HistoryResult: Equatable, Sendable {
    /// 最後まで終わった。
    case completed
    /// 競合で止まった。未マージのファイル（リポジトリの最上位からの相対パス）の一覧つき。
    case conflicted([String])
    /// 競合はないが途中で止まった（リベースの edit、`--no-commit` のマージなど）。止まった時点の状態つき。
    case paused(RepositoryState)
}

/// 履歴を作り替える操作で、git の失敗とは別に起きるもの。
public enum HistoryError: Error, Equatable, Sendable {
    /// マージ済みでないブランチを force なしで消そうとした。消すには force が要る。
    case branchNotFullyMerged(branch: String, underlying: GitError)
    /// 対話式リベースの指示が実行できない形になっている。`reason` は開発者向けの説明。
    case invalidRebasePlan(reason: String)
    /// Reset（Keep）が、まだコミットしていない変更と、戻す先との差が重なるために止まった。何も変わっていない。
    /// `paths` は重なったファイル（リポジトリの最上位からの相対パス）。
    case resetKeepBlocked(paths: [String], underlying: GitError)
}

/// 1 つのリポジトリ（作業ツリー）に対する、履歴を作り替える操作と参照の管理。
///
/// git のエディタは開かない設定で実行する（`GIT_EDITOR` などを `:` にする。git はこの値を
/// 「何もしない」として扱い、用意されたメッセージをそのまま使う）。
public struct HistoryOperations: Equatable, Sendable {
    /// リポジトリの最上位（正規化済みの絶対パス）。
    public let root: String
    /// エディタを開かない設定を加えた runner。
    public let runner: GitRunner

    public init(root: String, runner: GitRunner) {
        self.root = root
        self.runner = Self.quietEditorRunner(runner)
    }

    public static func == (lhs: HistoryOperations, rhs: HistoryOperations) -> Bool {
        lhs.root == rhs.root && lhs.runner.gitPath == rhs.runner.gitPath
            && lhs.runner.baseEnvironment == rhs.runner.baseEnvironment
    }

    /// エディタが開いて止まらないよう、環境変数を差し替えた runner を作る。
    static func quietEditorRunner(_ runner: GitRunner, sequenceEditor: String = ":") -> GitRunner {
        var environment = runner.baseEnvironment
        environment["GIT_EDITOR"] = ":"
        environment["GIT_SEQUENCE_EDITOR"] = sequenceEditor
        environment["GIT_MERGE_AUTOEDIT"] = "no"
        return GitRunner(gitPath: runner.gitPath, environment: environment)
    }

    // MARK: - 状態

    /// いま途中になっている操作。
    ///
    /// worktree や submodule では `.git` がフォルダではないので、目印の場所は git に尋ねる。
    public func state() async throws -> RepositoryState {
        let paths = try await gitPaths(RepositoryState.markerNames)
        return RepositoryState.detect(markers: paths)
    }

    /// 未マージ（競合中）のファイルの一覧。`git status --porcelain=v2` の `u` の行から取る。
    public func conflictedPaths() async throws -> [String] {
        let result = try await runner.run(
            ["status", "--porcelain=v2", "-z", "--untracked-files=no", "--ignored=no"], in: root, readOnly: true
        )
        return try StatusParser.parse(result.stdout).entries.filter { $0.state == .conflict }.map(\.path)
    }

    /// `.git` の中の場所（`git rev-parse --git-path`）を絶対パスで返す。
    func gitPaths(_ names: [String]) async throws -> [String: String] {
        var arguments = ["rev-parse", "--path-format=absolute"]
        for name in names { arguments += ["--git-path", name] }
        let result = try await runner.run(arguments, in: root, readOnly: true)
        let lines = String(decoding: result.stdout, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= names.count else {
            throw LogParseError(record: String(decoding: result.stdout.prefix(200), as: UTF8.self))
        }
        var paths: [String: String] = [:]
        for (index, name) in names.enumerated() { paths[name] = lines[index] }
        return paths
    }

    /// 名前をコミットの完全なハッシュにする。`-` で始まる名前もオプションと取り違えない。
    func resolveCommit(_ name: String) async throws -> String {
        let result = try await runner.run(
            ["rev-parse", "--verify", "--end-of-options", name + "^{commit}"], in: root, readOnly: true
        )
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 途中で止まりうる操作の実行

    /// 途中で止まりうる操作を実行し、結果を `HistoryResult` にまとめる。
    ///
    /// 競合の判定は git の文面ではなく、実行後の索引に未マージのファイルがあるかで行う。
    /// - Parameter startsNew: 新しく操作を始める実行か（続行・スキップは false）。始める実行では、
    ///   前から残っていた競合や途中の操作を、この実行の結果と取り違えないよう先に記録しておく。
    /// - Throws: 競合ではない失敗は `GitError` をそのまま投げる（空になったコミットで止まった場合など。
    ///   そのときも途中の状態は残るので、呼び出し側は `state()` で確かめられる）。
    func runSequenced(_ arguments: [String], startsNew: Bool, using runner: GitRunner? = nil) async throws -> HistoryResult {
        let runner = runner ?? self.runner
        var before = RepositoryState.normal
        var hadConflicts = false
        if startsNew {
            before = try await state()
            hadConflicts = !(try await conflictedPaths()).isEmpty
        }
        do {
            try await runner.run(arguments, in: root)
        } catch let error as GitError where error.kind != .launchFailed {
            if !hadConflicts {
                let conflicts = try await conflictedPaths()
                if !conflicts.isEmpty { return .conflicted(conflicts) }
            }
            throw error
        }
        let after = try await state()
        return after == .normal || after == before ? .completed : .paused(after)
    }

    /// シェルのコマンドに 1 語として埋め込めるように、単一引用符で囲む。
    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
