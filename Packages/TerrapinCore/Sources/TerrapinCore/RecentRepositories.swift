import Foundation

/// 最近操作したリポジトリの一覧（新しい順）。メニューバーのメニューに並べる。
public struct RecentRepositories: Equatable, Sendable {
    public static let defaultLimit = 10

    public let limit: Int
    /// 新しい順。重複なし、上限以内。
    public private(set) var paths: [String]

    /// 保存しておいた一覧から作る。空の項目・重複（後ろのほう）・上限を超えた分は落とす。
    public init(paths: [String], limit: Int = RecentRepositories.defaultLimit) {
        self.limit = max(limit, 0)
        self.paths = []
        for path in paths.map(Self.canonical) where !path.isEmpty && !self.paths.contains(path) {
            self.paths.append(path)
        }
        if self.paths.count > self.limit { self.paths.removeLast(self.paths.count - self.limit) }
    }

    /// 操作したリポジトリを先頭に置く。すでにあれば先頭へ移す。上限を超えたら古いものから落とす。
    public mutating func record(_ root: String) {
        let path = Self.canonical(root)
        guard !path.isEmpty, limit > 0 else { return }
        paths.removeAll { $0 == path }
        paths.insert(path, at: 0)
        if paths.count > limit { paths.removeLast(paths.count - limit) }
    }

    public mutating func removeAll() {
        paths = []
    }

    /// メニューに出すもの。今もリポジトリとして存在するものだけを、新しい順に返す。
    /// 外付けディスクを外している間なども消さずに覚えておくため、保存している一覧からは取り除かない。
    public func available(isRepository: (String) -> Bool) -> [String] {
        paths.filter(isRepository)
    }

    /// メニューに出す名前。フォルダ名が同じものが複数あるときだけ、親フォルダの名前を添えて見分けられるようにする。
    public static func titles(for paths: [String]) -> [String] {
        let names = paths.map { ($0 as NSString).lastPathComponent }
        return zip(paths, names).map { path, name in
            guard names.filter({ $0 == name }).count > 1 else { return name }
            let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            return parent.isEmpty ? name : "\(name) — \(parent)"
        }
    }

    /// 末尾の「/」だけ取り除く（「/」そのものは残す）。比較を正規化済みのパス同士で行うための最小限の整形。
    private static func canonical(_ path: String) -> String {
        var result = path
        while result.count > 1 && result.hasSuffix("/") { result.removeLast() }
        return result
    }
}
