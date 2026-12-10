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

/// 「詳しいオプション」の戦略（-s）の選択肢。`ort（既定）` は何も付けない（今までと同じ引数）。
enum MergeStrategyChoice: String, CaseIterable, Identifiable {
    case standard
    case resolve
    case ours
    case subtree

    var id: String { rawValue }

    var strategy: HistoryOperations.MergeStrategy? {
        switch self {
        case .standard: return nil
        case .resolve: return .resolve
        case .ours: return .ours
        case .subtree: return .subtree
        }
    }

    /// 戦略のオプション（-X）を付けられるか（ort と subtree だけ）。
    var acceptsOptions: Bool { strategy?.acceptsOptions ?? true }
}

/// 「詳しいオプション」の戦略のオプション（-X）の選択肢。
enum MergeStrategyOptionChoice: String, CaseIterable, Identifiable {
    case noOption
    case ours
    case theirs
    case ignoreSpaceChange
    case ignoreAllSpace
    case renormalize
    case patience

    var id: String { rawValue }

    var option: HistoryOperations.MergeStrategyOption? {
        switch self {
        case .noOption: return nil
        case .ours: return .ours
        case .theirs: return .theirs
        case .ignoreSpaceChange: return .ignoreSpaceChange
        case .ignoreAllSpace: return .ignoreAllSpace
        case .renormalize: return .renormalize
        case .patience: return .patience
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
    /// 「詳しいオプション（マージのやり方）」を開いているか。既定は閉じる。
    var showsAdvanced = false
    /// 戦略（-s）。変えるときは `setStrategy` を通す（オプションを受け取らない戦略では、オプションを外す）。
    private(set) var strategy: MergeStrategyChoice = .standard
    /// 戦略のオプション（-X）。
    var strategyOption: MergeStrategyOptionChoice = .noOption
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
            fastForward: fastForward.value, squash: squash, noCommit: noCommit, message: useMessage ? message : nil,
            strategy: strategy.strategy, strategyOptions: effectiveStrategyOption.map { [$0] } ?? []
        )
    }

    /// 実際に付ける戦略のオプション。オプションを受け取らない戦略（resolve・ours）では付けない。
    private var effectiveStrategyOption: HistoryOperations.MergeStrategyOption? {
        strategy.acceptsOptions ? strategyOption.option : nil
    }

    /// 戦略を変える。オプションを受け取らない戦略にしたら、オプションは「なし」に戻す（付けないものを見せたままにしない）。
    func setStrategy(_ choice: MergeStrategyChoice) {
        strategy = choice
        if !choice.acceptsOptions { strategyOption = .noOption }
    }

    /// 既定（ort・オプションなし）以外を選んでいるとき、畳んだ見出しの右に出す短い説明（例: 「theirs」）。
    var advancedSummary: String? {
        let names = [strategy.strategy?.name, effectiveStrategyOption?.argument].compactMap { $0 }
        return names.isEmpty ? nil : names.joined(separator: " · ")
    }

    /// 選んだ戦略・オプションで、確かめずに変更を捨てることになるときの注意（橙の文）。実行前の確認にも出す。
    var strategyWarning: String? {
        HistoryDisplay.mergeStrategyWarning(strategy: strategy.strategy, option: effectiveStrategyOption, ref: source)
    }

    /// 選んだ戦略・オプションの、やりたいことの言葉での説明（灰色の文）。
    var strategyExplanations: [String] {
        [strategy.strategy?.explanation, effectiveStrategyOption?.explanation].compactMap { $0 }
    }

    /// ours では競合が起きない（相手の変更を取り込まない）ので、見込みの代わりにそう出す。
    var strategyCannotConflict: Bool { strategy == .ours }

    var problem: String? {
        HistoryDisplay.mergeProblem(source: source, options: options)
    }

    /// Merge が成功済み。同じマージをやり直せないよう、成功後はボタンを押せなくする。
    private(set) var hasCompleted = false

    var canRun: Bool { !isLoading && !isRunning && !hasCompleted && problem == nil }

    /// 変わったら「競合しそうか」を調べ直す（画面の `.task(id:)` から。前の調べは取り消される）。
    /// 見込みは ort で試し合わせるので、ほかの戦略を選んでいる間は調べない（空）。
    var conflictPreviewKey: [String] {
        let ref = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hasCompleted, !ref.isEmpty, strategy == .standard else { return [] }
        return [ref, effectiveStrategyOption?.argument ?? ""]
    }

    /// マージ元に選んだ相手と合わせたら競合しそうかを、作業ツリーと索引に触れずに調べる（`git merge-tree`）。
    /// 読むだけなので書き込みの順番待ちは通さない（`MergePreviewService` の説明）。
    @MainActor
    func refreshConflictPreview() async {
        conflictPreview = nil
        guard let ref = conflictPreviewKey.first else { return }
        let option = effectiveStrategyOption
        // 入力欄に打っている途中で何度も git を起こさないよう、少し待ってから調べる。
        do {
            try await Task.sleep(nanoseconds: 300_000_000)
        } catch {
            return
        }
        let result = await previewService.merge(ref, strategyOption: option)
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
        // 確かめずに変更を捨てる戦略・オプションでは、何が起きるかを実行の前にもう一度見せる。
        if let warning = model.strategyWarning {
            let confirmed = HistoryAlerts.confirm(
                message: tr("Merge を実行しますか？"), informative: warning, confirmTitle: "Merge"
            )
            guard confirmed else { return }
        }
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
                .disabled(model.strategy == .ours && !model.squash)
                .accessibilityIdentifier("merge-squash")
            Toggle("コミットしない（No commit: マージ中のまま止めて、内容を確かめてからコミットする）", isOn: $model.noCommit)
                .accessibilityIdentifier("merge-no-commit")
            Toggle("メッセージを指定する", isOn: $model.useMessage)
                .accessibilityIdentifier("merge-use-message")
            if model.useMessage {
                HistoryTextEditor(text: $model.message, placeholder: tr("マージコミットのメッセージ"))
            }

            Divider()
            MergeAdvancedOptions(model: model)

            if model.strategyCannotConflict {
                Label("この戦略では競合は起きません", systemImage: "checkmark")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("merge-strategy-no-conflict")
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

/// 畳んだ「詳しいオプション（マージのやり方）」: 戦略（-s）と戦略のオプション（-X）。
/// 選択肢の名前は git の名前にし、やりたいことの言葉を下に添える。変更を捨てる選択では、何が起きるかを橙の文で出す。
private struct MergeAdvancedOptions: View {
    @Bindable var model: MergeWindowModel

    var body: some View {
        DisclosureGroup(isExpanded: $model.showsAdvanced) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text("戦略（-s）")
                        .foregroundStyle(.secondary)
                        .frame(width: 170, alignment: .leading)
                    Picker("戦略（-s）", selection: Binding(get: { model.strategy }, set: { model.setStrategy($0) })) {
                        ForEach(MergeStrategyChoice.allCases) { choice in
                            if let strategy = choice.strategy {
                                Text(strategy.name).tag(choice)
                            } else {
                                Text("ort（既定）").tag(choice)
                            }
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 240, alignment: .leading)
                    .accessibilityIdentifier("merge-strategy")
                }
                HStack(spacing: 10) {
                    Text("戦略のオプション（-X）")
                        .foregroundStyle(.secondary)
                        .frame(width: 170, alignment: .leading)
                    Picker("戦略のオプション（-X）", selection: $model.strategyOption) {
                        ForEach(MergeStrategyOptionChoice.allCases) { choice in
                            if let option = choice.option {
                                Text(option.argument).tag(choice)
                            } else {
                                Text("なし").tag(choice)
                            }
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 240, alignment: .leading)
                    .disabled(!model.strategy.acceptsOptions)
                    .help("ort と subtree のときだけ選べます。")
                    .accessibilityIdentifier("merge-strategy-option")
                }
                if let warning = model.strategyWarning {
                    Text(warning)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("merge-strategy-warning")
                }
                ForEach(model.strategyExplanations, id: \.self) { text in
                    Text(text)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("merge-strategy-explanation")
                }
            }
            .padding(.leading, 18)
            .padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                Text("詳しいオプション（マージのやり方）")
                if !model.showsAdvanced, let summary = model.advancedSummary {
                    Text(summary)
                        .font(.system(size: 11))
                        .foregroundStyle(model.strategyWarning == nil ? Color.secondary : Color.orange)
                        .accessibilityIdentifier("merge-advanced-summary")
                }
            }
        }
        // 子の識別子（merge-strategy など）を残したまま、まとまりにも識別子を付ける。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("merge-advanced")
    }
}
