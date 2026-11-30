import SwiftUI
import TerrapinCore

/// 「高速化」タブの中の「定期的な手入れ（git maintenance）」: リポジトリごとに登録する・外す（既定は登録しない）。
/// 何が起きるか（どこに何が書かれ、何が登録されるか）を先に見せ、押したあとも確認を出す。
struct MaintenanceSettingsSections: View {
    let model: MaintenanceSettingsModel

    var body: some View {
        Section("定期的な手入れ（git maintenance）") {
            VStack(alignment: .leading, spacing: 4) {
                Text("登録したリポジトリでは、git が裏で定期的に手入れをして、長く使ううちに遅くなるのを防ぎます。自動では登録しません。登録すると次のことが起きます。")
                Text("・利用者の git の設定（global）の maintenance.repo に、このリポジトリのパスを書きます")
                Text("・LaunchAgents のフォルダに org.git-scm.git.hourly.plist・daily・weekly の 3 つを置き、launchd に登録します。1 時間ごと・毎日・毎週、登録したすべてのリポジトリで git maintenance run が動きます")
                Text("・このリポジトリの git の設定に maintenance.auto=false と maintenance.strategy=incremental を書きます（コマンドのあとの自動の手入れは止まります）")
                Text("・裏での取得（prefetch）で通信しないよう、maintenance.prefetch.enabled=false も書きます")
                Text("・登録を外すと、maintenance.repo から消し、この画面の登録で増えた設定を消します。launchd の登録は残ります")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings-maintenance-description")
            Text(tr("plist の置き場所: \(model.launchAgentsDirectory)"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .accessibilityIdentifier("settings-maintenance-agents-folder")
            Text(schedulerText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .accessibilityIdentifier("settings-maintenance-scheduler")
            if model.isSchedulerInstalled {
                Button("定期実行をすべて止める…") { confirmStop() }
                    .disabled(model.isBusy || model.isLoading || model.rootForStopping == nil)
                    .accessibilityIdentifier("settings-maintenance-stop")
            }
            if let notice = model.notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings-maintenance-notice")
            }
        }
        Section("手入れに登録するリポジトリ") {
            if model.rows.isEmpty {
                Text(model.isLoading ? tr("確認中…") : tr("まだありません。「フォルダ」タブで監視するフォルダを追加すると、その中のリポジトリが出ます。"))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-maintenance-empty")
            }
            ForEach(model.rows) { row in
                MaintenanceRow(
                    row: row, isLocked: model.isBusy, isSchedulerInstalled: model.isSchedulerInstalled,
                    launchAgentsDirectory: model.launchAgentsDirectory,
                    onRegister: { Task { await model.register(root: row.root) } },
                    onUnregister: { Task { await model.unregister(root: row.root) } }
                )
            }
            if let error = model.errorText {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings-maintenance-error")
            }
            HStack {
                Button("読み直す") { Task { await model.reload() } }
                    .disabled(model.isLoading || model.isBusy)
                    .accessibilityIdentifier("settings-maintenance-reload")
                if model.isBusy {
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    /// launchd の登録の目安（plist のファイルがあるかどうか）。
    private var schedulerText: String {
        guard model.isSchedulerInstalled else { return tr("launchd の登録: ありません（plist がありません）") }
        let names = model.installedPlists.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        return tr("launchd の登録: あります（\(names)）")
    }

    private func confirmStop() {
        let confirmed = HistoryAlerts.confirm(
            message: tr("定期実行をすべて止めますか？"),
            informative: tr("launchd の登録を外し、3 つの plist を消します（git maintenance stop）。Terrapin 以外で登録したリポジトリの定期実行も止まります。登録したリポジトリの一覧（maintenance.repo）は残ります。"),
            confirmTitle: tr("止める")
        )
        if confirmed { Task { await model.stopScheduler() } }
    }
}

private struct MaintenanceRow: View {
    let row: MaintenanceSettingsModel.Row
    let isLocked: Bool
    let isSchedulerInstalled: Bool
    let launchAgentsDirectory: String
    let onRegister: () -> Void
    let onUnregister: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.root)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(row.root)
            if let status = row.status {
                Text(stateText(status))
                    .font(.footnote)
                    .foregroundStyle(status.isRegistered && (status.prefetchRuns || !isSchedulerInstalled) ? Color.orange : Color.secondary)
                    .accessibilityIdentifier("settings-maintenance-state-\(row.root)")
                HStack {
                    if !status.isRegistered {
                        Button("定期的な手入れに登録…") { confirmRegister() }
                            .disabled(isLocked)
                            .accessibilityIdentifier("settings-maintenance-register-\(row.root)")
                    } else {
                        if !isSchedulerInstalled {
                            Button("定期実行を始める…") { confirmRegister() }
                                .disabled(isLocked)
                                .accessibilityIdentifier("settings-maintenance-register-\(row.root)")
                        }
                        Button("登録を外す…") { confirmUnregister() }
                            .disabled(isLocked)
                            .accessibilityIdentifier("settings-maintenance-unregister-\(row.root)")
                    }
                }
            } else if let problem = row.problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings-maintenance-state-\(row.root)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings-maintenance-row-\(row.root)")
    }

    private func stateText(_ status: MaintenanceStatus) -> String {
        guard status.isRegistered else { return tr("登録していません") }
        guard isSchedulerInstalled else { return tr("登録の一覧にはありますが、launchd の登録がないため動いていません") }
        return status.prefetchRuns
            ? tr("登録済み（裏での取得もします。定期的に通信が起きます）")
            : tr("登録済み（裏での取得はしません）")
    }

    private func confirmRegister() {
        let confirmed = HistoryAlerts.confirm(
            message: tr("このリポジトリを定期的な手入れに登録しますか？"),
            informative: tr("利用者の git の設定（global）の maintenance.repo にこのリポジトリを書き、launchd に git の定期実行を登録します（git maintenance start）。")
                + "\n\n" + row.root + "\n" + tr("plist の置き場所: \(launchAgentsDirectory)"),
            confirmTitle: tr("登録する"), style: .informational
        )
        if confirmed { onRegister() }
    }

    private func confirmUnregister() {
        let confirmed = HistoryAlerts.confirm(
            message: tr("このリポジトリの登録を外しますか？"),
            informative: tr("maintenance.repo から消し、この画面の登録で増えた設定を消します（git maintenance unregister）。launchd の登録は残ります。")
                + "\n\n" + row.root,
            confirmTitle: tr("登録を外す"), style: .informational
        )
        if confirmed { onUnregister() }
    }
}
