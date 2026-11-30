import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// コミットを取り込む（Cherry-pick）か、打ち消す（Revert Commit）か。
enum PickRevertKind: String {
    case cherryPick = "Cherry-pick"
    case revert = "Revert Commit"

    var explanation: String {
        switch self {
        case .cherryPick: return tr("選んだコミットの変更を、現在のブランチに新しいコミットとして取り込みます。")
        case .revert: return tr("選んだコミットの変更を打ち消すコミットを、現在のブランチに作ります。元のコミットは残ります。")
        }
    }
}

/// Cherry-pick / Revert Commit の確認画面の状態。
@Observable
final class PickRevertWindowModel {
    struct Item: Identifiable, Equatable {
        let id: String          // 完全なハッシュ
        let shortHash: String
        let subject: String
        let parentCount: Int
    }

    let kind: PickRevertKind
    let root: String
    private(set) var items: [Item] = []
    private(set) var currentBranch: String?
    private(set) var isLoading = true
    private(set) var isRunning = false
    private(set) var completedText: String?
    private(set) var errorText: String?
    private(set) var hasOngoingOperation = false
    /// `-x`（Cherry-pick のみ）。
    var recordOrigin = false
    /// 基準にする親の番号。0 は未指定。
    var mainline = 0
    /// 足すコミットの入力欄（Cherry-pick のみ。ハッシュか参照の名前）。
    var newCommit = ""
    private(set) var isAdding = false
    /// コミットを足せなかった理由。
    private(set) var addProblem: String?
    /// 実行する前の「競合しそうか」。nil は未調査か調べ中。
    private(set) var conflictPreview: MergePreview?

    private let hashes: [String]
    private let logService: LogService
    private let operations: HistoryOperations
    private let queue: RepositoryQueue
    private let previewService: MergePreviewService

    init(kind: PickRevertKind, root: String, runner: GitRunner, queue: RepositoryQueue, hashes: [String]) {
        self.kind = kind
        self.root = root
        self.hashes = hashes
        self.logService = LogService(runner: runner)
        self.operations = HistoryOperations(root: root, runner: runner)
        self.queue = queue
        self.previewService = MergePreviewService(root: root, runner: runner)
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var parentCounts: [Int] { items.map(\.parentCount) }

    var mainlineChoices: [Int] {
        HistoryDisplay.mainlineChoices(parentCounts: parentCounts)
    }

    private var mainlineValue: Int? {
        mainline == 0 ? nil : mainline
    }

    var problem: String? {
        if isLoading { return nil }
        if items.isEmpty { return tr("対象のコミットがありません。") }
        return HistoryDisplay.mainlineProblem(parentCounts: parentCounts, mainline: mainlineValue)
    }

    var canRun: Bool { !isRunning && !isLoading && !isAdding && problem == nil }

    /// 変わったら「競合しそうか」を調べ直す（画面の `.task(id:)` から。前の調べは取り消される）。
    /// 読み込み中・実行の後・実行できない間は空（調べない）。
    var conflictPreviewKey: [String] {
        guard !isLoading, !isRunning, completedText == nil, problem == nil else { return [] }
        return items.map(\.id) + ["mainline=\(mainline)"]
    }

    /// 対象のコミットをこの順に当てたら競合しそうかを、作業ツリーと索引に触れずに調べる（`git merge-tree`）。
    /// 最初に競合しそうなコミットまで。読むだけなので書き込みの順番待ちは通さない（`MergePreviewService` の説明）。
    @MainActor
    func refreshConflictPreview() async {
        conflictPreview = nil
        guard !conflictPreviewKey.isEmpty else { return }
        let targets = items.map(\.id)
        let mainline = mainlineValue
        let result: MergePreview
        switch kind {
        case .cherryPick: result = await previewService.cherryPick(targets, mainline: mainline)
        case .revert: result = await previewService.revert(targets, mainline: mainline)
        }
        guard !Task.isCancelled else { return }
        ConflictPreviewLog.record(result, screen: kind.rawValue)
        conflictPreview = result
    }

    /// コミットを足せるのは Cherry-pick だけ（Revert Commit は履歴画面で選んだものを打ち消す）。
    var canAddCommits: Bool { kind == .cherryPick }

    var canAdd: Bool {
        canAddCommits && !isAdding && !isRunning && !isLoading && completedText == nil
            && !newCommit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 入力欄のコミットを対象に足す。古い順（先に適用する順）を保つ位置に入れる。
    @MainActor
    func addCommit() async {
        let name = newCommit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canAdd else { return }
        isAdding = true
        addProblem = nil
        defer { isAdding = false }
        do {
            let found = try await logService.commits(root: root, query: LogQuery(scope: .ref(name), maxCount: 1))
            guard let commit = found.first else {
                addProblem = tr("「\(name)」に当たるコミットが見つかりません。")
                return
            }
            if items.contains(where: { $0.id == commit.hash }) {
                addProblem = tr("\(commit.shortHash) はすでに対象に入っています。")
                return
            }
            var isAncestorOfExisting: [Bool] = []
            for item in items {
                isAncestorOfExisting.append(try await operations.isAncestor(commit.hash, of: item.id))
            }
            let index = HistoryDisplay.oldestFirstInsertionIndex(isAncestorOfExisting: isAncestorOfExisting)
            items.insert(
                Item(id: commit.hash, shortHash: commit.shortHash, subject: commit.subject, parentCount: commit.parents.count),
                at: index
            )
            newCommit = ""
        } catch {
            addProblem = HistoryText.describe(error)
        }
    }

    func removeItem(_ id: String) {
        items.removeAll { $0.id == id }
    }

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        var loaded: [Item] = []
        do {
            currentBranch = try await logService.currentBranch(root: root)
            for hash in hashes {
                let found = try await logService.commits(root: root, query: LogQuery(scope: .ref(hash), maxCount: 1))
                guard let commit = found.first else { continue }
                loaded.append(Item(id: commit.hash, shortHash: commit.shortHash, subject: commit.subject, parentCount: commit.parents.count))
            }
        } catch {
            errorText = HistoryText.describe(error)
        }
        items = loaded
        isLoading = false
    }

    /// - Returns: 競合で止まり、進行中の操作の画面を開くべきなら true。
    @MainActor
    func run() async -> Bool {
        guard canRun else { return false }
        isRunning = true
        errorText = nil
        completedText = nil
        hasOngoingOperation = false
        defer { isRunning = false }
        let operations = self.operations
        let targets = items.map(\.id)
        let mainline = mainlineValue
        let recordOrigin = self.recordOrigin
        do {
            let result: HistoryResult
            switch kind {
            case .cherryPick:
                let options = HistoryOperations.CherryPickOptions(recordOrigin: recordOrigin, mainline: mainline)
                result = try await queue.write(root: root) { try await operations.cherryPick(targets, options: options) }
            case .revert:
                let options = HistoryOperations.RevertOptions(mainline: mainline)
                result = try await queue.write(root: root) { try await operations.revert(targets, options: options) }
            }
            switch result {
            case .completed:
                completedText = tr("\(kind.rawValue) が完了しました。")
                return false
            case .conflicted, .paused:
                return true
            }
        } catch {
            errorText = HistoryText.describe(error)
            hasOngoingOperation = await HistoryOngoing.exists(operations)
            return false
        }
    }
}

struct PickRevertWindowView: View {
    @Bindable var model: PickRevertWindowModel
    let onClose: () -> Void
    let onConflicts: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HistoryHeader(
                title: "\(model.kind.rawValue) — \(model.repositoryName)",
                subtitle: model.kind.explanation + tr("（現在のブランチ: \(model.currentBranch ?? "detached HEAD")）")
            )
            Divider()
            PickRevertItemList(model: model)
            Divider()
            PickRevertOptions(model: model)
            footer
        }
        .task { await model.load() }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.hasOngoingOperation {
                Button("進行中の操作を開く") { onConflicts() }
            }
            Spacer()
            if model.isRunning {
                ProgressView().controlSize(.small)
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
            Button(model.kind.rawValue) { run() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canRun || model.completedText != nil)
                .accessibilityIdentifier("pick-revert-run")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func run() {
        Task {
            guard await model.run() else { return }
            onConflicts()
            onClose()
        }
    }
}

private struct PickRevertItemList: View {
    @Bindable var model: PickRevertWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                HistorySectionTitle(text: tr("対象のコミット（この順に処理します）"))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            if model.canAddCommits {
                PickRevertAddBar(model: model)
            }
            if model.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.items) { item in
                    PickRevertItemRow(
                        item: item,
                        onRemove: model.canAddCommits && model.completedText == nil && !model.isRunning
                            ? { model.removeItem(item.id) } : nil
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("pick-revert-row-\(item.id)")
                }
                .listStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 対象にコミットを足す欄（Cherry-pick のみ）。
private struct PickRevertAddBar: View {
    @Bindable var model: PickRevertWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("足すコミット（ハッシュ・ブランチ・タグ）", text: $model.newCommit)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .onSubmit { Task { await model.addCommit() } }
                    .accessibilityIdentifier("pick-revert-add-field")
                Button("追加") { Task { await model.addCommit() } }
                    .disabled(!model.canAdd)
                    .accessibilityIdentifier("pick-revert-add")
                if model.isAdding {
                    ProgressView().controlSize(.small)
                }
            }
            Text("足したコミットは古いもの（先に作られたもの）から順に取り込むよう並べます。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            if let problem = model.addProblem {
                HistoryProblemText(text: problem)
                    .accessibilityIdentifier("pick-revert-add-problem")
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }
}

private struct PickRevertItemRow: View {
    let item: PickRevertWindowModel.Item
    /// nil なら「外す」を出さない。
    let onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Text(item.shortHash)
                .font(Theme.monospaced)
                .foregroundStyle(.secondary)
            Text(item.subject)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            if item.parentCount > 1 {
                Text(tr("マージ（親 \(count: item.parentCount) 個）"))
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
            if let onRemove {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("対象から外す")
                .accessibilityIdentifier("pick-revert-remove-\(item.id)")
            }
        }
        .frame(height: 22)
    }
}

private struct PickRevertOptions: View {
    @Bindable var model: PickRevertWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.kind == .cherryPick {
                Toggle("取り込んだコミットのメッセージに、元のコミットのハッシュを書き足す（-x）", isOn: $model.recordOrigin)
                    .accessibilityIdentifier("pick-revert-record-origin")
            }
            if !model.mainlineChoices.isEmpty {
                HStack(spacing: 8) {
                    Text("マージコミットの基準にする親")
                    Picker("基準にする親", selection: $model.mainline) {
                        Text("選んでください").tag(0)
                        ForEach(model.mainlineChoices, id: \.self) { number in
                            Text(tr("\(number) 番目の親")).tag(number)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
                Text("通常は 1 番目の親（マージした先のブランチ）を選びます。その親との差分が対象になります。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            ConflictPreviewLine(preview: model.conflictPreview, identifierPrefix: "pick-revert", sequential: true)
            if let problem = model.problem {
                HistoryProblemText(text: problem)
            }
            if let completed = model.completedText {
                HistoryDoneText(text: completed)
            }
            if let errorText = model.errorText {
                HistoryErrorBox(text: errorText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .task(id: model.conflictPreviewKey) { await model.refreshConflictPreview() }
    }
}
