import Foundation
import TerrapinIPC

/// ある時点のリポジトリの状態。パスからバッジを引ける。
public struct RepoSnapshot: Equatable, Sendable {
    /// リポジトリの最上位（正規化済みの絶対パス）。
    public let root: String
    public let branch: String?
    /// 相対パス → バッジ。最上位は空文字。
    public let badges: [String: BadgeState]
    /// 未追跡・無視のフォルダ。配下のパスはこの状態を引き継ぐ。
    public let inheritedDirectories: [String: BadgeState]

    public init(root: String, branch: String?, badges: [String: BadgeState], inheritedDirectories: [String: BadgeState]) {
        self.root = root
        self.branch = branch
        self.badges = badges
        self.inheritedDirectories = inheritedDirectories
    }

    public func badge(forRelativePath path: String) -> BadgeState {
        if let badge = badges[path] { return badge }
        for ancestor in RollUp.ancestors(of: path) {
            if let inherited = inheritedDirectories[ancestor] { return inherited }
        }
        return .none
    }

    /// - Parameter path: 正規化済みの絶対パス。リポジトリの外なら `.none`。
    public func badge(forAbsolutePath path: String) -> BadgeState {
        guard let relative = relativePath(for: path) else { return .none }
        return badge(forRelativePath: relative)
    }

    public func relativePath(for absolutePath: String) -> String? {
        if absolutePath == root { return "" }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard absolutePath.hasPrefix(prefix) else { return nil }
        return String(absolutePath.dropFirst(prefix.count))
    }

    /// コミットできる変更（競合・変更・追加）があるか。
    public var hasChanges: Bool {
        (badges[""] ?? .none) <= .added
    }
}
