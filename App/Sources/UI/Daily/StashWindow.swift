import AppKit
import Observation
import SwiftUI
import TerrapinCore

// MARK: - Stash Save

/// Stash Save 画面の状態。
@Observable
final class StashSaveModel {
    var message = ""
    var includeUntracked = false
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var resultText: String?
    private(set) var didSave = false

    let root: String
    private let operations: RepositoryOperations
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var canSave: Bool { !isWorking && !didSave }

    @MainActor
    func save() async {
        guard canSave else { return }
        isWorking = true
        errorText = nil
        resultText = nil
        let operations = self.operations
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let untracked = includeUntracked
        do {
            let saved = try await queue.write(root: root) {
                try await operations.stashSave(message: text.isEmpty ? nil : text, includeUntracked: untracked)
            }
            if saved {
                didSave = true
                resultText = "変更を退避しました。作業ツリーは最後のコミットの状態に戻っています。"
            } else if untracked {
                resultText = "退避する変更がありません。"
            } else {
                resultText = "退避する変更がありません。未追跡のファイルだけが増えている場合は、「未追跡ファイルも含める」を選んでください。"
            }
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isWorking = false
    }
}

struct StashSaveView: View {
    @Bindable var model: StashSaveModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(
                title: "Stash Save — \(model.repositoryName)",
                subtitle: "作業中の変更をいったん退避して、作業ツリーを最後のコミットの状態に戻します。"
            )
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                TextField("メッセージ（任意）", text: $model.message)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("stash-save-message")
                Toggle("未追跡ファイルも含める（--include-untracked）", isOn: $model.includeUntracked)
                    .accessibilityIdentifier("stash-save-untracked")
                if let resultText = model.resultText {
                    Text(resultText)
                        .font(.system(size: 12))
                        .foregroundStyle(model.didSave ? Color.green : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("stash-save-result")
                }
                if let errorText = model.errorText {
                    DailyErrorBox(text: errorText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            Spacer(minLength: 0)
            Divider()
            DailyFooterBar {
                if model.isWorking { ProgressView().controlSize(.small) }
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("Stash Save") { Task { await model.save() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canSave)
                    .accessibilityIdentifier("stash-save-button")
            }
        }
    }
}

// MARK: - Stash 一覧

/// Stash 一覧画面の状態。
@Observable
final class StashListModel {
    enum Action {
        case pop
        case apply
        case drop
    }

    struct Item: Identifiable, Equatable {
        let id: Int             // stash@{番号} の番号
        let message: String
        let dateText: String
    }

    private(set) var items: [Item] = []
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var noticeText: String?
    var selection: Int?

    let root: String
    private let runner: GitRunner
    private let operations: RepositoryOperations
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.runner = runner
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var canAct: Bool { selection != nil && !isWorking }

    @MainActor
    func load() async {
        isLoading = true
        do {
            let list = try await operations.stashList()
            items = list.map { Item(id: $0.index, message: $0.message, dateText: DailyFormat.dateText($0.date)) }
            if selection == nil || !items.contains(where: { $0.id == selection }) {
                selection = items.first?.id
            }
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isLoading = false
    }

    @MainActor
    func perform(_ action: Action) async {
        guard let index = selection, !isWorking else { return }
        isWorking = true
        errorText = nil
        noticeText = nil
        let operations = self.operations
        do {
            try await queue.write(root: root) {
                switch action {
                case .pop:
                    try await operations.stashPop(index: index)
                case .apply:
                    try await operations.stashApply(index: index)
                case .drop:
                    try await operations.stashDrop(index: index)
                }
            }
            switch action {
            case .pop: noticeText = "stash@{\(index)} を作業ツリーに戻し、一覧から消しました。"
            case .apply: noticeText = "stash@{\(index)} を作業ツリーに戻しました（一覧には残しています）。"
            case .drop: noticeText = "stash@{\(index)} を削除しました。"
            }
        } catch {
            var text = DailyErrorText.describe(error)
            if action != .drop, let conflicts = await conflictSummary() {
                text += "\n\n" + conflicts
            }
            if action == .pop {
                text += "\n\n競合したときは退避は一覧に残ります。競合を解決してから、不要になれば Drop してください。"
            }
            errorText = text
        }
        isWorking = false
        await load()
    }

    /// 競合しているファイルの一覧（git は競合の詳細を標準出力に出すため、状態から求める）。
    @MainActor
    private func conflictSummary() async -> String? {
        guard let result = try? await runner.run(StatusService.statusArguments, in: root, readOnly: true),
              let report = try? StatusParser.parse(result.stdout) else { return nil }
        let paths = report.entries.filter { $0.state == .conflict }.map(\.path)
        guard !paths.isEmpty else { return nil }
        return "競合しているファイル:\n" + paths.map { "  " + $0 }.joined(separator: "\n")
    }
}

struct StashListView: View {
    @Bindable var model: StashListModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(
                title: "Stash — \(model.repositoryName)",
                subtitle: "退避した変更の一覧です。選んで、戻す（Pop / Apply）か削除（Drop）できます。"
            )
            Divider()
            list
            if model.noticeText != nil || model.errorText != nil {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    if let noticeText = model.noticeText {
                        Text(noticeText)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.green)
                            .accessibilityIdentifier("stash-list-notice")
                    }
                    if let errorText = model.errorText {
                        DailyErrorBox(text: errorText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            Divider()
            footer
        }
        .task { await model.load() }
    }

    @ViewBuilder
    private var list: some View {
        if model.isLoading && model.items.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.items.isEmpty {
            Text("退避した変更はありません。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $model.selection) {
                ForEach(model.items) { item in
                    StashRow(item: item)
                }
            }
            .listStyle(.plain)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Drop...") { confirmDrop() }
                .disabled(!model.canAct)
                .accessibilityIdentifier("stash-list-drop")
            Spacer()
            if model.isWorking { ProgressView().controlSize(.small) }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
            Button("Apply") { Task { await model.perform(.apply) } }
                .disabled(!model.canAct)
                .accessibilityIdentifier("stash-list-apply")
            Button("Pop") { Task { await model.perform(.pop) } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canAct)
                .accessibilityIdentifier("stash-list-pop")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func confirmDrop() {
        guard let index = model.selection else { return }
        let ok = DailyAlert.confirm(
            title: "stash@{\(index)} を削除しますか？",
            message: "退避した変更は戻せなくなります。この操作は取り消せません。",
            actionTitle: "Drop"
        )
        guard ok else { return }
        Task { await model.perform(.drop) }
    }
}

private struct StashRow: View {
    let item: StashListModel.Item

    var body: some View {
        HStack(spacing: 10) {
            Text("stash@{\(item.id)}")
                .font(Theme.monospaced)
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            Text(item.message)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(item.message)
            Spacer(minLength: 8)
            Text(item.dateText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(height: 24)
    }
}
