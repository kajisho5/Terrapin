import Foundation

public enum RepositoryLocator {
    /// パスを含むリポジトリの最上位を探す。`.git` はフォルダのほか、ファイルの場合もある（worktree・submodule）。
    /// - Parameter path: 正規化済みの絶対パス。
    public static func findRoot(
        for path: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String? {
        var current = path
        while true {
            let marker = current == "/" ? "/.git" : current + "/.git"
            if exists(marker) { return current }
            if current == "/" || current.isEmpty { return nil }
            current = (current as NSString).deletingLastPathComponent
        }
    }
}
