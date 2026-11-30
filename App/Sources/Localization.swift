import Foundation
import TerrapinIPC

/// アプリの画面の文を、表 `Localizable`（App/Resources/Localization/Localizable.xcstrings）から引く（Issue #27）。
/// SwiftUI の `Text("…")` などに文字列をそのまま書いた所は SwiftUI が同じ表を引くので、これを通さない。
/// 補間や連結がある文、AppKit の窓・メニュー・確認の文はこれを通す。抜けは Scripts/check-localization.py で落とす。
func tr(_ text: LocalizedText) -> String {
    Localization.string(text, table: "Localizable")
}
