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
        case .fetch: return "リモートの最新の状態を取得します。手元のファイルは変わりません。"
        case .pull: return "リモートの変更を取得して、現在のブランチに取り込みます。"
        case .push: return "現在のブランチのコミットをリモートへ送ります。"
        case .sync: return "Pull で取り込んだあと、Push で送ります。"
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
    var rebase = false
    var prune = false
    var forceWithLease = false
    var setUpstream = false

    private(set) var lines: [Line] = []
    private(set) var phase: Phase = .idle

    private let operations: RepositoryOperations
    private let queue: RepositoryQueue
    private var task: Task<Void, Never>?
    private var nextLineID = 0
    private var lastLineIndex: [GitOutputSource: Int] = [:]

    init(kind: OperationKind, root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.kind = kind
        self.root = root
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var isRunning: Bool { phase == .running }

    @MainActor
    func start() {
        guard !isRunning else { return }
        lines = []
        lastLineIndex = [:]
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
        let rebase = self.rebase
        let prune = self.prune
        let forceWithLease = self.forceWithLease
        let setUpstream = self.setUpstream
        var failure: Error?
        do {
            try await queue.write(root: root) {
                switch kind {
                case .fetch:
                    try await operations.fetch(remote: nil, prune: prune, onOutput: sink)
                case .pull:
                    try await operations.pull(rebase: rebase, onOutput: sink)
                case .push:
                    try await operations.push(setUpstream: setUpstream, forceWithLease: forceWithLease, remote: nil, onOutput: sink)
                case .sync:
                    try await operations.pull(rebase: rebase, onOutput: sink)
                    try await operations.push(setUpstream: setUpstream, forceWithLease: forceWithLease, remote: nil, onOutput: sink)
                }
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
                phase = .failed(CommitWindowModel.describe(failure))
            }
        } else {
            phase = .succeeded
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
                options
                Divider()
            }
            OperationLogView(lines: model.lines)
            Divider()
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(model.kind.rawValue) — \(model.repositoryName)")
                    .font(.system(size: 14, weight: .semibold))
                Text(model.kind.explanation)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            OperationStatusLabel(phase: model.phase)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.kind == .fetch {
                Toggle("リモートで消されたブランチを手元からも消す（prune）", isOn: $model.prune)
            }
            if model.kind == .pull || model.kind == .sync {
                Toggle("Rebase で取り込む（マージコミットを作らない）", isOn: $model.rebase)
            }
            if model.kind == .push || model.kind == .sync {
                Toggle("上流ブランチとして設定する（初めて送るブランチ）", isOn: $model.setUpstream)
                Toggle("Force with lease（リモートの履歴を置き換える）", isOn: $model.forceWithLease)
                if model.forceWithLease {
                    Text("リモート側のコミットが失われることがあります。他の人と共有しているブランチでは使わないでください。")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Spacer()
            if model.isRunning {
                Button("中止") { model.cancel() }
            } else {
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button(model.phase == .idle ? "実行" : "もう一度実行") { model.start() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}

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
        case .failed:
            Label("失敗", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        case .cancelled:
            Label("中止しました", systemImage: "stop.circle.fill").foregroundStyle(.orange)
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
