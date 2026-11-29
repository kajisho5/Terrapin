import AppKit

/// 設定に合わせて、アプリの画面の明るさ（ライト・ダーク）を切り替える。
enum AppAppearance {
    static func apply() {
        switch Preferences.appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil   // Mac の設定に合わせる
        }
    }
}
