import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Bisect の途中経過（いま調べているコミット、または原因と分かったコミット）。
struct BisectStep: Equatable {
    var hash: String
    var commit: Commit?
    /// 始めたあとの結果から分かったときだけ入る（すでに始まっていた bisect を開いたときは nil）。
    var revisionsLeft: Int?
    var estimatedSteps: Int?
}

/// Bisect 画面の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class BisectWindowModel {
    enum Phase: Equatable {
        case loading
        case notStarted
        case inProgress(BisectStep)
        case found(BisectStep)
    }

    private(set) var phase: Phase = .loading
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var branchNames: [String] = []
    private(set) var tagNames: [String] = []
    var badText = "HEAD"
    var goodText = ""

    let root: String
    private let runner: GitRunner
    private let service: BisectService
    private let history: HistoryOperations
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.runner = runner
        self.service = BisectService(runner: runner)
        self.history = HistoryOperations(root: root, runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var canStart: Bool {
        !isWorking
            && !badText.trimmingCharacters(in: .whitespaces).isEmpty
            && !goodText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        errorText = nil
        await syncState()
        do {
            let branches = try await LogService(runner: runner).branches(root: root)
            branchNames = branches.local.map(\.name) + branches.remote.map(\.name)
            tagNames = try await history.tags().map(\.name)
        } catch {
            errorText = ToolsText.describe(error)
        }
    }

    /// すでに bisect の途中なら、その状態を画面に反映する（始めた直後の結果が分からないときの代わり）。
    @MainActor
    private func syncState() async {
        do {
            let state = try await history.state()
            if state == .bisecting {
                let head = try await runner.run(["rev-parse", "HEAD"], in: root, readOnly: true)
                let hash = String(decoding: head.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let commit = await lookup(hash)
                phase = .inProgress(BisectStep(hash: hash, commit: commit))
            } else if phase == .loading {
                phase = .notStarted
            }
        } catch {
            errorText = ToolsText.describe(error)
            if phase == .loading { phase = .notStarted }
        }
    }

    @MainActor
    private func lookup(_ revision: String) async -> Commit? {
        do {
            return try await ToolsActions.lookupCommit(root: root, runner: runner, revision: revision)
        } catch {
            errorText = ToolsText.describe(error)
            return nil
        }
    }

    @MainActor
    private func apply(_ result: BisectResult) async {
        switch result {
        case let .continuing(next, left, steps):
            let commit = await lookup(next)
            phase = .inProgress(BisectStep(hash: next, commit: commit, revisionsLeft: left, estimatedSteps: steps))
        case let .found(hash):
            let commit = await lookup(hash)
            phase = .found(BisectStep(hash: hash, commit: commit))
        }
    }

    // MARK: - 操作

    @MainActor
    func start() async {
        guard canStart else { return }
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        let service = self.service
        let root = self.root
        let bad = badText.trimmingCharacters(in: .whitespaces)
        let good = goodText.trimmingCharacters(in: .whitespaces)
        do {
            let result = try await queue.write(root: root) {
                try await service.start(root: root, bad: bad, good: [good])
            }
            await apply(result)
        } catch {
            errorText = ToolsText.describe(error)
            // 途中まで進んで失敗したときのために、実際の状態を見直す。
            await syncState()
        }
    }

    @MainActor
    func mark(_ verdict: BisectVerdict) async {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        let service = self.service
        let root = self.root
        do {
            let result = try await queue.write(root: root) {
                try await service.mark(root: root, verdict)
            }
            await apply(result)
        } catch {
            errorText = ToolsText.describe(error)
        }
    }

    /// bisect を終えて、始める前の状態に戻す。取り消せないので、呼ぶ前に確認を出すこと。
    @MainActor
    func finish() async {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        let service = self.service
        let root = self.root
        do {
            try await queue.write(root: root) {
                try await service.reset(root: root)
            }
            phase = .notStarted
        } catch {
            errorText = ToolsText.describe(error)
        }
    }
}

struct BisectWindowView: View {
    @Bindable var model: BisectWindowModel
    /// 「差分を見る」が押されたとき、コミットのハッシュを知らせる。
    let onShowCommit: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ToolsHeader(
                title: "Bisect — \(model.repositoryName)",
                subtitle: tr("問題が入ったコミットを、good と bad の判定を繰り返して絞り込みます。")
            )
            Divider()
            BisectBody(model: model, onShowCommit: onShowCommit)
            if let errorText = model.errorText {
                Divider()
                ToolsErrorBox(text: errorText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
        }
        .task { await model.load() }
    }
}

private struct BisectBody: View {
    @Bindable var model: BisectWindowModel
    let onShowCommit: (String) -> Void

    var body: some View {
        switch model.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notStarted:
            BisectStartForm(model: model)
        case .inProgress(let step):
            BisectProgressView(model: model, step: step)
        case .found(let step):
            BisectFoundView(model: model, step: step, onShowCommit: onShowCommit)
        }
    }
}

private struct BisectStartForm: View {
    @Bindable var model: BisectWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("bad（問題がある新しいほう）")
                    .font(.system(size: 12, weight: .semibold))
                TextField("HEAD", text: $model.badText)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("bisect-bad-field")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("good（問題がなかった古いほう）")
                    .font(.system(size: 12, weight: .semibold))
                HStack(spacing: 8) {
                    TextField("ブランチ名・タグ名・ハッシュ", text: $model.goodText)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("bisect-good-field")
                    Menu("候補から選ぶ") {
                        ForEach(model.tagNames, id: \.self) { name in
                            Button(tr("タグ: ") + name) { model.goodText = name }
                        }
                        Divider()
                        ForEach(model.branchNames, id: \.self) { name in
                            Button(tr("ブランチ: ") + name) { model.goodText = name }
                        }
                    }
                    .fixedSize()
                }
            }
            Text("開始すると、作業ツリーが調べるコミットに切り替わります。終わったら「終了して元に戻る」で戻せます。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Bisect を開始") { Task { await model.start() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canStart)
                    .accessibilityIdentifier("bisect-start")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct BisectProgressView: View {
    @Bindable var model: BisectWindowModel
    let step: BisectStep

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("いま調べているコミット")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            if let commit = step.commit {
                CommitInfoCard(commit: commit, large: false)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("bisect-current-commit")
            } else {
                Text(step.hash)
                    .font(Theme.monospaced)
                    .textSelection(.enabled)
            }
            if let left = step.revisionsLeft, let steps = step.estimatedSteps {
                Text(BisectDisplay.progressText(revisionsLeft: left, estimatedSteps: steps))
                    .font(.system(size: 12))
                    .accessibilityIdentifier("bisect-progress")
            }
            Text("作業ツリーはこのコミットに切り替わっています。動作を確かめて、判定してください。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Good") { Task { await model.mark(.good) } }
                    .accessibilityIdentifier("bisect-good")
                Button("Bad") { Task { await model.mark(.bad) } }
                    .accessibilityIdentifier("bisect-bad")
                Button("Skip") { Task { await model.mark(.skip) } }
                    .accessibilityIdentifier("bisect-skip")
                if model.isWorking { ProgressView().controlSize(.small) }
            }
            .controlSize(.large)
            .disabled(model.isWorking)
            Spacer(minLength: 0)
            HStack {
                Spacer()
                BisectFinishButton(model: model)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct BisectFoundView: View {
    @Bindable var model: BisectWindowModel
    let step: BisectStep
    let onShowCommit: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("原因のコミットが見つかりました", systemImage: "scope")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.green)
                .accessibilityIdentifier("bisect-found")
            if let commit = step.commit {
                CommitInfoCard(commit: commit, large: true)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("bisect-found-commit")
            } else {
                Text(step.hash)
                    .font(Theme.monospaced)
                    .textSelection(.enabled)
            }
            HStack(spacing: 10) {
                Button("ハッシュをコピー") { ToolsActions.copy(step.hash) }
                Button("差分を見る") { onShowCommit(step.hash) }
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                BisectFinishButton(model: model)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct BisectFinishButton: View {
    @Bindable var model: BisectWindowModel

    var body: some View {
        Button("終了して元に戻る") { confirmAndFinish() }
            .disabled(model.isWorking)
            .accessibilityIdentifier("bisect-finish")
    }

    private func confirmAndFinish() {
        let agreed = ToolsActions.confirm(
            title: tr("Bisect を終了して元に戻しますか？"),
            message: tr("調べた結果の記録は消え、作業ツリーは Bisect を始める前の状態に戻ります。"),
            button: tr("終了して元に戻る")
        )
        guard agreed else { return }
        Task { await model.finish() }
    }
}
