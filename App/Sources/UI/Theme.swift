import AppKit
import SwiftUI
import TerrapinIPC

/// 画面で使う色。基本は macOS 標準の色に任せ、差分とバッジだけ自前で決める。
enum Theme {
    /// ライト・ダークで切り替わる色。
    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .vibrantDark]) != nil ? dark : light
        })
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1
        )
    }

    static let addedBackground = adaptive(light: rgb(0xDDF4E4), dark: rgb(0x12351F))
    static let addedText = adaptive(light: rgb(0x116329), dark: rgb(0x7EE2A0))
    static let removedBackground = adaptive(light: rgb(0xFFE3E3), dark: rgb(0x40191B))
    static let removedText = adaptive(light: rgb(0xA11B1B), dark: rgb(0xFF9A9A))
    static let inlineChange = adaptive(light: NSColor.black.withAlphaComponent(0.14), dark: NSColor.white.withAlphaComponent(0.2))
    static let hunkBackground = Color(nsColor: .controlBackgroundColor)
    static let panel = Color(nsColor: .controlBackgroundColor)
    static let separator = Color(nsColor: .separatorColor)

    static let monospaced = Font.system(size: 12, design: .monospaced)

    /// HEAD の印の色（アイコン・ロゴ・紹介サイトと同じ黄）。黄は HEAD だけに使い、文字の色にはしない。
    static let head = Color(nsColor: rgb(0xF7CB46))
    /// HEAD の印の上の文字（墨。黄の地で 9.77:1）。
    static let onHead = Color(nsColor: rgb(0x25262B))
    /// 枝分かれ図の線の色のうち、黄の代わりの茶。黄は HEAD だけに使うため。
    /// 一覧の地（textBackgroundColor）に対して、ライト 4.97:1、ダーク 6.45:1。
    static let graphLaneBrown = adaptive(light: rgb(0x8B6A3E), dark: rgb(0xC29A6B))

    /// 一覧の行の文字色。選択中で背景が強調色（青）のときは、ほかの一覧と同じ選択用の文字色にする。
    /// List が行ごとに設定する backgroundProminence を見る（行が選択中でも、一覧が前面でなく背景が灰色のときは元の色）。
    static func rowText(_ color: Color) -> RowTextStyle { RowTextStyle(normal: color) }

    struct RowTextStyle: ShapeStyle {
        let normal: Color

        func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
            environment.backgroundProminence == .increased
                ? Color(nsColor: .alternateSelectedControlTextColor) : normal
        }
    }

    /// バッジの色（Finder に出す画像と同じ）。
    static func badgeColor(_ state: BadgeState) -> Color {
        switch state {
        case .conflict: return Color(nsColor: rgb(0xE5484D))
        case .modified: return Color(nsColor: rgb(0xF08A24))
        case .added: return Color(nsColor: rgb(0x2F81F7))
        case .untracked: return Color(nsColor: rgb(0x8B93A1))
        case .clean: return Color(nsColor: rgb(0x2FA84F))
        case .ignored, .none: return Color(nsColor: rgb(0x6F6F76))
        }
    }
}
