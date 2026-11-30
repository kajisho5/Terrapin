import Foundation
import TerrapinIPC

/// TerrapinCore の中の文（エラーの案内など）を、表 `TerrapinCore` から引く（Issue #27）。
/// 表はアプリ（App/Resources/Localization/TerrapinCore.xcstrings）にあり、パッケージ自身は表を持たない。
/// Linux とパッケージのテストでは表が無いので、今までどおり日本語の文のまま。
func tr(_ text: LocalizedText) -> String {
    Localization.string(text, table: "TerrapinCore")
}
