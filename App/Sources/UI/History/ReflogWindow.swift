import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Reflog 画面の状態。
@Observable
final class ReflogWindowModel {
    struct Row: Identifiable, Equatable {
        /// 一覧の中の位置（0 始まり）。
        let id: Int
        let selector: String
        let hash: String
        let shortHash: String
        let dateText: String
        let description: String
    }

    static let limit = 1000

    let root: String
    private(set) var rows: [Row] = []
    private(set) var isLoading = true
    private(set) var errorText: String?

    private let operations: HistoryOperations

    init(root: String, runner: GitRunner) {
        self.root = root
        self.operations = HistoryOperations(root: root, runner: runner)
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        do {
            let entries = try await operations.reflog(ref: "HEAD", limit: Self.limit)
            rows = entries.enumerated().map { index, entry in
                Row(
                    id: index, selector: entry.selector, hash: entry.hash, shortHash: HistoryDisplay.shortHash(entry.hash),
                    dateText: LogDisplay.fullDate(entry.date), description: HistoryDisplay.reflogDescription(entry.message)
                )
            }
        } catch {
            errorText = HistoryText.describe(error)
        }
        isLoading = false
    }

    func copyHash(_ row: Row) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(row.hash, forType: .string)
    }
}

struct ReflogWindowView: View {
    @Bindable var model: ReflogWindowModel
    /// 「ここへ Reset...」。引数はハッシュと操作の説明。
    let onReset: (String, String) -> Void
    /// 「ここからブランチを作成...」。引数はハッシュ。
    let onCreateBranch: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reflog — \(model.repositoryName)")
                        .font(.system(size: 14, weight: .semibold))
                    Text("HEAD がこれまでに指してきたコミットの記録です（新しい順）。消えたように見えるコミットもここから戻せます。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    Task { await model.load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("読み直す（⌘R）")
                .keyboardShortcut("r", modifiers: .command)
                .accessibilityIdentifier("reflog-reload")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Divider()
            content
        }
        .task { await model.load() }
    }

    @ViewBuilder
    private var content: some View {
        if let errorText = model.errorText {
            ErrorTextView(text: errorText)
        } else if model.isLoading && model.rows.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.rows.isEmpty {
            Text("記録はありません。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(model.rows) { row in
                ReflogRowView(row: row)
                    .contextMenu { rowMenu(row) }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("reflog-row-\(row.selector)")
            }
            .listStyle(.plain)
        }
    }

    @ViewBuilder
    private func rowMenu(_ row: ReflogWindowModel.Row) -> some View {
        Button("ここへ Reset...") { onReset(row.hash, row.description) }
        Button("ここからブランチを作成...") { onCreateBranch(row.hash) }
        Divider()
        Button("ハッシュをコピー") { model.copyHash(row) }
    }
}

private struct ReflogRowView: View {
    let row: ReflogWindowModel.Row

    var body: some View {
        HStack(spacing: 10) {
            Text(row.selector)
                .font(Theme.monospaced)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(row.shortHash)
                .font(Theme.monospaced)
                .foregroundStyle(Color.accentColor)
                .frame(width: 64, alignment: .leading)
            Text(row.dateText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 150, alignment: .leading)
            Text(row.description)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(row.description)
                .accessibilityIdentifier("reflog-description-\(row.selector)")
            Spacer(minLength: 0)
        }
        .frame(height: 22)
    }
}
