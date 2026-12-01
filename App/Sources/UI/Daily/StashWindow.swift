import AppKit
import Observation
import SwiftUI
import TerrapinCore

// MARK: - Stash Save

/// Stash Save 画面の状態。
@Observable
final class StashSaveModel {
    /// 何を退避するか。Finder でファイルを選んで開いたときだけ選べる。
    enum Scope: Hashable {
        /// 選んだファイル（フォルダはその中）の変更だけ（`git stash push -- <パス>`）。
        case selected
        /// すべての変更。
        case all
    }

    var message = ""
    var includeUntracked = false
    /// 何を退避するか。選んだファイルがあるときの既定は、選んだものだけ。
    var scope: Scope
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var resultText: String?
    private(set) var didSave = false

    let root: String
    /// Finder で選んだもの（リポジトリの最上位からの相対パス）。選ばずに開いたときは空。
    let selectedPaths: [String]
    private let operations: RepositoryOperations
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue, selectedPaths: [String] = []) {
        self.root = root
        self.selectedPaths = selectedPaths
        self.scope = selectedPaths.isEmpty ? .all : .selected
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var canSave: Bool { !isWorking && !didSave }
    /// 退避の対象に渡すパス。すべての変更なら空。
    var pathsToSave: [String] { scope == .selected ? selectedPaths : [] }

    @MainActor
    func save() async {
        guard canSave else { return }
        isWorking = true
        errorText = nil
        resultText = nil
        let operations = self.operations
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let untracked = includeUntracked
        let paths = pathsToSave
        do {
            let saved = try await queue.write(root: root) {
                try await operations.stashSave(message: text.isEmpty ? nil : text, includeUntracked: untracked, paths: paths)
            }
            if saved {
                didSave = true
                resultText = paths.isEmpty
                    ? tr("変更を退避しました。作業ツリーは最後のコミットの状態に戻っています。")
                    : tr("選んだファイルの変更を退避しました。ほかの変更はそのまま残っています。")
            } else if untracked {
                resultText = tr("退避する変更がありません。")
            } else {
                resultText = tr("退避する変更がありません。未追跡のファイルだけが増えている場合は、「未追跡ファイルも含める」を選んでください。")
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
                subtitle: tr("作業中の変更をいったん退避して、作業ツリーを最後のコミットの状態に戻します。")
            )
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                TextField("メッセージ（任意）", text: $model.message)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("stash-save-message")
                if !model.selectedPaths.isEmpty {
                    Picker("退避するもの", selection: $model.scope) {
                        Text(tr("選んだ \(count: model.selectedPaths.count) 個のファイルだけ"))
                            .help(model.selectedPaths.joined(separator: "\n"))
                            .tag(StashSaveModel.Scope.selected)
                        Text("すべての変更").tag(StashSaveModel.Scope.all)
                    }
                    .pickerStyle(.radioGroup)
                    .disabled(model.isWorking || model.didSave)
                    .accessibilityIdentifier("stash-save-scope")
                }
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
    /// Pop / Apply が競合で止まったときの案内。止まっていなければ nil。
    private(set) var conflictGuide: ConflictGuide?
    var selection: Int?

    /// 競合で止まったときに出す中身。
    struct ConflictGuide: Equatable {
        /// 止まった stash の番号（一覧に残っている）。
        let index: Int
        let paths: [String]
    }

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
        conflictGuide = nil
        let operations = self.operations
        // 破棄は、直前の操作として取り消せるように、破棄するコミットと説明を控える（Undo Last Operation）。
        let recorder = OperationRecorder.forApp(root: root, runner: runner)
        do {
            try await queue.write(root: root) {
                switch action {
                case .pop:
                    try await operations.stashPop(index: index)
                case .apply:
                    try await operations.stashApply(index: index)
                case .drop:
                    try await recorder.record(.stashDrop(index: index)) { try await operations.stashDrop(index: index) }
                }
            }
            switch action {
            case .pop: noticeText = tr("stash@{\(index)} を作業ツリーに戻し、一覧から消しました。")
            case .apply: noticeText = tr("stash@{\(index)} を作業ツリーに戻しました（一覧には残しています）。")
            case .drop: noticeText = tr("stash@{\(index)} を削除しました。")
            }
        } catch {
            errorText = DailyErrorText.describe(error)
            // 競合で止まったとき、git は stash を消さずに残す（Pop でも）。その旨と、解決の画面への入口を出す。
            if action != .drop {
                let paths = await conflictedPaths()
                if !paths.isEmpty { conflictGuide = ConflictGuide(index: index, paths: paths) }
            }
        }
        isWorking = false
        await load()
    }

    /// 選んだ退避を、`git apply` で当て直せるパッチのファイルとして保存する（退避は一覧に残す。作業ツリーも変えない）。
    /// 未追跡のファイルも退避した Stash では、そのファイルも「新しいファイル」としてパッチに入る。
    @MainActor
    func savePatch(to url: URL) async {
        guard let index = selection, !isWorking else { return }
        isWorking = true
        errorText = nil
        noticeText = nil
        do {
            let patch = try await operations.stashPatch(index: index)
            try patch.write(to: url, options: .atomic)
            noticeText = tr("stash@{\(index)} をパッチとして保存しました: \(url.path)")
            Log.host.notice("stash patch saved")
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isWorking = false
    }

    /// 競合しているファイルの一覧（git は競合の詳細を標準出力に出すため、状態から求める）。
    /// 状態を読めなかったときは、その理由をエラーの欄に足して空を返す。
    @MainActor
    private func conflictedPaths() async -> [String] {
        do {
            let result = try await runner.run(StatusService.statusArguments, in: root, readOnly: true)
            let report = try StatusParser.parse(result.stdout)
            return report.entries.filter { $0.state == .conflict }.map(\.path)
        } catch {
            errorText = (errorText.map { $0 + "\n\n" } ?? "") + tr("競合の状態を読めませんでした: ") + DailyErrorText.describe(error)
            return []
        }
    }
}

struct StashListView: View {
    @Bindable var model: StashListModel
    let onClose: () -> Void
    /// 競合の解決の画面（進行中の操作）を開く。nil なら案内にボタンを出さない。
    var onOpenConflicts: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(
                title: "Stash — \(model.repositoryName)",
                subtitle: tr("退避した変更の一覧です。選んで、戻す（Pop / Apply）か削除（Drop）できます。")
            )
            Divider()
            list
            if model.noticeText != nil || model.errorText != nil || model.conflictGuide != nil {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    if let noticeText = model.noticeText {
                        Text(noticeText)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.green)
                            .accessibilityIdentifier("stash-list-notice")
                    }
                    if let guide = model.conflictGuide {
                        conflictGuide(guide)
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
            Button("パッチとして保存…") { savePatch() }
                .disabled(!model.canAct)
                .help("選んだ Stash の中身を、パッチのファイルに書き出します。Stash は一覧に残ります。")
                .accessibilityIdentifier("stash-list-save-patch")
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

    /// 競合で止まったときの案内。stash は残っていること、競合しているファイル、解決の画面への入口。
    private func conflictGuide(_ guide: StashListModel.ConflictGuide) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("競合で止まりました。stash@{\(guide.index)} は消えずに一覧に残っています。競合を解決してから、不要になれば Drop してください。"))
                .font(.system(size: 12))
                .foregroundStyle(Color.orange)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("stash-conflict-guide")
            Text(tr("競合しているファイル: ") + guide.paths.joined(separator: ", "))
                .font(Theme.monospaced)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .accessibilityIdentifier("stash-conflict-paths")
            if let onOpenConflicts {
                Button("競合の解決を開く") { onOpenConflicts() }
                    .accessibilityIdentifier("stash-conflict-open")
            }
        }
    }

    private func savePatch() {
        guard let index = model.selection,
              let url = PanelChooser.chooseSaveLocation(suggestedName: "stash-\(index).patch")
        else { return }
        Task { await model.savePatch(to: url) }
    }

    private func confirmDrop() {
        guard let index = model.selection else { return }
        let ok = DailyAlert.confirm(
            title: tr("stash@{\(index)} を削除しますか？"),
            message: tr("退避した変更は戻せなくなります。この操作は取り消せません。"),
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
