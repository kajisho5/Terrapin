import AppKit

/// 設定に合わせて、アプリの画面の明るさ（ライト・ダーク）を切り替える。
enum AppAppearance {
    static func apply() {
        #if DEBUG
        configureForUITestIfNeeded()
        #endif
        switch Preferences.appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil   // Mac の設定に合わせる
        }
    }

    #if DEBUG
    /// 画面の見た目を撮るテスト（`UITests/ScreenshotGalleryUITests.swift`）用の口。`--ui-test` で起動したときだけ使う。
    /// - 環境変数 `TERRAPIN_UITEST_APPEARANCE`（light / dark）で、起動時の明るさを決める。
    /// - 開いている窓のまま明るさを切り替えられるよう、テストの実行役が送る通知
    ///   （`uiTestNotificationPrefix` + light / dark。中身は空）を受けたら、設定の画面で選んだときと同じく切り替える。
    /// `--ui-test` の設定はテスト専用の保存先（起動のたびに空になる）なので、ここで書いても利用者の設定は変わらない。
    static let uiTestEnvironmentKey = "TERRAPIN_UITEST_APPEARANCE"
    static let uiTestNotificationPrefix = "com.seventh-well.terrapin.uitest.appearance."
    private static var uiTestConfigured = false

    private static func configureForUITestIfNeeded() {
        guard !uiTestConfigured, CommandLine.arguments.contains("--ui-test") else { return }
        uiTestConfigured = true
        let choices = ["light", "dark"]
        if let value = ProcessInfo.processInfo.environment[uiTestEnvironmentKey], choices.contains(value) {
            Preferences.appearance = value
            Log.host.notice("ui-test appearance: \(value, privacy: .public)")
        }
        for value in choices {
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(uiTestNotificationPrefix + value), object: nil, queue: .main
            ) { _ in
                Preferences.appearance = value
                apply()
                Log.host.notice("ui-test appearance switched: \(value, privacy: .public)")
            }
        }
    }
    #endif
}
