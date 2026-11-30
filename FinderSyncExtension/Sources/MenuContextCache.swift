import Foundation
import TerrapinIPC

/// 開いているフォルダごとの状況（リポジトリ内か・ブランチ名など）。ショートカットメニューを待たずに作るために覚えておく。
final class MenuContextCache {
    private static let maxEntries = 500

    private let lock = NSLock()
    private var contexts: [String: MenuContext] = [:]
    private var observed: Set<String> = []

    func context(for directory: String) -> MenuContext? {
        lock.lock()
        defer { lock.unlock() }
        return contexts[directory]
    }

    func set(_ context: MenuContext, for directory: String) {
        lock.lock()
        if contexts.count >= Self.maxEntries { contexts = contexts.filter { observed.contains($0.key) } }
        contexts[directory] = context
        lock.unlock()
    }

    func observe(_ directory: String) {
        lock.lock()
        observed.insert(directory)
        lock.unlock()
    }

    func forget(_ directory: String) {
        lock.lock()
        observed.remove(directory)
        contexts[directory] = nil
        lock.unlock()
    }

    /// いま開かれているフォルダすべて。
    func allObservedDirectories() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return observed
    }

    /// あるリポジトリの中（または同じ場所）で、いま開かれているフォルダ。
    func observedDirectories(under root: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let prefix = root + "/"
        return observed.filter { $0 == root || $0.hasPrefix(prefix) }
    }
}
