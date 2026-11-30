import SwiftUI
import TerrapinCore

/// 「高速化」タブ: 大きなリポジトリで、Finder のバッジのための状態の読み取りを速くする（リポジトリごと、既定はオフ）。
/// その下に、定期的な手入れ（git maintenance）の登録（リポジトリごと、既定は登録しない）。
struct FSMonitorSettingsTab: View {
    let model: FSMonitorSettingsModel
    let maintenance: MaintenanceSettingsModel

    var body: some View {
        Form {
            Section("大きなリポジトリを速くする") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("オンにしたリポジトリでは、git に組み込まれたファイル監視を使い、状態の読み取りを速くします（10 万ファイルで約 1.1 秒が約 0.4 秒に）。オンにすると次のことが起きます。")
                    Text("・このリポジトリの git の設定に core.fsmonitor=true を書きます")
                    Text("・git の監視用の常駐プロセスが 1 つ動きます")
                    Text("・ターミナルなど、ほかのツールの git にも同じ設定が効きます")
                    Text("・オフにすると設定を外して常駐を止めます")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings-fsmonitor-description")
                if let notice = model.notice {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("settings-fsmonitor-notice")
                }
            }
            Section("監視中のリポジトリ") {
                if model.rows.isEmpty {
                    Text(model.isLoading ? tr("確認中…") : tr("まだありません。「フォルダ」タブで監視するフォルダを追加すると、その中のリポジトリが出ます。"))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-fsmonitor-empty")
                }
                ForEach(model.rows) { row in
                    FSMonitorRow(
                        row: row, isBusy: model.busyRoot == row.root, isLocked: model.busyRoot != nil,
                        isTrusted: model.trustedRoots.contains(row.root),
                        onChange: { enabled in Task { await model.setEnabled(enabled, root: row.root) } },
                        onTrustChange: { trusted in Task { await model.setTrusted(trusted, root: row.root) } }
                    )
                }
                if let error = model.errorText {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("settings-fsmonitor-error")
                }
                Button("読み直す") { Task { await model.reload() } }
                    .disabled(model.isLoading || model.busyRoot != nil)
                    .accessibilityIdentifier("settings-fsmonitor-reload")
            }
            MaintenanceSettingsSections(model: maintenance)
        }
        .formStyle(.grouped)
        .task { await model.reload() }
        .task { await maintenance.reload() }
    }
}

private struct FSMonitorRow: View {
    let row: FSMonitorSettingsModel.Row
    let isBusy: Bool
    let isLocked: Bool
    let isTrusted: Bool
    let onChange: (Bool) -> Void
    let onTrustChange: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.root)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(row.root)
                Spacer()
                if isBusy {
                    ProgressView().controlSize(.small)
                }
                if let status = row.status, status.showsToggle {
                    Toggle("速くする", isOn: Binding(get: { status.isOnByApp }, set: { onChange($0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(isLocked)
                        .accessibilityLabel("速くする")
                        .accessibilityIdentifier("settings-fsmonitor-toggle-\(row.root)")
                }
            }
            if let status = row.status {
                Text(Self.countText(status.trackedFileEstimate))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-fsmonitor-count-\(row.root)")
                Text(status.stateText)
                    .font(.footnote)
                    .foregroundStyle(status.unavailableReason == nil ? Color.secondary : Color.orange)
                    .accessibilityIdentifier("settings-fsmonitor-state-\(row.root)")
                if status.unavailableReason == nil, status.isTooSmallToBenefit {
                    Text(tr("このリポジトリでは効果は見込めません（追跡ファイルが \(FSMonitorService.benefitThreshold / 10_000) 万件未満）"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-fsmonitor-note-\(row.root)")
                }
            } else if let problem = row.problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings-fsmonitor-state-\(row.root)")
            }
            if let programs = row.programs, !programs.isEmpty {
                programsNote(programs)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings-fsmonitor-row-\(row.root)")
    }

    /// リポジトリの設定にあるプログラムを、自動の読み取りで使っているかどうか（事実の表示）と、信頼の切り替え。
    @ViewBuilder
    private func programsNote(_ programs: RepositoryProgramSettings) -> some View {
        Text(isTrusted
             ? tr("このリポジトリを信頼しています。設定にあるプログラムを、自動の読み取りでも使っています。")
             : tr("このリポジトリの設定にあるプログラムは、自動の読み取りでは使っていません。"))
            .font(.footnote)
            .foregroundStyle(isTrusted ? Color.secondary : Color.orange)
            .accessibilityIdentifier("settings-fsmonitor-programs-\(row.root)")
        Text(Self.programsList(programs))
            .font(.system(.footnote, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(4)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .accessibilityIdentifier("settings-fsmonitor-programs-list-\(row.root)")
        if isTrusted {
            Button("信頼をやめる") { onTrustChange(false) }
                .disabled(isLocked)
                .accessibilityIdentifier("settings-fsmonitor-untrust-\(row.root)")
        } else {
            Button("このリポジトリを信頼する…") { confirmTrust(programs) }
                .disabled(isLocked)
                .help("Watchman など、自分で設定したプログラムのときだけ信頼してください。")
                .accessibilityIdentifier("settings-fsmonitor-trust-\(row.root)")
        }
    }

    private func confirmTrust(_ programs: RepositoryProgramSettings) {
        let confirmed = HistoryAlerts.confirm(
            message: tr("このリポジトリを信頼しますか？"),
            informative: tr("信頼すると、Finder でフォルダを開いたときなど、Terrapin が自動で状態を読むときにも、このリポジトリの設定にある次のプログラムが動きます。")
                + "\n\n" + Self.programsList(programs) + "\n\n"
                + tr("Watchman など、自分で設定したプログラムのときだけ信頼してください。信頼は Terrapin の設定に保存し、リポジトリの中には書きません。"),
            confirmTitle: tr("信頼する")
        )
        if confirmed { onTrustChange(true) }
    }

    /// 見つかった設定を 1 行ずつ（名前 = 値（場所））。
    static func programsList(_ programs: RepositoryProgramSettings) -> String {
        programs.entries.map { tr("\($0.key) = \($0.value)（\($0.location)）") }.joined(separator: "\n")
    }

    private static func countText(_ count: Int?) -> String {
        guard let count else { return tr("追跡ファイル数: 不明") }
        return tr("追跡ファイル数: 約 \(count) 件")
    }
}
