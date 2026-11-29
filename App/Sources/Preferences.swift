import Foundation

/// 利用者の設定。
enum Preferences {
    private static let propagateUntrackedKey = "propagateUntracked"

    static var propagateUntracked: Bool {
        get { UserDefaults.standard.object(forKey: propagateUntrackedKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: propagateUntrackedKey) }
    }
}
