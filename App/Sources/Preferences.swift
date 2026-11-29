import Foundation
import TerrapinCore

/// 利用者の設定。
enum Preferences {
    private static let propagateUntrackedKey = "propagateUntracked"

    /// 画面の明るさ。"system"（Mac の設定に合わせる）/ "light" / "dark"。
    private static let appearanceKey = "appearance"

    static var appearance: String {
        get { UserDefaults.standard.string(forKey: appearanceKey) ?? "system" }
        set { UserDefaults.standard.set(newValue, forKey: appearanceKey) }
    }

    private static let showIgnoredBadgeKey = "showIgnoredBadge"
    private static let gitPathKey = "gitPath"

    /// 無視されたファイルのバッジを表示するか。既定は表示する。
    static var showIgnoredBadge: Bool {
        get { UserDefaults.standard.object(forKey: showIgnoredBadgeKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: showIgnoredBadgeKey) }
    }

    /// 利用者が手動で指定した git の場所。nil なら自動で探す。
    static var gitPath: String? {
        get {
            let value = UserDefaults.standard.string(forKey: gitPathKey)
            return (value?.isEmpty ?? true) ? nil : value
        }
        set {
            if let newValue, !newValue.isEmpty {
                UserDefaults.standard.set(newValue, forKey: gitPathKey)
            } else {
                UserDefaults.standard.removeObject(forKey: gitPathKey)
            }
        }
    }

    private static let recentRepositoriesKey = "recentRepositories"

    /// 最近操作したリポジトリの最上位（新しい順）。並べ方と上限は `RecentRepositories` が決める。
    static var recentRepositories: [String] {
        get { UserDefaults.standard.stringArray(forKey: recentRepositoriesKey) ?? [] }
        set {
            if newValue.isEmpty {
                UserDefaults.standard.removeObject(forKey: recentRepositoriesKey)
            } else {
                UserDefaults.standard.set(newValue, forKey: recentRepositoriesKey)
            }
        }
    }

    /// 画面を開く操作でリポジトリの最上位が決まったときに呼ぶ。
    static func recordRecentRepository(_ root: String) {
        var list = RecentRepositories(paths: recentRepositories)
        list.record(root)
        recentRepositories = list.paths
    }

    static var propagateUntracked: Bool {
        get { UserDefaults.standard.object(forKey: propagateUntrackedKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: propagateUntrackedKey) }
    }
}
