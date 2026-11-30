import AppKit
import Observation
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// Revert 画面の状態。ショートカットメニューを開いたときに選んでいたものの下にある、変更されたファイルを一覧にする。
@Observable
final class RevertWindowModel {
    struct Item: Identifiable, Equatable {
        let id: String              // リポジトリの最上位からの相対パス
        let state: BadgeState
        var isChecked: Bool
    }

    private(set) var items: [Item] = []
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?

    let root: String
    /// 選ばれたパス（リポジトリの最上位からの相対パス。空文字列はリポジトリ全体）。
    private let selectedPaths: [String]
    private let runner: GitRunner
    private let operations: RepositoryOperations
    private let queue: RepositoryQueue

    init(root: String, selectedPaths: [String], runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.selectedPaths = selectedPaths
        self.runner = runner
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var checkedCount: Int { items.filter(\.isChecked).count }
    var canRevert: Bool { !isWorking && checkedCount > 0 }

    @MainActor
    func load() async {
        isLoading = true
        do {
            let result = try await runner.run(StatusService.statusArguments, in: root, readOnly: true)
            let report = try StatusParser.parse(result.stdout)
            let entries = RevertTargets.changedEntries(selected: selectedPaths, entries: report.entries)
            let previous = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.isChecked) })
            items = entries.map { entry in
                Item(id: entry.path, state: entry.state, isChecked: previous[entry.path] ?? true)
            }
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isLoading = false
    }

    func setChecked(_ path: String, _ value: Bool) {
        guard let index = items.firstIndex(where: { $0.id == path }) else { return }
        items[index].isChecked = value
    }

    func setAll(_ value: Bool) {
        for index in items.indices { items[index].isChecked = value }
    }

    /// 選んだファイルの変更を捨てる。取り消せないので、呼ぶ前に確認を出すこと。
    /// - Returns: 成功したら true。
    @MainActor
    func revert() async -> Bool {
        guard canRevert else { return false }
        isWorking = true
        errorText = nil
        let paths = items.filter(\.isChecked).map(\.id)
        let operations = self.operations
        var succeeded = false
        do {
            try await queue.write(root: root) { try await operations.revert(paths: paths) }
            succeeded = true
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isWorking = false
        if !succeeded { await load() }
        return succeeded
    }
}

struct RevertWindowView: View {
    @Bindable var model: RevertWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(
                title: "Revert — \(model.repositoryName)",
                subtitle: tr("選んだファイルの、コミットされていない変更を捨てて、最後のコミットの状態に戻します。")
            )
            Divider()
            fileList
            Divider()
            bottomBar
        }
        .task { await model.load() }
    }

    @ViewBuilder
    private var fileList: some View {
        if model.isLoading && model.items.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.items.isEmpty {
            Text("取り消せる変更はありません。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(model.items) { item in
                    RevertRow(item: item) { model.setChecked(item.id, $0) }
                }
            }
            .listStyle(.plain)
        }
    }

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let errorText = model.errorText {
                DailyErrorBox(text: errorText)
            }
            HStack(spacing: 10) {
                Button("すべて選択") { model.setAll(true) }
                    .disabled(model.items.isEmpty)
                Button("すべて解除") { model.setAll(false) }
                    .disabled(model.items.isEmpty)
                Spacer()
                if model.isWorking { ProgressView().controlSize(.small) }
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button(tr("選んだ \(count: model.checkedCount) 個のファイルの変更を捨てる")) { confirmRevert() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canRevert)
                    .accessibilityIdentifier("revert-button")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func confirmRevert() {
        let count = model.checkedCount
        let ok = DailyAlert.confirm(
            title: tr("選んだ \(count: count) 個のファイルの変更を捨てますか？"),
            message: tr("コミットされていない変更が失われます。この操作は取り消せません。"),
            actionTitle: tr("変更を捨てる")
        )
        guard ok else { return }
        Task {
            if await model.revert() { onClose() }
        }
    }
}

private struct RevertRow: View {
    let item: RevertWindowModel.Item
    let onCheck: (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { item.isChecked }, set: onCheck))
                .toggleStyle(.checkbox)
                .labelsHidden()
            BadgeIcon(state: item.state)
            DailyPathText(path: item.id)
            Spacer(minLength: 6)
        }
        .frame(height: 22)
    }
}
