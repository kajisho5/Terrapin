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
        case .cherryPick: return "選んだコミットの変更を、現在のブランチに新しいコミットとして取り込みます。"
        case .revert: return "選んだコミットの変更を打ち消すコミットを、現在のブランチに作ります。元のコミットは残ります。"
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

    private let hashes: [String]
    private let logService: LogService
    private let operations: HistoryOperations
    private let queue: RepositoryQueue

    init(kind: PickRevertKind, root: String, runner: GitRunner, queue: RepositoryQueue, hashes: [String]) {
        self.kind = kind
        self.root = root
        self.hashes = hashes
        self.logService = LogService(runner: runner)
        self.operations = HistoryOperations(root: root, runner: runner)
        self.queue = queue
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
        if items.isEmpty { return "対象のコミットがありません。" }
        return HistoryDisplay.mainlineProblem(parentCounts: parentCounts, mainline: mainlineValue)
    }

    var canRun: Bool { !isRunning && !isLoading && problem == nil }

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
                completedText = "\(kind.rawValue) が完了しました。"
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
                subtitle: model.kind.explanation + "（現在のブランチ: \(model.currentBranch ?? "detached HEAD")）"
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
                HistorySectionTitle(text: "対象のコミット（この順に処理します）")
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            if model.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.items) { item in
                    PickRevertItemRow(item: item)
                }
                .listStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PickRevertItemRow: View {
    let item: PickRevertWindowModel.Item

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
                Text("マージ（親 \(item.parentCount) 個）")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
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
                            Text("\(number) 番目の親").tag(number)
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
    }
}
