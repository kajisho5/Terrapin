import Foundation

extension HistoryOperations {
    /// 競合したファイルで、どちらの側の内容を採用するか。
    public enum ConflictSide: Equatable, Sendable {
        /// `--ours`（リベース中は載せ替え先の側）。
        case ours
        /// `--theirs`（リベース中は載せ替えている自分のコミットの側）。
        case theirs
    }

    /// パスを、パターンではなく名前そのものとして渡す形にする（`*` や `[` を含む名前のため）。
    static func literalPathspec(_ path: String) -> String {
        ":(literal)" + path
    }

    static func takeSideArguments(_ side: ConflictSide, path: String) -> [String] {
        ["checkout", side == .ours ? "--ours" : "--theirs", "--", literalPathspec(path)]
    }

    static func markResolvedArguments(path: String) -> [String] {
        ["add", "--", literalPathspec(path)]
    }

    /// 競合したファイルを片方の側の内容で置き換え、解決済みにする（`git checkout --ours/--theirs` と `git add`）。
    /// - Throws: その側にファイルが無い（片方で削除されている）ときなどは `GitError`。
    public func takeSide(_ side: ConflictSide, path: String) async throws {
        try await runner.run(Self.takeSideArguments(side, path: path), in: root)
        try await runner.run(Self.markResolvedArguments(path: path), in: root)
    }

    /// 手で直したファイルを解決済みにする（`git add`）。
    public func markResolved(path: String) async throws {
        try await runner.run(Self.markResolvedArguments(path: path), in: root)
    }
}
