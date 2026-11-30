import Foundation
import TerrapinCore
import TerrapinIPC

/// 監視フォルダの保存先。変更したら拡張へ通知する。メインスレッドから使う。
final class WatchedFolderStore {
    private static let key = "watchedFolders"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = Preferences.defaults) {
        self.defaults = defaults
    }

    var folders: [String] {
        defaults.stringArray(forKey: Self.key) ?? []
    }

    func add(_ url: URL) -> WatchedFolderRules.Verdict {
        let path = PathKey.normalize(url)
        let verdict = WatchedFolderRules.check(adding: path, existing: folders)
        guard verdict == .ok else { return verdict }
        save(folders + [path])
        return .ok
    }

    func remove(_ path: String) {
        save(folders.filter { $0 != path })
    }

    private func save(_ new: [String]) {
        defaults.set(new, forKey: Self.key)
        Log.host.notice("watched folders saved: \(new.count, privacy: .public)")
        DistributedNotificationCenter.default().postNotificationName(
            IPCConfig.watchedFoldersDidChange, object: nil, userInfo: nil, deliverImmediately: true
        )
    }
}
