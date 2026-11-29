import Foundation

/// git で管理しているファイルの削除・移動・名前変更。
public struct TrackedFileService: Sendable {
    private let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// 削除する（`git rm`）。
    /// - Parameters:
    ///   - paths: リポジトリの最上位からの相対パス。
    ///   - keepWorkingCopy: true なら追跡をやめるだけでファイルは残す（`--cached`）。
    ///   - recursive: フォルダを対象にする（`-r`）。
    ///   - force: 変更済み・ステージ済みでも削除する（`-f`）。変更は失われる。
    public func remove(
        root: String, paths: [String], keepWorkingCopy: Bool = false, recursive: Bool = false, force: Bool = false
    ) async throws {
        guard !paths.isEmpty else { throw ToolsInputError("対象のパスが指定されていません") }
        var arguments = ["rm"]
        if keepWorkingCopy { arguments.append("--cached") }
        if recursive { arguments.append("-r") }
        if force { arguments.append("-f") }
        arguments.append("--")
        arguments += try paths.map { try ToolsSupport.requirePath($0, label: "対象のパス") }
        try await runner.run(arguments, in: root)
    }

    /// 移動・名前変更する（`git mv`）。移動先が既にあれば失敗する。
    public func move(root: String, from: String, to: String) async throws {
        _ = try ToolsSupport.requirePath(from, label: "元のパス")
        _ = try ToolsSupport.requirePath(to, label: "移動先のパス")
        try await runner.run(["mv", "--", from, to], in: root)
    }

    /// 大文字小文字だけを変える名前変更（`readme.md` → `README.md`）。
    /// 大文字小文字を区別しないファイルシステム（macOS の既定）では、直接 `git mv` すると
    /// 「移動先が既にある」として失敗するので、同じフォルダの一時的な名前を経由して 2 回に分けて移す。
    /// 2 回目が失敗したときは、元の名前に戻してからエラーを投げる。
    public func renameChangingCaseOnly(root: String, from: String, to: String) async throws {
        _ = try ToolsSupport.requirePath(from, label: "元のパス")
        _ = try ToolsSupport.requirePath(to, label: "新しいパス")
        guard from != to, from.caseInsensitiveCompare(to) == .orderedSame else {
            throw ToolsInputError("大文字小文字だけが違う名前を指定してください: \(from) → \(to)")
        }
        let temporary = from + ".terrapin-rename-" + UUID().uuidString
        try await runner.run(["mv", "--", from, temporary], in: root)
        do {
            try await runner.run(["mv", "--", temporary, to], in: root)
        } catch {
            _ = try? await runner.run(["mv", "--", temporary, from], in: root)
            throw error
        }
    }
}
