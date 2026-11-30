import Foundation
import TerrapinCore

/// 利用者の設定。
enum Preferences {
    /// 設定の保存先。通常は標準の保存先。
    /// DEBUG ビルドを `--ui-test` で起動したときだけ、テスト専用の保存先を使い、起動のたびに空にする
    /// （画面操作のテストが、利用者の設定や常駐側の監視フォルダを書き換えないように。テスト同士も影響しない）。
    static let defaults: UserDefaults = {
        #if DEBUG
        if CommandLine.arguments.contains("--ui-test") {
            let suiteName = (Bundle.main.bundleIdentifier ?? "terrapin") + ".ui-test-preferences"
            // 名前がアプリ自身の識別子や全体の領域と同じときだけ nil になる（ここでは起きない）。標準の保存先に戻すと利用者の設定を汚すので、止める。
            guard let isolated = UserDefaults(suiteName: suiteName) else {
                fatalError("ui-test could not open isolated preferences: \(suiteName)")
            }
            // 「アプリを開き直しても設定が残る」ことを確かめるテストだけは、2 回目の起動で空にしない。
            if ProcessInfo.processInfo.environment["TERRAPIN_UITEST_KEEP_PREFERENCES"] != "1" {
                isolated.removePersistentDomain(forName: suiteName)
            }
            Log.host.notice("ui-test uses isolated preferences: \(suiteName, privacy: .public)")
            return isolated
        }
        #endif
        return .standard
    }()

    private static let propagateUntrackedKey = "propagateUntracked"

    /// 画面の明るさ。"system"（Mac の設定に合わせる）/ "light" / "dark"。
    private static let appearanceKey = "appearance"

    static var appearance: String {
        get { defaults.string(forKey: appearanceKey) ?? "system" }
        set { defaults.set(newValue, forKey: appearanceKey) }
    }

    private static let showIgnoredBadgeKey = "showIgnoredBadge"
    private static let gitPathKey = "gitPath"

    /// 無視されたファイルのバッジを表示するか。既定は表示する。
    static var showIgnoredBadge: Bool {
        get { defaults.object(forKey: showIgnoredBadgeKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: showIgnoredBadgeKey) }
    }

    /// 利用者が手動で指定した git の場所。nil なら自動で探す。
    static var gitPath: String? {
        get {
            let value = defaults.string(forKey: gitPathKey)
            return (value?.isEmpty ?? true) ? nil : value
        }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: gitPathKey)
            } else {
                defaults.removeObject(forKey: gitPathKey)
            }
        }
    }

    private static let recentRepositoriesKey = "recentRepositories"

    /// 最近操作したリポジトリの最上位（新しい順）。並べ方と上限は `RecentRepositories` が決める。
    static var recentRepositories: [String] {
        get { defaults.stringArray(forKey: recentRepositoriesKey) ?? [] }
        set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: recentRepositoriesKey)
            } else {
                defaults.set(newValue, forKey: recentRepositoriesKey)
            }
        }
    }

    /// 画面を開く操作でリポジトリの最上位が決まったときに呼ぶ。
    static func recordRecentRepository(_ root: String) {
        var list = RecentRepositories(paths: recentRepositories)
        list.record(root)
        recentRepositories = list.paths
    }

    private static let trustedRepositoriesKey = "trustedRepositories"

    /// 利用者が信頼したリポジトリの最上位。自動の読み取り（Finder のバッジ）でも、そのリポジトリの設定にある
    /// プログラム（core.fsmonitor のフックやフィルター）を使う。Terrapin の設定に保存し、リポジトリの中には書かない。
    static var trustedRepositoryRoots: Set<String> {
        get { Set(defaults.stringArray(forKey: trustedRepositoriesKey) ?? []) }
        set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: trustedRepositoriesKey)
            } else {
                defaults.set(newValue.sorted(), forKey: trustedRepositoriesKey)
            }
        }
    }

    static var propagateUntracked: Bool {
        get { defaults.object(forKey: propagateUntrackedKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: propagateUntrackedKey) }
    }

    // MARK: - 終わった操作の通知

    private static let notifyLongOperationsKey = "notifyLongOperations"

    /// 時間のかかった操作が終わったら通知するか。既定は通知しない（利用者が入にするまで、通知の許可を求めない）。
    static var notifyLongOperations: Bool {
        get { defaults.object(forKey: notifyLongOperationsKey) as? Bool ?? false }
        set { defaults.set(newValue, forKey: notifyLongOperationsKey) }
    }

    // MARK: - 新しいバージョンの確認

    private static let checkForUpdatesKey = "checkForUpdatesAutomatically"
    private static let lastUpdateCheckKey = "lastUpdateCheck"
    private static let ignoredUpdateVersionKey = "ignoredUpdateVersion"
    private static let availableUpdateVersionKey = "availableUpdateVersion"
    private static let availableUpdatePageKey = "availableUpdatePage"

    /// 新しいバージョンを自動で確認するか。既定は確認しない（利用者がオンにするまで、自分からは通信しない）。
    /// すでに保存された値は、オンでもオフでも変えない。
    static var checkForUpdatesAutomatically: Bool {
        get { UpdateCheck.automaticCheckEnabled(stored: defaults.object(forKey: checkForUpdatesKey) as? Bool) }
        set { defaults.set(newValue, forKey: checkForUpdatesKey) }
    }

    /// 最後に確認した時刻（自動・手動のどちらでも、結果によらず記録する）。
    static var lastUpdateCheck: Date? {
        get { defaults.object(forKey: lastUpdateCheckKey) as? Date }
        set { defaults.set(newValue, forKey: lastUpdateCheckKey) }
    }

    /// 「このバージョンは知らせない」にしたバージョン。
    static var ignoredUpdateVersion: String? {
        get { defaults.string(forKey: ignoredUpdateVersionKey) }
        set { defaults.set(newValue, forKey: ignoredUpdateVersionKey) }
    }

    /// 見つけた新しいバージョンとそのページ（起動し直してもメニューに出すため。起動のたびに通信しない）。
    static var availableUpdate: (version: String, page: String)? {
        get {
            guard let version = defaults.string(forKey: availableUpdateVersionKey),
                  let page = defaults.string(forKey: availableUpdatePageKey) else { return nil }
            return (version, page)
        }
        set {
            defaults.set(newValue?.version, forKey: availableUpdateVersionKey)
            defaults.set(newValue?.page, forKey: availableUpdatePageKey)
        }
    }
}
