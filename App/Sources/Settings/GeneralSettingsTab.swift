import AppKit
import SwiftUI
import TerrapinCore

/// 「一般」タブ: Finder 拡張、常駐サービス、画面の明るさ、新しいバージョンの確認、終わった操作の通知、コマンドラインツール。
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

            Section("通知") {
                Toggle("時間のかかった操作が終わったら通知する", isOn: Binding(
                    get: { model.completionNotifier.isEnabled },
                    set: { value in Task { await model.completionNotifier.setEnabled(value) } }
                ))
                .accessibilityIdentifier("settings-notify-long-operations")
                if model.completionNotifier.showsDeniedNote {
                    Text("通知が許可されていません。システム設定の「通知」で Terrapin を選び、「通知を許可」をオンにしてください。")
                        .font(.footnote)
                        .accessibilityIdentifier("settings-notify-denied")
                }
                if let problem = model.completionNotifier.requestProblem {
                    Text(problem)
                        .font(.footnote)
                        .accessibilityIdentifier("settings-notify-problem")
                }
                Text("オンにすると、Clone・Fetch・Pull・Push・Sync が 30 秒以上かかり、その画面が手前にないときに、終わったこと（成功・失敗）を macOS の通知で知らせます。通知を押すと、その画面が手前に出ます。通知に出すのは操作の名前とリポジトリのフォルダの名前だけで、リモートの URL は出しません。初めてオンにしたときに、macOS が通知の許可を尋ねます。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-notify-description")
            }

            CommandLineToolSection()
        }
        .formStyle(.grouped)
    }
}

/// コマンドラインの `terrapin` の場所と、PATH に通す 1 行（docs/CLI.md）。
/// `/usr/local/bin` などへのリンクは作らない（利用者の環境を黙って変えない）。1 行を見せて、コピーしてもらう。
struct CommandLineToolSection: View {
    private let toolPath = Bundle.main.bundleURL.appendingPathComponent(CommandLineInterface.bundleRelativePath).path
    @State private var copied = false

    private var exportLine: String {
        CommandLineInterface.pathExportLine(helpersDirectory: (toolPath as NSString).deletingLastPathComponent)
    }

    var body: some View {
        Section("コマンドラインツール") {
            LabeledContent("場所") {
                Text(toolPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(toolPath)
                    .accessibilityIdentifier("settings-cli-path")
            }
            if !FileManager.default.isExecutableFile(atPath: toolPath) {
                Text("このアプリの中にコマンドが見つかりません。")
                    .font(.footnote)
                    .accessibilityIdentifier("settings-cli-missing")
            }
            if AgentRegistrationPolicy.isTemporaryLocation(Bundle.main.bundleURL.path) {
                Text("ディスクイメージの中などから開いています。アプリを「アプリケーション」フォルダに移してから設定してください。")
                    .font(.footnote)
                    .accessibilityIdentifier("settings-cli-temporary-location")
            }
            Text(exportLine)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .accessibilityIdentifier("settings-cli-path-line")
            HStack {
                Button("この 1 行をコピー") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(exportLine, forType: .string)
                    copied = true
                }
                .accessibilityIdentifier("settings-cli-copy")
                if copied {
                    Text("コピーしました")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-cli-copied")
                }
            }
            Text("ターミナルで terrapin commit や terrapin status --json が使えるようになります。上の 1 行を ~/.zshrc（bash なら ~/.bash_profile）の最後に足し、ターミナルを開き直してください。Homebrew で入れた場合は、すでに使えます。アプリを移動したときは、足した 1 行も書き直してください。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
