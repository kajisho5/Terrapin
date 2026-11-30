import Foundation
import TerrapinIPC

/// アプリの画面の文を、表 `Localizable`（App/Resources/Localization/Localizable.xcstrings）から引く（Issue #27）。
/// SwiftUI の `Text("…")` などに文字列をそのまま書いた所は SwiftUI が同じ表を引くので、これを通さない。
/// 補間や連結がある文、AppKit の窓・メニュー・確認の文はこれを通す。抜けは Scripts/check-localization.py で落とす。
func tr(_ text: LocalizedText) -> String {
    Localization.string(text, table: "Localizable")
}

/// 同じ日本語が、英語では文脈で別の語になるとき（ボタンの「追加」= Add と、状態の「追加」= Added など）。
/// 表の鍵は `追加||状態` のようになり、日本語の表示は「追加」のまま。`context` も文字列をそのまま書く（検査が読む）。
func tr(_ text: LocalizedText, context: String) -> String {
    Localization.string(text.with(context: context), table: "Localizable")
}
