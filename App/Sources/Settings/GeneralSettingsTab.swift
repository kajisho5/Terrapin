import SwiftUI

/// 「一般」タブ: Finder 拡張、常駐サービス、画面の明るさ。
struct GeneralSettingsTab: View {
    let model: SettingsModel

    var body: some View {
        Form {
            Section("Finder 拡張") {
                LabeledContent("状態") {
                    StatusLabel(ok: model.extensionEnabled, text: model.extensionEnabled ? "有効" : "無効")
                }
                Button("拡張機能の設定を開く…") { model.openExtensionSettings() }
                Text("会社などが管理している Mac では、「有効」と表示されていても動かないことがあります。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("常駐サービス") {
                LabeledContent("状態") {
                    StatusLabel(ok: model.agentRunning, text: model.agentStatus)
                }
                if model.agentNeedsApproval {
                    Button("ログイン項目の設定を開く…") { model.openLoginItemsSettings() }
                    Text("システム設定の「ログイン項目」で、Terrapin を許可してください。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("表示") {
                Picker("画面の明るさ", selection: Binding(
                    get: { model.appearance },
                    set: { model.setAppearance($0) }
                )) {
                    Text("Mac の設定に合わせる").tag("system")
                    Text("ライト").tag("light")
                    Text("ダーク").tag("dark")
                }
            }
        }
        .formStyle(.grouped)
    }
}
