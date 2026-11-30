import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// パッチの適用画面の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class ApplyPatchWindowModel {
    enum Phase: Equatable {
        case idle
        case checking
        case working
        case applied(String)
        case stopped(MailboxStop)
        case aborted
        case failed(String)
    }

    private(set) var files: [String] = []
    private(set) var threeWay = false
    private(set) var checkResult: PatchCheckResult?
    private(set) var phase: Phase = .idle
    /// クリップボードの中身を書き出した一時ファイル（`files` に入っている）。ファイルを選んだときは nil。
    private(set) var clipboardFile: String?

    let root: String
    private let service: PatchService
    private let history: HistoryOperations
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.service = PatchService(runner: runner)
        self.history = HistoryOperations(root: root, runner: runner)
        self.queue = queue
    }

    deinit {
        // 画面を閉じたら、クリップボードから書き出した一時ファイルを残さない。
        Self.removeClipboardFile(clipboardFile)
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    /// 一覧に出す名前。クリップボードから受け取ったものは、一時ファイルの名前ではなくその旨を出す。
    func displayName(_ path: String) -> String {
        path == clipboardFile ? tr("クリップボードのパッチ") : PatchDisplay.fileName(path)
    }

    private static func removeClipboardFile(_ file: String?) {
        guard let file else { return }
        do {
            try ClipboardPatch.remove(file: file)
        } catch {
            Log.host.error("clipboard patch file not removed: \(String(describing: error), privacy: .public)")
        }
    }

    var isBusy: Bool { phase == .checking || phase == .working }

    var isStopped: Bool {
        if case .stopped = phase { return true }
        return false
    }

    /// 1 つのパッチを作業ツリーにだけ当てられるか。
    var canApplyToWorkingTree: Bool {
        files.count == 1 && !isBusy && !isStopped && checkResult?.canApply == true
    }

    var canImportAsCommits: Bool {
        !files.isEmpty && !isBusy && !isStopped
    }

    // MARK: - 読み込み

    /// 前の取り込みが途中で止まったままなら、その状態から始める。
    @MainActor
    func load() async {
        do {
            if try await history.state() == .applyingPatches {
                phase = .stopped(MailboxStop(message: "", patchNumber: nil, patchCount: nil))
            }
        } catch {
            phase = .failed(ToolsText.describe(error))
        }
    }

    // MARK: - 選ぶ・確かめる

    @MainActor
    func setFiles(_ paths: [String]) async {
        Self.removeClipboardFile(clipboardFile)
        clipboardFile = nil
        files = paths
        checkResult = nil
        phase = .idle
        await runCheck()
    }

    /// クリップボードの文字をパッチとして受け取る（チャットなどからコピーした差分）。
    /// 一時ファイルに書き出し、あとはファイルを選んだときと同じ道（事前確認 → 適用）を通す。
    /// パッチとして読めない中身のときは、何も変えずに理由を出す。
    /// - Parameter text: クリップボードの文字。文字が無ければ nil。
    @MainActor
    func setClipboardText(_ text: String?) async {
        guard !isBusy, !isStopped else { return }
        guard let text, !text.isEmpty else {
            phase = .failed(tr("クリップボードに文字がありません。差分の文字をコピーしてから、もう一度押してください。"))
            return
        }
        do {
            let file = try ClipboardPatch.write(text)
            Self.removeClipboardFile(clipboardFile)
            clipboardFile = file
            files = [file]
            checkResult = nil
            phase = .idle
            Log.host.notice("apply-patch: clipboard patch accepted")
            await runCheck()
        } catch {
            phase = .failed(ToolsText.describe(error))
        }
    }

    @MainActor
    func setThreeWay(_ value: Bool) async {
        threeWay = value
        await runCheck()
    }

    /// パッチが 1 つのときだけ、当てられるかを何も変えずに確かめる。
    @MainActor
    private func runCheck() async {
        checkResult = nil
        guard files.count == 1, let file = files.first else { return }
        phase = .checking
        do {
            checkResult = try await service.check(root: root, patchFile: file, threeWay: threeWay)
            phase = .idle
        } catch {
            phase = .failed(ToolsText.describe(error))
        }
    }

    // MARK: - 適用

    /// 作業ツリーに当てるだけ（コミットは作らない）。
    @MainActor
    func applyToWorkingTree() async {
        guard canApplyToWorkingTree, let file = files.first else { return }
        phase = .working
        let service = self.service
        let root = self.root
        let useThreeWay = threeWay
        do {
            try await queue.write(root: root) {
                try await service.apply(root: root, patchFile: file, threeWay: useThreeWay)
            }
            phase = .applied(tr("作業ツリーに適用しました。コミットはまだ作られていません。"))
        } catch {
            phase = .failed(ToolsText.describe(error))
        }
    }

    /// コミットとして取り込む（`git am`）。
    @MainActor
    func importAsCommits() async {
        guard canImportAsCommits else { return }
        phase = .working
        let service = self.service
        let root = self.root
        let paths = files
        let useThreeWay = threeWay
        do {
            let result = try await queue.write(root: root) {
                try await service.applyMailbox(root: root, patchFiles: paths, threeWay: useThreeWay)
            }
            finish(result, count: paths.count)
        } catch {
            phase = .failed(ToolsText.describe(error))
        }
    }

    @MainActor
    func continueImport() async {
        await resume { service, root in try await service.continueMailbox(root: root) }
    }

    @MainActor
    func skipImport() async {
        await resume { service, root in try await service.skipMailbox(root: root) }
    }

    /// 取り込みをやめて始める前に戻す。取り消せないので、呼ぶ前に確認を出すこと。
    @MainActor
    func abortImport() async {
        phase = .working
        let service = self.service
        let root = self.root
        do {
            try await queue.write(root: root) {
                try await service.abortMailbox(root: root)
            }
            phase = .aborted
        } catch {
            phase = .failed(ToolsText.describe(error))
        }
    }

    @MainActor
    private func resume(_ operation: @escaping @Sendable (PatchService, String) async throws -> MailboxResult) async {
        phase = .working
        let service = self.service
        let root = self.root
        let count = files.count
        do {
            let result = try await queue.write(root: root) {
                try await operation(service, root)
            }
            finish(result, count: count)
        } catch {
            phase = .failed(ToolsText.describe(error))
        }
    }

    @MainActor
    private func finish(_ result: MailboxResult, count: Int) {
        switch result {
        case .completed:
            phase = .applied(tr("パッチをコミットとして取り込みました。"))
        case .stopped(let stop):
            phase = .stopped(stop)
        }
    }
}

struct ApplyPatchWindowView: View {
    @Bindable var model: ApplyPatchWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ToolsHeader(
                title: tr("パッチの適用 — \(model.repositoryName)"),
                subtitle: tr("パッチファイルを作業ツリーに当てるか、コミットとして取り込みます。")
            )
            Divider()
            ApplyPatchFiles(model: model)
            Divider()
            ApplyPatchStatus(model: model)
            Divider()
            ApplyPatchFooter(model: model, onClose: onClose)
        }
        .task { await model.load() }
    }
}

private struct ApplyPatchFiles: View {
    @Bindable var model: ApplyPatchWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button("パッチを選ぶ…") { choose() }
                    .disabled(model.isBusy || model.isStopped)
                    .accessibilityIdentifier("apply-patch-choose")
                Button("クリップボードから") { useClipboard() }
                    .disabled(model.isBusy || model.isStopped)
                    .help("コピーしてある差分の文字を、パッチとして受け取ります。")
                    .accessibilityIdentifier("apply-patch-clipboard")
                Toggle("3-way で適用（食い違いを調べて当てる）", isOn: Binding(
                    get: { model.threeWay },
                    set: { value in Task { await model.setThreeWay(value) } }
                ))
                .toggleStyle(.checkbox)
                .disabled(model.isBusy || model.isStopped)
            }
            if model.files.isEmpty {
                Text("パッチファイル（.patch / .diff）を選んでください。複数選ぶと、コミットとして順に取り込めます。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.files, id: \.self) { path in
                            Text(model.displayName(path))
                                .font(Theme.monospaced)
                                .textSelection(.enabled)
                                .help(path)
                                .accessibilityIdentifier("apply-patch-file")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
            }
            ApplyPatchCheckLabel(model: model)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func choose() {
        guard let urls = PanelChooser.chooseFiles(prompt: tr("選ぶ")) else { return }
        let paths = urls.map { $0.path }
        Task { await model.setFiles(paths) }
    }

    private func useClipboard() {
        let text = NSPasteboard.general.string(forType: .string)
        Task { await model.setClipboardText(text) }
    }
}

private struct ApplyPatchCheckLabel: View {
    @Bindable var model: ApplyPatchWindowModel

    var body: some View {
        if model.phase == .checking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("事前確認中")
            }
        } else if let result = model.checkResult {
            if result.canApply {
                Label("このパッチはそのまま適用できます。", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 12))
                    .accessibilityIdentifier("apply-patch-check-ok")
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Label("このままでは適用できません。", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 12))
                        .accessibilityIdentifier("apply-patch-check-problem")
                    ToolsErrorBox(text: result.message)
                        .accessibilityIdentifier("apply-patch-check-message")
                }
            }
        }
    }
}

private struct ApplyPatchStatus: View {
    @Bindable var model: ApplyPatchWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.phase {
            case .idle, .checking:
                Text("結果がここに表示されます。")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            case .working:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("実行中")
                }
            case .applied(let text):
                Label(text, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 12))
                    .accessibilityIdentifier("apply-patch-applied")
            case .aborted:
                Label("取り込みを中止して、始める前の状態に戻しました。", systemImage: "stop.circle.fill")
                    .foregroundStyle(.orange)
                    .font(.system(size: 12))
            case .failed(let text):
                ToolsErrorBox(text: text)
                    .accessibilityIdentifier("apply-patch-error")
            case .stopped(let stop):
                ApplyPatchStopped(model: model, stop: stop)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct ApplyPatchStopped: View {
    @Bindable var model: ApplyPatchWindowModel
    let stop: MailboxStop

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(PatchDisplay.stopText(stop), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 13, weight: .semibold))
            if !stop.message.isEmpty {
                ToolsErrorBox(text: stop.message)
            }
            Text("競合しているファイルを直して索引に追加してから「続行」、このパッチを飛ばすなら「スキップ」、やめるなら「中止」を押してください。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("続行") { Task { await model.continueImport() } }
                Button("スキップ") { Task { await model.skipImport() } }
                Button(tr("中止", context: "進行中の操作")) { confirmAbort() }
            }
        }
    }

    private func confirmAbort() {
        let agreed = ToolsActions.confirm(
            title: tr("パッチの取り込みを中止しますか？"),
            message: tr("ここまでに取り込んだコミットも取り消され、始める前の状態に戻ります。"),
            button: tr("中止する")
        )
        guard agreed else { return }
        Task { await model.abortImport() }
    }
}

private struct ApplyPatchFooter: View {
    @Bindable var model: ApplyPatchWindowModel
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Spacer()
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
            Button("適用") { Task { await model.applyToWorkingTree() } }
                .disabled(!model.canApplyToWorkingTree)
                .accessibilityIdentifier("apply-patch-apply")
                .help("作業ツリーに当てるだけで、コミットは作りません（パッチが 1 つのとき）。")
            Button("コミットとして取り込む") { Task { await model.importAsCommits() } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canImportAsCommits)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}
