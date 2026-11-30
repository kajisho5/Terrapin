import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Clone 画面の状態。まだリポジトリが無いので、順番待ち（RepositoryQueue）は使わない。
@Observable
final class CloneWindowModel {
    enum Phase: Equatable {
        case idle
        case running
        case succeeded
        case failed(String)
        case cancelled
    }

    var url: String
    var parentPath: String
    private(set) var folderName: String
    private(set) var lines: [DailyLogView.Line] = []
    private(set) var phase: Phase = .idle
    private(set) var clonedPath: String?

    private let runner: GitRunner
    private var folderNameEdited = false
    private var task: Task<Void, Never>?
    private var nextLineID = 0
    private var lastLineIndex: [GitOutputSource: Int] = [:]
    /// 実行が終わったとき（成功・失敗・中止）に呼ばれる。終わった操作の通知に使う。
    @ObservationIgnored var onFinished: ((CompletionNotice.Completion) -> Void)?

    init(url: String, parentPath: String, runner: GitRunner) {
        self.url = url
        self.parentPath = parentPath
        self.runner = runner
        self.folderName = CloneURL.defaultFolderName(for: url) ?? ""
    }

    var isRunning: Bool { phase == .running }
    private var trimmedURL: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedFolderName: String { folderName.trimmingCharacters(in: .whitespaces) }

    var destinationPath: String {
        (parentPath as NSString).appendingPathComponent(trimmedFolderName)
    }

    /// 実行前に分かる問題。あれば画面に出して、実行させない。
    var inputProblem: String? {
        var isDirectory: ObjCBool = false
        let parentExists = FileManager.default.fileExists(atPath: parentPath, isDirectory: &isDirectory)
        guard parentExists, isDirectory.boolValue else {
            return tr("保存先のフォルダが見つかりません。")
        }
        guard !trimmedFolderName.isEmpty else { return nil }
        guard CloneURL.isUsableFolderName(trimmedFolderName) else {
            return tr("フォルダ名に使えない文字が含まれています（/ や : など）。")
        }
        if FileManager.default.fileExists(atPath: destinationPath) {
            return tr("保存先に「\(trimmedFolderName)」がすでにあります。フォルダ名か保存先を変えてください。")
        }
        return nil
    }

    var canStart: Bool {
        !isRunning && !trimmedURL.isEmpty && !trimmedFolderName.isEmpty && inputProblem == nil
    }

    /// URL が変わったとき、フォルダ名を手で直していなければ URL から決め直す。
    func urlDidChange() {
        guard !folderNameEdited else { return }
        folderName = CloneURL.defaultFolderName(for: url) ?? ""
    }

    func setFolderName(_ value: String) {
        folderName = value
        // 空に戻したら、また URL から自動で決める。
        folderNameEdited = !value.isEmpty
        if value.isEmpty { urlDidChange() }
    }

    @MainActor
    func start() {
        guard canStart else { return }
        lines = []
        lastLineIndex = [:]
        clonedPath = nil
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

        let runner = self.runner
        let address = trimmedURL
        let destination = destinationPath
        let started = Date()
        var failure: Error?
        do {
            try await RepositoryOperations.clone(url: address, into: destination, runner: runner, onOutput: sink)
        } catch {
            failure = error
        }
        continuation.finish()
        await pump.value

        if let failure {
            if failure is CancellationError {
                phase = .cancelled
            } else {
                phase = .failed(DailyErrorText.describe(failure))
            }
        } else {
            clonedPath = destination
            phase = .succeeded
        }
        let outcome: CompletionNotice.Outcome
        switch phase {
        case .succeeded: outcome = .succeeded
        case .cancelled: outcome = .cancelled
        default: outcome = .failed
        }
        // 通知に出すのは保存先のフォルダの名前だけ（URL は渡さない）。
        onFinished?(CompletionNotice.Completion(
            operation: "Clone", repositoryPath: destination, duration: Date().timeIntervalSince(started), outcome: outcome
        ))
    }

    @MainActor
    private func append(_ line: GitOutputLine) {
        // 進捗（\r での上書き）は、同じ出力元の直前の行を置き換える。
        if line.replacesPrevious, let index = lastLineIndex[line.source], index < lines.count {
            lines[index].text = line.text
            return
        }
        lines.append(DailyLogView.Line(id: nextLineID, text: line.text))
        nextLineID += 1
        lastLineIndex[line.source] = lines.count - 1
    }
}

struct CloneWindowView: View {
    @Bindable var model: CloneWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(
                title: "Clone",
                subtitle: tr("リモートのリポジトリを、このコンピュータのフォルダに複製します。")
            )
            Divider()
            form
            Divider()
            DailyLogView(lines: model.lines, placeholder: tr("ここに git の出力が表示されます。"))
            if case .failed(let text) = model.phase {
                Divider()
                DailyErrorBox(text: text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
            Divider()
            footer
        }
        .onChange(of: model.url) { model.urlDidChange() }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("URL").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("https://example.invalid/sample-shop/cart.git", text: $model.url)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("clone-url")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("保存先のフォルダ").font(.system(size: 11)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("保存先のフォルダ", text: $model.parentPath)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("clone-parent-path")
                    Button("選択...") { chooseParentFolder() }
                        .accessibilityIdentifier("clone-choose-parent")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("フォルダ名").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("フォルダ名", text: Binding(
                    get: { model.folderName },
                    set: { model.setFolderName($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("clone-folder-name")
            }
            if let problem = model.inputProblem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.orange)
            } else if !model.folderName.isEmpty {
                Text(tr("作成先: \(model.destinationPath)"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .disabled(model.isRunning)
        .padding(14)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            CloneStatusLabel(phase: model.phase)
            Spacer()
            if model.isRunning {
                Button("中止") { model.cancel() }
            } else {
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
                if model.phase == .succeeded, let path = model.clonedPath {
                    Button("Finder で表示") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                    .accessibilityIdentifier("clone-reveal-button")
                } else {
                    Button("Clone") { model.start() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!model.canStart)
                        .accessibilityIdentifier("clone-button")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func chooseParentFolder() {
        let chosen = PanelChooser.chooseFolder(
            prompt: tr("選択"),
            directoryURL: URL(fileURLWithPath: model.parentPath, isDirectory: true),
            canCreateDirectories: true
        )
        if let chosen {
            model.parentPath = chosen.path
        }
    }
}

private struct CloneStatusLabel: View {
    let phase: CloneWindowModel.Phase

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
