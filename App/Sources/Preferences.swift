import Foundation

/// 利用者の設定。
enum Preferences {
    private static let propagateUntrackedKey = "propagateUntracked"

    /// 画面の明るさ。"system"（Mac の設定に合わせる）/ "light" / "dark"。
    private static let appearanceKey = "appearance"

    static var appearance: String {
        get { UserDefaults.standard.string(forKey: appearanceKey) ?? "system" }
        set { UserDefaults.standard.set(newValue, forKey: appearanceKey) }
    }

    static var propagateUntracked: Bool {
        get { UserDefaults.standard.object(forKey: propagateUntrackedKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: propagateUntrackedKey) }
    }
}
