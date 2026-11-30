import SwiftUI

/// 「一般」タブ: Finder 拡張、常駐サービス、画面の明るさ、新しいバージョンの確認。
struct GeneralSettingsTab: View {
    let model: SettingsModel

    var body: some View {
        Form {
            Section("Finder 拡張") {
                LabeledContent("状態") {
                    StatusLabel(ok: model.extensionEnabled, text: model.extensionEnabled ? tr("有効") : tr("無効"))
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

            Section("新しいバージョン") {
                Toggle("新しいバージョンを自動で確認する", isOn: Binding(
                    get: { model.updates.automaticCheck },
                    set: { model.updates.setAutomaticCheck($0) }
                ))
                .accessibilityIdentifier("settings-update-automatic")
                Button("今すぐ確認") { Task { await model.updates.checkNow() } }
                    .disabled(model.updates.isChecking)
                    .accessibilityIdentifier("settings-update-check-now")
                if let result = model.updates.resultText {
                    Text(result)
                        .font(.footnote)
                        .accessibilityIdentifier("settings-update-result")
                }
                Text("オンにすると、1 日に 1 回まで、GitHub で公開されたリリースを問い合わせます。オフのあいだ、Terrapin は自分からは通信しません。「今すぐ確認」は押したときだけ問い合わせます。新しいバージョンがあれば、メニューバーのメニューに出します。ダウンロードや入れ替えはしません。送るのはバージョンの問い合わせだけで、利用者やリポジトリの情報は送りません。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-update-description")
            }
        }
        .formStyle(.grouped)
    }
}
