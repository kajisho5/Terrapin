import Foundation

/// 監視フォルダを追加してよいかの判定。
/// 監視フォルダ同士が入れ子になると Finder 拡張の片方が働かないため、追加前に弾く。
public enum WatchedFolderRules {
    public enum Verdict: Equatable {
        case ok
        case duplicate
        /// 追加しようとしたフォルダが、既存のフォルダの中にある。
        case insideExisting(String)
        /// 追加しようとしたフォルダが、既存のフォルダを中に含む。
        case containsExisting(String)
        /// ルート（/）は他アプリのバッジと衝突するため不可。
        case rootNotAllowed
    }

    /// - Parameters: どちらも正規化済みの絶対パス。
    public static func check(adding candidate: String, existing: [String]) -> Verdict {
        let new = trimmed(candidate)
        if new.isEmpty { return .rootNotAllowed }
        for current in existing {
            let old = trimmed(current)
            if new == old { return .duplicate }
            if new.hasPrefix(old + "/") { return .insideExisting(current) }
            if old.hasPrefix(new + "/") { return .containsExisting(current) }
        }
        return .ok
    }

    private static func trimmed(_ path: String) -> String {
        var result = path
        while result.hasSuffix("/") { result.removeLast() }
        return result
    }
}
