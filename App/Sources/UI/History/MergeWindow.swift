import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Merge の早送りの扱い（画面の選択肢）。
enum MergeFastForwardChoice: String, CaseIterable, Identifiable {
    case allowed
    case never
    case only

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allowed: return tr("Fast-forward を許可")
        case .never: return "No fast-forward"
        case .only: return "Fast-forward only"
        }
    }

    var value: HistoryOperations.MergeOptions.FastForward {
        switch self {
        case .allowed: return .allowed
        case .never: return .never
        case .only: return .only
        }
    }
}

/// Merge 画面の状態。
@Observable
final class MergeWindowModel {
    private(set) var sources: [String] = []
    private(set) var currentBranch: String?
    private(set) var isLoading = true
    private(set) var isRunning = false
    private(set) var completedText: String?
    private(set) var errorText: String?
    /// 失敗のあとに、続行・中止できる途中の操作が残っている。
    private(set) var hasOngoingOperation = false
    var source = ""
    var fastForward: MergeFastForwardChoice = .allowed
    var squash = false
    var noCommit = false
    var useMessage = false
    var message = ""
    /// 合わせる前の「競合しそうか」。nil は未調査か調べ中。
    private(set) var conflictPreview: MergePreview?

    let root: String
    private let runner: GitRunner
    private let operations: HistoryOperations
    private let queue: RepositoryQueue
    private let previewService: MergePreviewService

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.runner = runner
        self.operations = HistoryOperations(root: root, runner: runner)
        self.queue = queue
        self.previewService = MergePreviewService(root: root, runner: runner)
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var options: HistoryOperations.MergeOptions {
        HistoryOperations.MergeOptions(
            fastForward: fastForward.value, squash: squash, noCommit: noCommit, message: useMessage ? message : nil
        )
    }

    var problem: String? {
        HistoryDisplay.mergeProblem(source: source, options: options)
    }

    /// Merge が成功済み。同じマージをやり直せないよう、成功後はボタンを押せなくする。
    private(set) var hasCompleted = false

    var canRun: Bool { !isLoading && !isRunning && !hasCompleted && problem == nil }

    /// 変わったら「競合しそうか」を調べ直す（画面の `.task(id:)` から。前の調べは取り消される）。
    var conflictPreviewKey: String {
        hasCompleted ? "" : source.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// マージ元に選んだ相手と合わせたら競合しそうかを、作業ツリーと索引に触れずに調べる（`git merge-tree`）。
    /// 読むだけなので書き込みの順番待ちは通さない（`MergePreviewService` の説明）。
    @MainActor
    func refreshConflictPreview() async {
        conflictPreview = nil
        let ref = conflictPreviewKey
        guard !ref.isEmpty else { return }
        // 入力欄に打っている途中で何度も git を起こさないよう、少し待ってから調べる。
        do {
            try await Task.sleep(nanoseconds: 300_000_000)
        } catch {
            return
        }
        let result = await previewService.merge(ref)
        guard !Task.isCancelled else { return }
        ConflictPreviewLog.record(result, screen: "merge")
        conflictPreview = result
    }

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        do {
            let branches = try await LogService(runner: runner).branches(root: root)
            let tags = try await operations.tags()
            currentBranch = branches.current
            sources = HistoryDisplay.mergeSources(branches: branches, tagNames: tags.map(\.name))
        } catch {
            errorText = HistoryText.describe(error)
        }
        isLoading = false
    }

    /// - Returns: 競合や --no-commit で止まり、進行中の操作の画面を開くべきなら true。
    @MainActor
    func run() async -> Bool {
        guard canRun else { return false }
        isRunning = true
        errorText = nil
        completedText = nil
        hasOngoingOperation = false
        defer { isRunning = false }
        let operations = self.operations
        let ref = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = self.options
        do {
            // Fast-forward only で早送りできないときは、git に任せて失敗させる前に、理由を日本語で出して止める
            // （git の失敗の文面は英語で、利用者の設定やバージョンで変わるため）。
            if options.fastForward == .only, !(try await operations.isAncestor("HEAD", of: ref)) {
                errorText = tr("Fast-forward only を選んでいますが、早送りできないためマージしませんでした。")
                    + tr("現在のブランチに、\(ref) に含まれていないコミットがあります。")
                    + tr("マージコミットを作ってよければ「Fast-forward を許可」を、相手の上に載せ直すなら Rebase を使ってください。")
                return false
            }
            // 直前の操作を取り消せるように、前後の位置を控える（Undo Last Operation）。控えの失敗では操作を止めない。
            let recorder = OperationRecorder.forApp(root: root, runner: runner)
            let result = try await queue.write(root: root) {
                try await recorder.record(.merge(ref: ref)) { try await operations.merge(ref: ref, options: options) }
            }
            switch result {
            case .completed:
                hasCompleted = true
                completedText = options.squash
                    ? tr("変更を 1 つにまとめて索引に載せました。Commit 画面でコミットしてください。")
                    : tr("Merge が完了しました。")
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

struct MergeWindowView: View {
    @Bindable var model: MergeWindowModel
    let onClose: () -> Void
    /// 競合などで止まったときに、進行中の操作の画面を開く。
    let onConflicts: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HistoryHeader(
                title: "Merge — \(model.repositoryName)",
                subtitle: tr("選んだブランチやタグを、現在のブランチ（\(model.currentBranch ?? "detached HEAD")）に取り込みます。")
            )
            Divider()
            ScrollView {
                MergeOptionsForm(model: model)
                    .padding(14)
            }
            Divider()
            footer
        }
        .task { await model.load() }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.hasOngoingOperation {
                Button("進行中の操作を開く") { onConflicts() }
                    .accessibilityIdentifier("merge-open-conflicts")
            }
            Spacer()
            if model.isRunning {
                ProgressView().controlSize(.small)
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("merge-close")
            Button("Merge") { run() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canRun)
                .accessibilityIdentifier("merge-button")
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

private struct MergeOptionsForm: View {
    @Bindable var model: MergeWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HistorySectionTitle(text: tr("マージ元"))
            RefChoiceField(
                text: $model.source, choices: model.sources, placeholder: tr("ブランチ・タグ・コミット"), identifier: "merge-source"
            )

            HistorySectionTitle(text: tr("オプション"))
            Picker("早送り", selection: $model.fastForward) {
                ForEach(MergeFastForwardChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("merge-fast-forward")
            Toggle("Squash（変更を 1 つにまとめて索引に載せるだけで、コミットはしない）", isOn: $model.squash)
                .accessibilityIdentifier("merge-squash")
            Toggle("コミットしない（No commit: マージ中のまま止めて、内容を確かめてからコミットする）", isOn: $model.noCommit)
                .accessibilityIdentifier("merge-no-commit")
            Toggle("メッセージを指定する", isOn: $model.useMessage)
                .accessibilityIdentifier("merge-use-message")
            if model.useMessage {
                HistoryTextEditor(text: $model.message, placeholder: tr("マージコミットのメッセージ"))
            }

            ConflictPreviewLine(preview: model.conflictPreview, identifierPrefix: "merge", sequential: false)
            if let problem = model.problem {
                HistoryProblemText(text: problem)
            }
            if let completed = model.completedText {
                HistoryDoneText(text: completed)
            }
            if let errorText = model.errorText {
                HistoryErrorBox(text: errorText)
                    .accessibilityIdentifier("merge-error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: model.conflictPreviewKey) { await model.refreshConflictPreview() }
    }
}
