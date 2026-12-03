import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// 通信を伴う操作の種類。
enum OperationKind: String, Sendable {
    case fetch = "Fetch"
    case pull = "Pull"
    case push = "Push"
    case sync = "Sync"

    var explanation: String {
        switch self {
        case .fetch: return tr("リモートの最新の状態を取得します。手元のファイルは変わりません。")
        case .pull: return tr("リモートの変更を取得して、現在のブランチに取り込みます。")
        case .push: return tr("現在のブランチのコミットをリモートへ送ります。")
        case .sync: return tr("Pull で取り込んだあと、Push で送ります。")
        }
    }

    /// 送受信の予定を見せる操作か。
    var showsPlan: Bool { self != .fetch }
}

/// サブモジュールの扱いの選択肢（「指定しない」を含む）。
enum SubmoduleChoice: String, CaseIterable, Identifiable {
    case unspecified
    case check
    case onDemand
    case no

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unspecified: return tr("指定しない")
        case .check: return tr("check（未送信なら止める）")
        case .onDemand: return tr("on-demand（先に送る）")
        case .no: return tr("no（確かめない）")
        }
    }

    var recursion: SubmoduleRecursion? {
        switch self {
        case .unspecified: return nil
        case .check: return .check
        case .onDemand: return .onDemand
        case .no: return .no
        }
    }
}

/// Pull / Push / Fetch の進み具合を見せる画面の状態。
@Observable
final class OperationWindowModel {
    enum Phase: Equatable {
        case idle
        case running
        case succeeded
        case failed(String)
        case cancelled
    }

    struct Line: Identifiable, Equatable {
        let id: Int
        var text: String
    }

    let kind: OperationKind
    let root: String
    /// Push で、ブランチの代わりに送るタグ（参照ブラウザのタグの「Push...」から開いたとき）。nil ならブランチを送る。
    let pushTag: String?

    // MARK: 共通のオプション

    /// 選んでいるリモート。リモートが 1 つも無ければ空。
    var remote = ""
    var prune = false
    var showsDetails = false

    // MARK: Push のオプション

    /// 送るローカルブランチ。空なら現在のブランチ。
    var localBranch = ""
    /// リモート側のブランチ名。空なら同じ名前。
    var remoteBranch = ""
    var pushAllBranches = false
    var pushTags: PushTagMode = .none
    var setUpstream = false
    var force: PushForce = .none
    var submodules: SubmoduleChoice = .unspecified

    // MARK: Pull / Fetch のオプション

    /// 取り込むリモート側のブランチ。空なら上流。
    var pullRemoteBranch = ""
    var integration: PullIntegration = .merge
    var squash = false
    var noCommit = false
    var fetchTags: TagFetchMode = .automatic
    var fetchAllRemotes = false
    /// 浅い取得の深さ。空なら指定しない。
    var depthText = ""

    /// 以前の画面との互換のため（Rebase で取り込むか）。
    var rebase: Bool {
        get { integration == .rebase }
        set { integration = newValue ? .rebase : .merge }
    }

    /// 以前の画面との互換のため（Force with lease で送るか）。
    var forceWithLease: Bool {
        get { force == .forceWithLease }
        set { force = newValue ? .forceWithLease : .none }
    }

    // MARK: 読み込んだ情報

    private(set) var remotes: [String] = []
    private(set) var localBranches: [String] = []
    private(set) var currentBranch: String?
    private(set) var plan: TransferPlan?
    private(set) var isLoadingPlan = false
    private(set) var planLoaded = false
    private(set) var loadError: String?

    private(set) var lines: [Line] = []
    private(set) var phase: Phase = .idle
    /// 認証で失敗したときの、次にすることの案内。それ以外の失敗や成功のときは nil。
    private(set) var authenticationAdvice: String?

    private let runner: GitRunner
    private let operations: RepositoryOperations
    private let queue: RepositoryQueue
    /// 操作の前後に実行するクライアント側フック（設定の「フック」タブで登録したもの）。
    private let hooks: ClientHookGate
    private var task: Task<Void, Never>?
    private var nextLineID = 0
    private var lastLineIndex: [GitOutputSource: Int] = [:]
    private var planGeneration = 0
    /// 実行が終わったとき（成功・失敗・中止）に呼ばれる。終わった操作の通知に使う。
    @ObservationIgnored var onFinished: ((CompletionNotice.Completion) -> Void)?

    init(
        kind: OperationKind, root: String, runner: GitRunner, queue: RepositoryQueue,
        hookStorePath: String = HooksModel.storePath, pushTag: String? = nil
    ) {
        self.kind = kind
        self.root = root
        self.pushTag = kind == .push ? pushTag : nil
        self.runner = runner
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.queue = queue
        // フックは git と同じ環境（ログインシェルから引き継いだ PATH など）で動かす。
        self.hooks = ClientHookGate(storePath: hookStorePath, environment: runner.baseEnvironment)
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    /// 画面の上に出す説明。タグを送るときはそのタグの名前を出す。
    var explanation: String {
        guard let pushTag else { return kind.explanation }
        return tr("タグ「\(pushTag)」をリモートへ送ります。ブランチは送りません。")
    }
    /// 送受信の予定（コミットの一覧）を見せるか。タグだけを送るときは比べるブランチが無いので見せない。
    var showsPlan: Bool { kind.showsPlan && pushTag == nil }
    var isRunning: Bool { phase == .running }
    var hasMultipleRemotes: Bool { remotes.count > 1 }

    // MARK: - オプションの組み立て

    /// git に渡すリモート名。リモートが複数あって選べるとき、またはブランチを名指しするときだけ渡す。
    /// それ以外は git の既定（上流の設定）に任せる。
    private func effectiveRemote(needed: Bool) -> String? {
        guard !remote.isEmpty else { return nil }
        return hasMultipleRemotes || needed ? remote : nil
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    var pushOptions: PushOptions {
        if let pushTag {
            return PushOptions(
                remote: remote.isEmpty ? nil : remote, force: force, recurseSubmodules: submodules.recursion, tag: pushTag
            )
        }
        // 現在のブランチを選んでいるときは名指ししない（git の既定どおり上流へ送る）。
        var local: String? = Self.nonEmpty(localBranch)
        if pushAllBranches || local == currentBranch { local = nil }
        let target: String? = pushAllBranches ? nil : Self.nonEmpty(remoteBranch)
        let needsRemote = local != nil || target != nil || setUpstream
        return PushOptions(
            remote: effectiveRemote(needed: needsRemote), localBranch: local, remoteBranch: target,
            allBranches: pushAllBranches, tags: pushTags, setUpstream: setUpstream, force: force,
            recurseSubmodules: submodules.recursion
        )
    }

    var pullOptions: PullOptions {
        let target = Self.nonEmpty(pullRemoteBranch)
        return PullOptions(
            remote: effectiveRemote(needed: target != nil), remoteBranch: target, integration: integration,
            squash: squash, noCommit: noCommit, tags: fetchTags, prune: prune
        )
    }

    /// 深さの欄が数字でないときは 0（= 誤りとして扱わせる）。
    private var depth: Int? {
        guard let text = Self.nonEmpty(depthText) else { return nil }
        return Int(text) ?? 0
    }

    var fetchOptions: FetchOptions {
        FetchOptions(
            remote: fetchAllRemotes ? nil : effectiveRemote(needed: false), allRemotes: fetchAllRemotes,
            prune: prune, tags: fetchTags, depth: depth
        )
    }

    /// Sync の Pull 側。まとめる・止めるの指定は、続けて Push するので使わない。
    private var syncPullOptions: PullOptions {
        PullOptions(remote: effectiveRemote(needed: false), integration: integration, tags: fetchTags, prune: prune)
    }

    /// Sync の Push 側。
    private var syncPushOptions: PushOptions {
        PushOptions(
            remote: effectiveRemote(needed: setUpstream), tags: pushTags, setUpstream: setUpstream, force: force,
            recurseSubmodules: submodules.recursion
        )
    }

    /// 実行前に分かる指定の誤り。無ければ nil。
    var optionsProblem: String? {
        do {
            switch kind {
            case .fetch:
                _ = try FetchOptions.arguments(fetchOptions)
            case .pull:
                _ = try PullOptions.arguments(pullOptions)
            case .push:
                _ = try PushOptions.arguments(pushOptions, currentBranch: currentBranch)
            case .sync:
                _ = try PullOptions.arguments(syncPullOptions)
                _ = try PushOptions.arguments(syncPushOptions, currentBranch: currentBranch)
            }
            return nil
        } catch {
            return Self.describe(error)
        }
    }

    /// 実行の前に確認が必要か（lease なしの Force）。
    var needsForceConfirmation: Bool {
        (kind == .push || kind == .sync) && force == .force
    }

    static func describe(_ error: Error) -> String {
        if let transfer = error as? TransferOptionsError { return transfer.message }
        if let hook = error as? ClientHookGateError { return hook.message }
        if let operation = error as? RepositoryOperationError {
            switch operation {
            case .invalidArgument(let name): return tr("使えない名前です: \(name)")
            case .detachedHead: return tr("ブランチ上にいない（detached HEAD）ため、送るブランチを選んでください。")
            default: break
            }
        }
        return CommitWindowModel.describe(error)
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        loadError = nil
        do {
            let history = HistoryOperations(root: root, runner: runner)
            remotes = try await history.remotes().map(\.name)
            let branches = try await LogService(runner: runner).branches(root: root)
            currentBranch = branches.current
            localBranches = branches.local.map(\.name)
            if localBranch.isEmpty, let current = branches.current { localBranch = current }
            if remote.isEmpty || !remotes.contains(remote) {
                let upstream = branches.local.first(where: { $0.isCurrent })?.upstream
                remote = Self.defaultRemote(remotes: remotes, upstream: upstream)
            }
        } catch {
            loadError = Self.describe(error)
        }
        await loadPlan()
    }

    /// 上流のリモート、無ければ origin、無ければ最初のリモート。
    private static func defaultRemote(remotes: [String], upstream: String?) -> String {
        if let upstream {
            // リモート名に `/` が入ることがあるので、いちばん長く一致するものを選ぶ。
            let matches = remotes.filter { upstream.hasPrefix($0 + "/") }
            if let best = matches.max(by: { $0.count < $1.count }) { return best }
        }
        if remotes.contains("origin") { return "origin" }
        return remotes.first ?? ""
    }

    /// 送受信の予定を読み直す。リモート側のブランチ名が入力されていればそれと、なければ上流と比べる。
    @MainActor
    func loadPlan() async {
        guard showsPlan else { return }
        planGeneration += 1
        let generation = planGeneration
        isLoadingPlan = true
        let operations = self.operations
        let local: String? = kind == .push ? Self.nonEmpty(localBranch) : nil
        let typed: String?
        switch kind {
        case .push: typed = pushAllBranches ? nil : Self.nonEmpty(remoteBranch)
        case .pull: typed = Self.nonEmpty(pullRemoteBranch)
        default: typed = nil
        }
        let remoteName: String? = typed != nil && !remote.isEmpty ? remote : nil
        do {
            let loaded = try await operations.transferPlan(
                localBranch: local, remote: remoteName, remoteBranch: remoteName == nil ? nil : typed
            )
            guard generation == planGeneration else { return }
            plan = loaded
        } catch {
            guard generation == planGeneration else { return }
            plan = nil
            loadError = Self.describe(error)
        }
        isLoadingPlan = false
        planLoaded = true
    }

    // MARK: - 実行

    @MainActor
    func start() {
        guard !isRunning, optionsProblem == nil else { return }
        lines = []
        lastLineIndex = [:]
        authenticationAdvice = nil
        phase = .running
        task = Task { await self.run() }
    }

    func cancel() {
        task?.cancel()
    }

    @MainActor
    private func run() async {
        // git の出力は別のスレッドから届く。届いた順を保ったまま、メインスレッドで画面に足す。
        let (stream, continuation) = AsyncStream<GitOutputLine>.makeStream()
        let pump = Task { @MainActor [weak self] in
            for await line in stream { self?.append(line) }
        }
        let sink: @Sendable (GitOutputLine) -> Void = { continuation.yield($0) }

        let operations = self.operations
        let kind = self.kind
        let fetchSettings = fetchOptions
        let pullSettings = kind == .sync ? syncPullOptions : pullOptions
        let pushSettings = kind == .sync ? syncPushOptions : pushOptions
        let started = Date()
        var failure: Error?
        do {
            // クライアント側フックは Push（Sync の Push 側を含む）の前後だけ。Fetch・Pull に当たる種類は無い。
            // Sync は Pull を済ませてから pre-push を実行する（送る内容が決まるのは Pull の後のため）。
            if kind == .push {
                try await runHooks(.prePush, sink: sink)
                try Task.checkCancellation()
            }
            // Push は取り消せない。「直前の操作」を正しく示すために控える（Undo Last Operation）。
            let recorder = OperationRecorder.forApp(root: root, runner: runner)
            try await queue.write(root: root) {
                switch kind {
                case .fetch:
                    try await operations.fetch(fetchSettings, onOutput: sink)
                case .pull, .sync:
                    try await operations.pull(pullSettings, onOutput: sink)
                case .push:
                    try await recorder.record(.push) { try await operations.push(pushSettings, onOutput: sink) }
                }
            }
            if kind == .sync {
                try await runHooks(.prePush, sink: sink)
                try Task.checkCancellation()
                try await queue.write(root: root) {
                    try await recorder.record(.push) { try await operations.push(pushSettings, onOutput: sink) }
                }
            }
            if kind == .push || kind == .sync {
                try await runHooks(.postPush, sink: sink)
            }
        } catch {
            failure = error
        }
        continuation.finish()
        await pump.value

        if let failure {
            if failure is CancellationError {
                phase = .cancelled
            } else {
                authenticationAdvice = AuthenticationAdvice.text(for: failure)
                phase = .failed(Self.describe(failure))
            }
        } else {
            phase = .succeeded
        }
        let outcome: CompletionNotice.Outcome
        switch phase {
        case .succeeded: outcome = .succeeded
        case .cancelled: outcome = .cancelled
        default: outcome = .failed
        }
        onFinished?(CompletionNotice.Completion(
            operation: kind.rawValue, repositoryPath: root, duration: Date().timeIntervalSince(started), outcome: outcome
        ))
    }

    /// フックを実行し、その出力を git の出力と同じ流れで出力欄に足す（届いた順を保つため）。
    /// 「止める」フックの失敗や登録ファイルを読めないときは、理由を出力欄にも書いてから投げ直す。
    @MainActor
    private func runHooks(_ hookKind: ClientHookKind, sink: @escaping @Sendable (GitOutputLine) -> Void) async throws {
        let root = self.root
        let hooks = self.hooks
        do {
            let report = try await hooks.run(hookKind, repositoryRoot: root)
            for text in report.outputLines { sink(GitOutputLine(source: .standardOutput, text: text)) }
        } catch let error as ClientHookGateError {
            if case .aborted(let report) = error {
                for text in report.outputLines { sink(GitOutputLine(source: .standardOutput, text: text)) }
            }
            for text in error.message.components(separatedBy: "\n") {
                sink(GitOutputLine(source: .standardError, text: text))
            }
            throw error
        }
    }

    @MainActor
    private func append(_ line: GitOutputLine) {
        // 進捗（\r での上書き）は、同じ出力元の直前の行を置き換える。
        if line.replacesPrevious, let index = lastLineIndex[line.source], index < lines.count {
            lines[index].text = line.text
            return
        }
        lines.append(Line(id: nextLineID, text: line.text))
        nextLineID += 1
        lastLineIndex[line.source] = lines.count - 1
    }
}

struct OperationWindowView: View {
    @Bindable var model: OperationWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.phase == .idle {
                OperationOptionsPane(model: model)
                Divider()
            }
            if model.phase == .idle && model.showsPlan {
                TransferPlanView(model: model)
            } else {
                OperationLogView(lines: model.lines)
            }
            if case .failed = model.phase, let advice = model.authenticationAdvice {
                Divider()
                Label(advice, systemImage: "key.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("operation-auth-advice")
            }
            Divider()
            footer
        }
        .task { await model.load() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(model.kind.rawValue) — \(model.repositoryName)")
                    .font(.system(size: 14, weight: .semibold))
                Text(model.explanation)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            OperationStatusLabel(phase: model.phase)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.phase == .idle, let problem = model.optionsProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
            Spacer()
            if model.isRunning {
                Button("中止") { model.cancel() }
                    .accessibilityIdentifier("operation-cancel-button")
            } else {
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button(model.phase == .idle ? tr("実行") : tr("もう一度実行")) { startConfirmingForce() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.optionsProblem != nil)
                    .accessibilityIdentifier("operation-run-button")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    /// lease なしの Force は、取り消せないので必ず確認してから実行する。
    private func startConfirmingForce() {
        if model.needsForceConfirmation {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = tr("Force で Push しますか？")
            alert.informativeText = tr("リモート側の履歴を無条件に置き換えます。ほかの人が送ったコミットが失われることがあり、取り消せません。")
            alert.addButton(withTitle: tr("Force で Push する"))
            alert.addButton(withTitle: tr("キャンセル"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        model.start()
    }
}

// MARK: - オプション欄

private struct OperationOptionsPane: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.hasMultipleRemotes {
                RemotePickerRow(model: model)
            }
            switch model.kind {
            case .fetch: FetchOptionsForm(model: model)
            case .pull: PullOptionsForm(model: model)
            case .push:
                if let tag = model.pushTag {
                    PushTagOptionsForm(model: model, tag: tag)
                } else {
                    PushOptionsForm(model: model)
                }
            case .sync: SyncOptionsForm(model: model)
            }
            if let loadError = model.loadError {
                Text(loadError)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// 見出しと入力欄を横に並べた 1 行。
private struct OptionRow<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .frame(width: 128, alignment: .leading)
            content
            Spacer(minLength: 0)
        }
    }
}

private struct RemotePickerRow: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        OptionRow("Remote") {
            Picker("Remote", selection: $model.remote) {
                ForEach(model.remotes, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(model.kind == .fetch && model.fetchAllRemotes)
        }
    }
}

private struct IntegrationPicker: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        OptionRow(tr("取り込み方")) {
            Picker("取り込み方", selection: $model.integration) {
                Text("Merge").tag(PullIntegration.merge)
                Text("Rebase").tag(PullIntegration.rebase)
                Text("Fast-forward only").tag(PullIntegration.fastForwardOnly)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("operation-integration")
        }
    }
}

private struct ForcePicker: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            OptionRow("Force") {
                Picker("Force", selection: $model.force) {
                    Text("しない").tag(PushForce.none)
                    Text("Force with lease").tag(PushForce.forceWithLease)
                    Text("Force").tag(PushForce.force)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            if model.force == .forceWithLease {
                Text("リモートの履歴を置き換えます。最後に取得したあとで他の人が送っていた場合だけは拒否されます。")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            } else if model.force == .force {
                Text("リモートの履歴を無条件に置き換えます。他の人のコミットが失われることがあります（実行時に確認します）。")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }
        }
    }
}

private struct TagFetchPicker: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        OptionRow(tr("タグの取得")) {
            Picker("タグの取得", selection: $model.fetchTags) {
                Text("既定（取得したコミットのタグ）").tag(TagFetchMode.automatic)
                Text("すべて（--tags）").tag(TagFetchMode.all)
                Text("取得しない（--no-tags）").tag(TagFetchMode.none)
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("operation-fetch-tags")
        }
    }
}

private struct PushTagPicker: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        OptionRow(tr("タグ")) {
            Picker("タグ", selection: $model.pushTags) {
                Text("送らない").tag(PushTagMode.none)
                Text("すべて（--tags）").tag(PushTagMode.all)
                Text("送るコミットの注釈つきタグ（--follow-tags）").tag(PushTagMode.follow)
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

private struct SubmodulePicker: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        OptionRow(tr("サブモジュール")) {
            Picker("サブモジュール", selection: $model.submodules) {
                ForEach(SubmoduleChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

private struct PruneToggle: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        Toggle("リモートで消されたブランチを手元からも消す（prune）", isOn: $model.prune)
            .accessibilityIdentifier("operation-prune")
    }
}

private struct FetchOptionsForm: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.hasMultipleRemotes {
                Toggle("すべてのリモートから取得する（--all）", isOn: $model.fetchAllRemotes)
            }
            PruneToggle(model: model)
            DisclosureGroup("詳細", isExpanded: $model.showsDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    TagFetchPicker(model: model)
                    OptionRow(tr("取得する深さ")) {
                        TextField("空欄なら全履歴", text: $model.depthText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 140)
                        Text("（--depth。浅い取得）")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 6)
            }
        }
    }
}

private struct PullOptionsForm: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            IntegrationPicker(model: model)
            DisclosureGroup("詳細", isExpanded: $model.showsDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    OptionRow(tr("リモート側のブランチ")) {
                        TextField("空欄なら上流", text: $model.pullRemoteBranch)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                            .onSubmit { Task { await model.loadPlan() } }
                    }
                    Toggle("Squash（変更を 1 つにまとめて索引に載せるだけで、コミットはしない）", isOn: $model.squash)
                        .disabled(model.integration != .merge)
                    Toggle("コミットしない（No commit: マージ中のまま止める）", isOn: $model.noCommit)
                        .disabled(model.integration != .merge)
                    TagFetchPicker(model: model)
                    PruneToggle(model: model)
                }
                .padding(.top, 6)
            }
        }
    }
}

private struct PushOptionsForm: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("上流ブランチとして設定する（初めて送るブランチ）", isOn: $model.setUpstream)
                .accessibilityIdentifier("push-set-upstream")
            ForcePicker(model: model)
            DisclosureGroup("詳細", isExpanded: $model.showsDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    PushBranchRows(model: model)
                    Toggle("すべてのブランチを送る（--all）", isOn: $model.pushAllBranches)
                    PushTagPicker(model: model)
                    SubmodulePicker(model: model)
                }
                .padding(.top, 6)
            }
        }
    }
}

/// タグを 1 つ送るときのオプション。ブランチの指定は使わない。
private struct PushTagOptionsForm: View {
    @Bindable var model: OperationWindowModel
    let tag: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            OptionRow(tr("送るタグ")) {
                Text(tag)
                    .font(Theme.monospaced)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("push-tag-name")
            }
            if !model.hasMultipleRemotes {
                OptionRow(tr("送り先")) {
                    Text(model.remote.isEmpty ? tr("リモートが登録されていません") : model.remote)
                        .font(Theme.monospaced)
                        .foregroundStyle(model.remote.isEmpty ? Color.red : Color.primary)
                }
            }
            ForcePicker(model: model)
        }
    }
}

private struct PushBranchRows: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            OptionRow(tr("送るブランチ")) {
                Picker("送るブランチ", selection: $model.localBranch) {
                    ForEach(model.localBranches, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(model.pushAllBranches || model.localBranches.isEmpty)
                .onChange(of: model.localBranch) {
                    Task { await model.loadPlan() }
                }
            }
            OptionRow(tr("リモート側のブランチ")) {
                TextField("空欄なら同じ名前", text: $model.remoteBranch)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .disabled(model.pushAllBranches)
                    .onSubmit { Task { await model.loadPlan() } }
            }
        }
    }
}

private struct SyncOptionsForm: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            IntegrationPicker(model: model)
            Toggle("上流ブランチとして設定する（初めて送るブランチ）", isOn: $model.setUpstream)
            ForcePicker(model: model)
            DisclosureGroup("詳細", isExpanded: $model.showsDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    TagFetchPicker(model: model)
                    PruneToggle(model: model)
                    PushTagPicker(model: model)
                    SubmodulePicker(model: model)
                }
                .padding(.top, 6)
            }
        }
    }
}

// MARK: - 送受信の予定

private struct TransferPlanView: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        VStack(spacing: 0) {
            TransferPlanSummary(model: model)
            Divider()
            if let plan = model.plan {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        PlanSection(
                            title: tr("出ていくコミット"), symbol: "arrow.up", commits: plan.outgoing, total: plan.outgoingCount,
                            identifier: "operation-plan-outgoing"
                        )
                        PlanSection(
                            title: tr("入ってくるコミット"), symbol: "arrow.down", commits: plan.incoming, total: plan.incomingCount,
                            identifier: "operation-plan-incoming"
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
            } else {
                Text(model.planLoaded ? tr("比べる相手がありません（上流が未設定か、リモートにまだ同じブランチがありません）。") : "")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct TransferPlanSummary: View {
    @Bindable var model: OperationWindowModel

    var body: some View {
        HStack(spacing: 12) {
            if let plan = model.plan {
                Label(tr("出ていく \(plan.outgoingCount) 件"), systemImage: "arrow.up")
                    .accessibilityIdentifier("operation-plan-outgoing")
                Label(tr("入ってくる \(plan.incomingCount) 件"), systemImage: "arrow.down")
                    .accessibilityIdentifier("operation-plan-incoming")
                Text(tr("相手: \(plan.upstream)"))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("送受信の予定")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if model.isLoadingPlan {
                ProgressView().controlSize(.small)
            }
            Button("予定を更新") { Task { await model.loadPlan() } }
                .controlSize(.small)
                .accessibilityIdentifier("operation-plan-reload")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Theme.panel)
        .help("入ってくるコミットは最後に Fetch した時点のリモートの内容から数えます。")
    }
}

private struct PlanSection: View {
    let title: String
    let symbol: String
    let commits: [Commit]
    let total: Int
    /// 画面テストが行を探すための識別子の頭（`<identifier>-subject` を件名に付ける）。
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(tr("\(title)（\(total) 件）"), systemImage: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            if commits.isEmpty {
                Text("ありません")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
            ForEach(commits, id: \.hash) { commit in
                PlanCommitRow(commit: commit, identifier: identifier + "-subject")
            }
            if total > commits.count {
                Text(tr("ほか \(total - commits.count) 件"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PlanCommitRow: View {
    let commit: Commit
    let identifier: String

    var body: some View {
        HStack(spacing: 8) {
            Text(commit.shortHash)
                .font(Theme.monospaced)
                .foregroundStyle(.secondary)
            Text(commit.subject)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier(identifier)
            Spacer(minLength: 0)
        }
        .frame(height: 18)
        .help(commit.subject)
    }
}

// MARK: - 状態と出力

private struct OperationStatusLabel: View {
    let phase: OperationWindowModel.Phase

    var body: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("実行中")
            }
        case .succeeded:
            Label("完了", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                .accessibilityIdentifier("operation-succeeded")
        case .failed:
            Label("失敗", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                .accessibilityIdentifier("operation-failed")
        case .cancelled:
            Label("中止しました", systemImage: "stop.circle.fill").foregroundStyle(.orange)
                .accessibilityIdentifier("operation-cancelled")
        }
    }
}

/// git の出力を届いた順に見せる。新しい行が届くと一番下まで送る。
private struct OperationLogView: View {
    let lines: [OperationWindowModel.Line]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if lines.isEmpty {
                        Text("ここに git の出力が表示されます。")
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(lines) { line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .textSelection(.enabled)
                            .id(line.id)
                            .accessibilityIdentifier("operation-log-line")
                    }
                }
                .font(Theme.monospaced)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .onChange(of: lines.count) {
                if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}
