import AppKit
import Observation
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 進行中の操作（マージ中・リベース中など）と競合の解決の画面の状態。
@Observable
final class ConflictsWindowModel {
    let root: String
    private(set) var state: RepositoryState = .normal
    private(set) var paths: [String] = []
    private(set) var isLoading = true
    /// 状態を一度でも読めた。読む前の `.normal` を「途中の操作なし」と取り違えないための印。
    private(set) var hasLoadedState = false
    private(set) var isWorking = false
    private(set) var completedText: String?
    private(set) var errorText: String?

    private let operations: HistoryOperations
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.operations = HistoryOperations(root: root, runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var operation: OngoingOperation? { HistoryDisplay.ongoingOperation(state) }
    var stateTitle: String { HistoryDisplay.stateTitle(state) }
    /// ウィンドウのタイトル。進行中のあいだは開いたときのまま、終わったら画面内の見出しに合わせる。
    var windowTitle: String {
        let heading = hasLoadedState && operation == nil ? stateTitle : tr("進行中の操作")
        return "\(heading) — \(repositoryName)"
    }
    var oursTheirsNote: String? { HistoryDisplay.oursTheirsNote(state) }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        isLoading = true
        do {
            state = try await operations.state()
            hasLoadedState = true
            paths = try await operations.conflictedPaths()
        } catch {
            errorText = HistoryText.describe(error)
        }
        isLoading = false
    }

    // MARK: - ファイルごとの解決

    @MainActor
    func takeSide(_ side: HistoryOperations.ConflictSide, path: String) async {
        let operations = self.operations
        await perform { try await operations.takeSide(side, path: path) }
    }

    /// 手で直したファイルを解決済みにする。
    /// - Parameter allowConflictMarkers: 競合の印が残っていても解決済みにする（利用者が確認したとき）。
    /// - Returns: 印が残っていて解決済みにしなかったときは、その場所（確認を出すために使う）。それ以外は nil。
    @MainActor
    func markResolved(_ path: String, allowConflictMarkers: Bool = false) async -> ConflictMarkersRemainError? {
        let operations = self.operations
        var remaining: ConflictMarkersRemainError?
        await perform({
            try await operations.markResolved(path: path, allowConflictMarkers: allowConflictMarkers)
        }, handling: { error in
            guard let markers = error as? ConflictMarkersRemainError else { return false }
            remaining = markers
            return true
        })
        return remaining
    }

    func fileURL(_ path: String) -> URL {
        URL(fileURLWithPath: root).appendingPathComponent(path)
    }

    // MARK: - 続行・スキップ・中止

    @MainActor
    func continueOperation() async {
        guard let operation else { return }
        let operations = self.operations
        await performSequenced(operation) {
            switch operation {
            case .merge: return try await operations.mergeContinue()
            case .rebase: return try await operations.rebaseContinue()
            case .cherryPick: return try await operations.cherryPickContinue()
            case .revert: return try await operations.revertContinue()
            }
        }
    }

    @MainActor
    func skip() async {
        guard let operation, operation.canSkip else { return }
        let operations = self.operations
        await performSequenced(operation) {
            switch operation {
            case .rebase: return try await operations.rebaseSkip()
            case .cherryPick: return try await operations.cherryPickSkip()
            case .merge, .revert: return .completed
            }
        }
    }

    /// 操作を取りやめる。呼ぶ前に確認を出すこと。
    @MainActor
    func abort() async {
        guard let operation else { return }
        let operations = self.operations
        let ok = await perform {
            switch operation {
            case .merge: try await operations.mergeAbort()
            case .rebase: try await operations.rebaseAbort()
            case .cherryPick: try await operations.cherryPickAbort()
            case .revert: try await operations.revertAbort()
            }
        }
        if ok { completedText = tr("\(operation.title) を中止して、始める前の状態に戻しました。") }
    }

    // MARK: - 内部

    /// 書き込みを 1 つ実行して、状態を読み直す。
    /// - Parameter handling: 失敗を呼び出し側で扱うか。true を返した失敗は、画面の失敗の表示に出さない。
    @MainActor
    @discardableResult
    private func perform(
        _ work: @escaping @Sendable () async throws -> Void, handling: (Error) -> Bool = { _ in false }
    ) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        errorText = nil
        completedText = nil
        var succeeded = true
        do {
            try await queue.write(root: root) { try await work() }
        } catch {
            if !handling(error) { errorText = HistoryText.describe(error) }
            succeeded = false
        }
        isWorking = false
        await load()
        return succeeded
    }

    /// 続行・スキップを実行して、結果に合わせて表示を変える。
    @MainActor
    private func performSequenced(
        _ operation: OngoingOperation, _ work: @escaping @Sendable () async throws -> HistoryResult
    ) async {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        completedText = nil
        var finished = false
        do {
            let result = try await queue.write(root: root) { try await work() }
            if result == .completed { finished = true }
        } catch {
            errorText = HistoryText.describe(error)
        }
        isWorking = false
        // 競合した・途中で止まった場合も、一覧と状態を読み直せば画面に出る。
        await load()
        if finished && self.operation == nil {
            completedText = tr("\(operation.title) が完了しました。")
        }
    }
}

struct ConflictsWindowView: View {
    @Bindable var model: ConflictsWindowModel
    let onClose: () -> Void
    /// ウィンドウのタイトルを変える。
    var onTitleChange: (String) -> Void = { _ in }
    /// 競合したファイル（相対パス）を 3 者比較のマージエディタで開く。nil なら「エディタで解決…」を出さない。
    var onOpenMergeEditor: ((String) -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            HistoryHeader(
                title: "\(model.stateTitle) — \(model.repositoryName)",
                subtitle: tr("競合したファイルを 1 つずつ解決してから「続行」を押してください。")
            )
            Divider()
            ConflictFileList(model: model, onOpenMergeEditor: onOpenMergeEditor)
            Divider()
            ConflictMessages(model: model)
            footer
        }
        .task { await model.load() }
        .onChange(of: model.windowTitle) { onTitleChange(model.windowTitle) }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                Task { await model.load() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("読み直す（⌘R）")
            .keyboardShortcut("r", modifiers: .command)
            .accessibilityIdentifier("conflicts-reload")
            if let operation = model.operation {
                Button(tr("中止", context: "進行中の操作")) { confirmAbort(operation) }
                    .disabled(model.isWorking)
                    .accessibilityIdentifier("conflicts-abort")
            }
            Spacer()
            if model.isWorking {
                ProgressView().controlSize(.small)
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("conflicts-close")
            if let operation = model.operation {
                if operation.canSkip {
                    Button("スキップ") { Task { await model.skip() } }
                        .disabled(model.isWorking)
                        .help("いま止まっているコミットを取り込まずに先へ進めます。")
                        .accessibilityIdentifier("conflicts-skip")
                }
                Button("続行") { Task { await model.continueOperation() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.isWorking)
                    .accessibilityIdentifier("conflicts-continue")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func confirmAbort(_ operation: OngoingOperation) {
        let confirmed = HistoryAlerts.confirm(
            message: tr("\(operation.title) を中止しますか？"),
            informative: tr("始める前の状態に戻します。競合の解決など、ここまでの作業は失われます。"),
            confirmTitle: tr("中止する")
        )
        guard confirmed else { return }
        Task { await model.abort() }
    }
}

private struct ConflictFileList: View {
    @Bindable var model: ConflictsWindowModel
    let onOpenMergeEditor: ((String) -> Void)?

    var body: some View {
        Group {
            if model.isLoading && model.paths.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.paths.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.paths, id: \.self) { path in
                    ConflictFileRow(
                        path: path,
                        isDisabled: model.isWorking,
                        onOurs: { Task { await model.takeSide(.ours, path: path) } },
                        onTheirs: { Task { await model.takeSide(.theirs, path: path) } },
                        onResolved: { Task { await markResolved(path) } },
                        onMergeEditor: onOpenMergeEditor.map { open -> () -> Void in { open(path) } },
                        onOpen: { _ = NSWorkspace.shared.open(model.fileURL(path)) }
                    )
                }
                .listStyle(.plain)
                .accessibilityIdentifier("conflicts-list")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 解決済みにする。競合の印が残っていたら、どこに残っているかを出して確かめる。
    @MainActor
    private func markResolved(_ path: String) async {
        guard let remaining = await model.markResolved(path) else { return }
        let confirmed = HistoryAlerts.confirm(
            message: tr("競合の印が残っています。それでも解決済みにしますか？"),
            informative: remaining.message
                + tr("\n解決済みにすると、印の行もファイルの中身として残り、そのままコミットされます。説明の文書など、印と同じ形の行を本当に書いているときだけ選んでください。"),
            confirmTitle: tr("それでも解決済みにする")
        )
        if confirmed { _ = await model.markResolved(path, allowConflictMarkers: true) }
    }

    private var emptyText: String {
        if model.operation == nil {
            return tr("途中の操作も、競合しているファイルもありません。")
        }
        return tr("競合しているファイルはありません。「続行」で先へ進めます。")
    }
}

private struct ConflictFileRow: View {
    let path: String
    let isDisabled: Bool
    let onOurs: () -> Void
    let onTheirs: () -> Void
    let onResolved: () -> Void
    /// nil なら「エディタで解決…」を出さない。
    let onMergeEditor: (() -> Void)?
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            BadgeIcon(state: .conflict)
            Text(path)
                .font(Theme.monospaced)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(path)
            Spacer(minLength: 8)
            Group {
                Button("自分側を採用", action: onOurs)
                    .accessibilityIdentifier("conflicts-ours")
                Button("相手側を採用", action: onTheirs)
                    .accessibilityIdentifier("conflicts-theirs")
                Button("解決済みにする", action: onResolved)
                    .help("手で直した内容のまま、解決済みにします（git add）。競合の印が残っていれば、先に知らせます。")
                    .accessibilityIdentifier("conflicts-resolved")
            }
            .disabled(isDisabled)
            if let onMergeEditor {
                Button("エディタで解決…", action: onMergeEditor)
                    .disabled(isDisabled)
                    .help("自分側・相手側・結果を並べて、競合ごとに選んで解決します。")
                    .accessibilityIdentifier("conflicts-merge-editor")
            }
            Button("外部エディタで開く", action: onOpen)
                .accessibilityIdentifier("conflicts-open")
        }
        .controlSize(.small)
        .frame(minHeight: 26)
    }
}

private struct ConflictMessages: View {
    @Bindable var model: ConflictsWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let note = model.oursTheirsNote {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
        .padding(.vertical, 8)
    }
}
