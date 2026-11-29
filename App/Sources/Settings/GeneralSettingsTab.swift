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
                LabeledContent("バージョン") {
                    Text(model.runningAgentVersion)
                }
                if !model.runningAgentLocation.isEmpty {
                    LabeledContent("場所") {
                        Text(model.runningAgentLocation)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(model.runningAgentLocation)
                    }
                }
                if model.runningAgentBundleMissing {
                    Text("この場所にアプリがありません。移動した先の Terrapin を開くと、自動で登録し直します。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("登録し直す") { model.reregisterAgent() }
                    .disabled(model.isReregisteringAgent)
                Text("アプリを移動・更新した後に Finder のバッジやメニューが動かないときに使います。常駐サービスはいったん終了し、すぐに起動し直します。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let message = model.agentMessage {
                    Text(message)
                        .font(.footnote)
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
                .accessibilityIdentifier("settings-appearance")
            }
        }
        .formStyle(.grouped)
    }
}
