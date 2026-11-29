import Foundation

/// パスごとのバッジ ID。Finder から高頻度で読まれるので、通信を待たずに返せるよう手元に持つ。
final class BadgeCache {
    private let lock = NSLock()
    private var badges: [String: String] = [:]

    func badge(for key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return badges[key]
    }

    func set(_ badge: String, for key: String) {
        lock.lock()
        badges[key] = badge
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        badges.removeAll()
        lock.unlock()
    }
}
