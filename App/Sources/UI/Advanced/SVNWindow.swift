import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// SVN からの Clone で選べる配置。
enum SVNLayoutChoice: String, CaseIterable, Identifiable {
    case standard = "標準（trunk・branches・tags）"
    case custom = "場所を指定"
    case none = "そのまま 1 本"

    var id: String { rawValue }
}

/// git svn の画面の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class SVNWindowModel {
    enum Status: Equatable {
        case checking
        /// git svn が使えない。
        case unavailable(SVNAvailability)
        /// git svn は使えるが、このフォルダは git-svn のリポジトリではない（またはリポジトリの外から開いた）。
        case notRepository
        case ready(SVNRepositoryState)
        case failed(String)
    }

    enum Phase: Equatable {
        case idle
        case running(String)
        case succeeded(String)
        case failed(title: String, message: String)
        case cancelled
    }

    /// 開いたリポジトリの最上位。リポジトリの外から開いたとき（Clone だけ使う）は nil。
    let root: String?
    private(set) var status: Status = .checking
    private(set) var version = ""
    private(set) var phase: Phase = .idle
    private(set) var output = AdvancedOutputBuffer()
    private(set) var noticeText: String?

    // MARK: Clone の入力

    var cloneURL = ""
    var cloneParent: String
    var cloneFolderName = ""
    var cloneLayout: SVNLayoutChoice = .standard
    var trunkPath = "trunk"
    var branchesPath = "branches"
    var tagsPath = "tags"
    private(set) var clonedPath: String?

    private let runner: GitRunner
    private let service: SVNService
    private let queue: RepositoryQueue
    @ObservationIgnored private var task: Task<Void, Never>?

    /// - Parameter cloneParent: Clone の置き場所の初期値。
    init(root: String?, cloneParent: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.cloneParent = cloneParent
        self.runner = runner
        self.service = SVNService(runner: runner)
        self.queue = queue
    }

    var gitPath: String { runner.gitPath }
    var displayName: String {
        root.map { ($0 as NSString).lastPathComponent } ?? (cloneParent as NSString).lastPathComponent
    }

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    var isAvailable: Bool {
        switch status {
        case .notRepository, .ready: return true
        default: return false
        }
    }

    var canRunRepositoryCommands: Bool {
        if case .ready = status { return !isRunning }
        return false
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        status = .checking
        do {
            let availability = try await service.availability(in: root ?? cloneParent)
            guard case .available(let text) = availability else {
                status = .unavailable(availability)
                return
            }
            version = text
            guard let root else {
                status = .notRepository
                return
            }
            let state = try await service.repositoryState(root: root)
            status = state.isSVNRepository ? .ready(state) : .notRepository
        } catch {
            status = .failed(AdvancedText.describe(error))
        }
    }

    // MARK: - 実行

    /// 操作を実行する。DCommit は先に `loadDCommitPlan` で確かめてから呼ぶこと。
    @MainActor
    func run(_ command: SVNCommand) {
        guard canRunRepositoryCommands, let root else { return }
        let service = self.service
        let queue = self.queue
        execute(title: command.title, commandLine: "git " + command.arguments.joined(separator: " ")) { sink in
            if command.writesRepository {
                _ = try await queue.write(root: root) {
                    try await service.run(command, root: root, onOutput: sink)
                }
            } else {
                _ = try await queue.read(root: root) {
                    try await service.run(command, root: root, onOutput: sink)
                }
            }
        }
    }

    /// DCommit で送るコミットを調べる。失敗したら画面に出して nil。
    @MainActor
    func loadDCommitPlan() async -> (plan: SVNDryRunPlan, commits: [SVNPendingCommit])? {
        guard canRunRepositoryCommands, let root else { return nil }
        phase = .running("送るコミットの確認")
        noticeText = nil
        let service = self.service
        do {
            let result = try await queue.read(root: root) {
                try await service.dcommitPlan(root: root)
            }
            phase = .idle
            return (result.plan, result.commits)
        } catch {
            phase = .failed(title: "送るコミットの確認", message: AdvancedText.describe(error))
            return nil
        }
    }

    func report(_ text: String) {
        noticeText = text
    }

    // MARK: - Clone

    /// URL から思いつくフォルダ名（最後の部分。標準の配置で `trunk` を指していればその 1 つ上）。
    var suggestedFolderName: String {
        var parts = cloneURL.trimmingCharacters(in: .whitespaces).split(separator: "/").map(String.init)
        if parts.last == "trunk" && parts.count > 1 { parts.removeLast() }
        guard let last = parts.last, !last.contains(":") else { return "svn-clone" }
        return last
    }

    var effectiveFolderName: String {
        let typed = cloneFolderName.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? suggestedFolderName : typed
    }

    var cloneDestination: String {
        URL(fileURLWithPath: cloneParent, isDirectory: true).appendingPathComponent(effectiveFolderName).path
    }

    var cloneOptions: SVNCloneOptions {
        let layout: SVNLayout
        switch cloneLayout {
        case .standard: layout = .standard
        case .none: layout = .none
        case .custom: layout = .custom(trunk: trunkPath, branches: branchesPath, tags: tagsPath)
        }
        return SVNCloneOptions(url: cloneURL, destination: cloneDestination, layout: layout)
    }

    var cloneProblem: String? {
        if cloneParent.isEmpty { return "置き場所の親フォルダを選んでください。" }
        let name = effectiveFolderName
        if name.contains("/") || name == "." || name == ".." { return "フォルダ名に「/」は使えません。" }
        if FileManager.default.fileExists(atPath: cloneDestination) { return "「\(name)」は既にあります。別の名前にしてください。" }
        return cloneOptions.problem
    }

    var canClone: Bool { isAvailable && !isRunning && cloneProblem == nil }

    @MainActor
    func clone() {
        guard canClone else { return }
        let options = cloneOptions
        let service = self.service
        let queue = self.queue
        clonedPath = nil
        let commandLine = (try? SVNCloneOptions.arguments(options)).map { "git " + $0.joined(separator: " ") }
        execute(title: "SVN Clone", commandLine: commandLine) { sink in
            _ = try await queue.write(root: options.destination) {
                try await service.clone(options, onOutput: sink)
            }
        } onSuccess: { [weak self] in
            self?.clonedPath = options.destination
        }
    }

    func cancel() {
        task?.cancel()
    }

    /// 出力を逐次表示しながら実行する。
    @MainActor
    private func execute(
        title: String, commandLine: String?,
        _ body: @escaping @Sendable (_ sink: @escaping @Sendable (GitOutputLine) -> Void) async throws -> Void,
        onSuccess: (@MainActor () -> Void)? = nil
    ) {
        guard !isRunning else { return }
        output.clear()
        noticeText = nil
        if let commandLine { output.note("$ " + commandLine) }
        phase = .running(title)
        task = Task { @MainActor [weak self] in
            // git の出力は別のスレッドから届く。届いた順を保ったまま、メインスレッドで画面に足す。
            let (stream, continuation) = AsyncStream<GitOutputLine>.makeStream()
            let pump = Task { @MainActor [weak self] in
                for await line in stream { self?.output.append(line) }
            }
            let sink: @Sendable (GitOutputLine) -> Void = { continuation.yield($0) }
            var failure: Error?
            do {
                try await body(sink)
            } catch {
                failure = error
            }
            continuation.finish()
            await pump.value
            guard let self else { return }
            if let failure {
                if failure is CancellationError {
                    self.phase = .cancelled
                } else {
                    self.phase = .failed(title: title, message: AdvancedText.describe(failure))
                }
            } else {
                self.phase = .succeeded(title)
                onSuccess?()
            }
            // Fetch などで状態が変わることがあるので、git-svn のリポジトリかどうかを読み直す。
            if self.root != nil, case .ready = self.status { await self.reloadState() }
        }
    }

    @MainActor
    private func reloadState() async {
        guard let root else { return }
        do {
            let state = try await service.repositoryState(root: root)
            status = state.isSVNRepository ? .ready(state) : .notRepository
        } catch {
            status = .failed(AdvancedText.describe(error))
        }
    }
}

struct SVNWindowView: View {
    @Bindable var model: SVNWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            SVNStatusPane(model: model)
            if model.isAvailable {
                Divider()
                SVNCloneForm(model: model)
            }
            Divider()
            AdvancedOutputView(lines: model.output.lines, placeholder: "実行すると、ここに git svn の出力が表示されます。")
                .accessibilityIdentifier("svn-output")
            Divider()
            footer
        }
        .task { await model.load() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("git svn — \(model.displayName)")
                    .font(.system(size: 14, weight: .semibold))
                Text("Subversion のリポジトリと、取得・付け直し・送信をします。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            SVNPhaseLabel(phase: model.phase)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let notice = model.noticeText {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let cloned = model.clonedPath {
                Button("Finder で表示") { ToolsActions.reveal([cloned]) }
                    .accessibilityIdentifier("svn-clone-reveal")
            }
            Spacer()
            if model.isRunning {
                Button("中止") { model.cancel() }
                    .accessibilityIdentifier("svn-cancel")
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}

private struct SVNPhaseLabel: View {
    let phase: SVNWindowModel.Phase

    var body: some View {
        Group {
            switch phase {
            case .idle:
                EmptyView()
            case .running(let title):
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("\(title) を実行中")
                }
            case .succeeded(let title):
                Label("\(title) が終わりました", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed(let title, _):
                Label("\(title) が失敗しました", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            case .cancelled:
                Label("中止しました", systemImage: "stop.circle.fill").foregroundStyle(.orange)
            }
        }
        .font(.system(size: 12))
        .accessibilityIdentifier("svn-phase")
    }
}

private struct SVNStatusPane: View {
    @Bindable var model: SVNWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.status {
            case .checking:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("git svn が使えるか確かめています").font(.system(size: 12))
                }
            case .unavailable(let availability):
                SVNUnavailableView(availability: availability, gitPath: model.gitPath)
            case .notRepository:
                AdvancedHint(text: model.version)
                Text(model.root == nil
                    ? "リポジトリの外から開いたため、SVN からの Clone だけが使えます。"
                    : "このリポジトリは git-svn のリポジトリではありません（.git/svn も svn-remote の設定もありません）。SVN から Clone すると使えるようになります。")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("svn-not-repository")
            case .ready(let state):
                AdvancedHint(text: model.version)
                ForEach(state.remotes, id: \.name) { remote in
                    HStack(spacing: 6) {
                        Text(remote.name).font(.system(size: 12, weight: .semibold))
                        Text(remote.url).font(Theme.monospaced).textSelection(.enabled)
                    }
                }
                SVNCommandBar(model: model)
            case .failed(let text):
                ToolsErrorBox(text: text)
            }
            if case .failed(_, let message) = model.phase {
                ToolsErrorBox(text: message)
                    .accessibilityIdentifier("svn-error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct SVNUnavailableView: View {
    let availability: SVNAvailability
    let gitPath: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("この git では git svn を使えません", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
            if let guidance = availability.guidance(gitPath: gitPath) {
                Text(guidance)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("svn-guidance")
            }
            HStack(spacing: 8) {
                Button("コマンドをコピー") { ToolsActions.copy("brew install git-svn") }
                    .accessibilityIdentifier("svn-copy-install")
            }
            if !availability.detail.isEmpty {
                ToolsErrorBox(text: availability.detail)
            }
        }
    }
}

private struct SVNCommandBar: View {
    @Bindable var model: SVNWindowModel

    var body: some View {
        HStack(spacing: 8) {
            ForEach(SVNCommand.allCases) { command in
                Button(command.title) { perform(command) }
                    .help(command.explanation)
                    .disabled(!model.canRunRepositoryCommands)
                    .accessibilityIdentifier("svn-\(command.rawValue)")
            }
        }
    }

    private func perform(_ command: SVNCommand) {
        guard command == .dcommit else {
            model.run(command)
            return
        }
        Task { @MainActor in
            guard let result = await model.loadDCommitPlan() else { return }
            guard !result.commits.isEmpty else {
                model.report("SVN へ送るコミットはありません。")
                return
            }
            guard ToolsActions.confirm(
                title: "\(result.commits.count) 件のコミットを SVN へ送りますか？",
                message: Self.summary(result.plan, commits: result.commits),
                button: "DCommit"
            ) else { return }
            model.run(.dcommit)
        }
    }

    /// 確認に出す一覧（多いときは先頭だけ）。
    private static func summary(_ plan: SVNDryRunPlan, commits: [SVNPendingCommit]) -> String {
        let limit = 15
        var lines = plan.targets.map { "送り先: \($0)" }
        lines += commits.prefix(limit).map { "\(RefNames.shortHash($0.hash))  \($0.subject)" }
        if commits.count > limit { lines.append("ほか \(commits.count - limit) 件") }
        lines.append("")
        lines.append("送ったコミットは SVN のリビジョンに置き換わり、ハッシュが変わります。取り消せません。")
        return lines.joined(separator: "\n")
    }
}

private struct SVNCloneForm: View {
    @Bindable var model: SVNWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SVN から Clone").font(.system(size: 12, weight: .semibold))
            AdvancedFieldRow("URL") {
                TextField("例: https://svn.example.com/sample-shop", text: $model.cloneURL)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .accessibilityIdentifier("svn-clone-url")
            }
            AdvancedFieldRow("配置") {
                Picker("配置", selection: $model.cloneLayout) {
                    ForEach(SVNLayoutChoice.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("svn-clone-layout")
                Spacer(minLength: 0)
            }
            if model.cloneLayout == .custom {
                AdvancedFieldRow("") {
                    HStack(spacing: 6) {
                        TextField("trunk", text: $model.trunkPath).textFieldStyle(.roundedBorder)
                        TextField("branches", text: $model.branchesPath).textFieldStyle(.roundedBorder)
                        TextField("tags", text: $model.tagsPath).textFieldStyle(.roundedBorder)
                    }
                    .font(Theme.monospaced)
                }
            }
            AdvancedFieldRow("置き場所") {
                HStack(spacing: 6) {
                    TextField("親フォルダ", text: $model.cloneParent)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                    Button("選択...") { chooseParent() }
                    TextField(model.suggestedFolderName, text: $model.cloneFolderName)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                        .frame(width: 180)
                        .accessibilityIdentifier("svn-clone-folder")
                }
            }
            HStack(spacing: 10) {
                if !model.cloneURL.isEmpty, let problem = model.cloneProblem {
                    AdvancedWarning(text: problem)
                } else {
                    Text(model.cloneDestination)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button("Clone") { model.clone() }
                    .disabled(!model.canClone)
                    .accessibilityIdentifier("svn-clone-button")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func chooseParent() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "選択"
        panel.directoryURL = URL(fileURLWithPath: model.cloneParent, isDirectory: true)
        if panel.runModal() == .OK, let chosen = panel.url {
            model.cloneParent = chosen.path
        }
    }
}
