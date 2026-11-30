import SwiftUI
import TerrapinCore

/// 「高速化」タブ: 大きなリポジトリで、Finder のバッジのための状態の読み取りを速くする（リポジトリごと、既定はオフ）。
struct FSMonitorSettingsTab: View {
    let model: FSMonitorSettingsModel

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
                    FSMonitorRow(row: row, isBusy: model.busyRoot == row.root, isLocked: model.busyRoot != nil) { enabled in
                        Task { await model.setEnabled(enabled, root: row.root) }
                    }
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
        }
        .formStyle(.grouped)
        .task { await model.reload() }
    }
}

private struct FSMonitorRow: View {
    let row: FSMonitorSettingsModel.Row
    let isBusy: Bool
    let isLocked: Bool
    let onChange: (Bool) -> Void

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
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings-fsmonitor-row-\(row.root)")
    }

    private static func countText(_ count: Int?) -> String {
        guard let count else { return tr("追跡ファイル数: 不明") }
        return tr("追跡ファイル数: 約 \(count) 件")
    }
}
