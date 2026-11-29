import SwiftUI

struct SettingsView: View {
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
            }

            Section("監視フォルダ") {
                if model.folders.isEmpty {
                    Text("まだありません。バッジを表示したいフォルダを追加してください。")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.folders, id: \.self) { path in
                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(path)
                        Spacer(minLength: 8)
                        Button {
                            model.remove(path)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("監視をやめる")
                    }
                }
                Button("フォルダを追加…") { model.addFolder() }
                if let message = model.message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.orange)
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

            Section("バッジ") {
                Toggle("未追跡ファイルがあるフォルダにも「未追跡」を表示", isOn: Binding(
                    get: { model.propagateUntracked },
                    set: { model.setPropagateUntracked($0) }
                ))
            }

            Section("Git") {
                LabeledContent("git の場所") {
                    if let path = model.gitPath {
                        Text(path).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    } else {
                        Text(model.gitChecked ? "見つかりません" : "確認中…").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 760)
    }
}

private struct StatusLabel: View {
    let ok: Bool
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
            Text(text)
        }
    }
}
