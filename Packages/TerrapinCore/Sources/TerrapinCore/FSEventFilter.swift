import Foundation

/// ファイル監視の通知のうち、状態の再計算が必要なものを選ぶ。
public enum FSEventFilter {
    /// - Parameter relativePath: リポジトリの最上位からの相対パス。
    ///
    /// `.git` の中は、ブランチ・索引・参照の変化だけを見る。オブジェクトやログ、ロックファイルまで見ると、
    /// git 自身の書き込みで再計算が繰り返し起きる。作業ツリー側は `*.lock` という名前でも対象にする
    /// （依存関係のロックファイルは追跡対象のため）。
    public static func isRelevant(relativePath: String) -> Bool {
        guard relativePath == ".git" || relativePath.hasPrefix(".git/") else { return true }
        if relativePath.hasSuffix(".lock") { return false }
        if relativePath == ".git/HEAD" || relativePath == ".git/index" { return true }
        if relativePath == ".git/refs" || relativePath.hasPrefix(".git/refs/") { return true }
        if relativePath == ".git/packed-refs" || relativePath == ".git/MERGE_HEAD" { return true }
        return false
    }

    /// 監視が返した絶対パスを相対パスにする。最上位の外なら nil。
    /// macOS は `/private` を前に付けた実体のパスを返すことがあるため、それも受け付ける。
    public static func relativePath(of eventPath: String, root: String) -> String? {
        let path = eventPath.precomposedStringWithCanonicalMapping
        for base in [root, "/private" + root] {
            if path == base { return "" }
            if path.hasPrefix(base + "/") { return String(path.dropFirst(base.count + 1)) }
        }
        return nil
    }

    /// 通知されたパスの中に、再計算が必要なものが 1 つでもあるか。
    /// 最上位の外として届いたものは、取りこぼしを避けるため「必要」と扱う。
    public static func needsRefresh(eventPaths: [String], root: String) -> Bool {
        eventPaths.contains { path in
            guard let relative = relativePath(of: path, root: root) else { return true }
            return isRelevant(relativePath: relative)
        }
    }
}
