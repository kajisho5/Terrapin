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
    /// 過去のファイルの中身を、必要になるまで省く（`--filter=blob:none`）。
    var omitsBlobs = false
    /// 履歴を浅く取る（`--depth`）。
    var isShallow = false
    /// 浅く取るときのコミットの数（入力欄の文字）。
    var depthText = "1"
    private(set) var folderName: String
    private(set) var lines: [DailyLogView.Line] = []
    private(set) var phase: Phase = .idle
    private(set) var clonedPath: String?
    /// Clone のあとで確かめて分かった、効かなかった指定の案内。
    private(set) var resultNotes: [String] = []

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
        !isRunning && !trimmedURL.isEmpty && !trimmedFolderName.isEmpty && inputProblem == nil && depthProblem == nil
    }

    /// 取り方の指定。浅く取る数が読めないときは nil（`depthProblem` に理由が出る）。
    var options: CloneOptions? {
        guard isShallow else { return CloneOptions(omitsBlobs: omitsBlobs) }
        guard let depth = CloneOptions.depth(fromText: depthText) else { return nil }
        return CloneOptions(omitsBlobs: omitsBlobs, depth: depth)
    }

    var depthProblem: String? {
        options == nil ? tr("コミットの数は、1 以上の整数で入れてください。") : nil
    }

    /// 取り方を指定したときに、実行の前に出す案内。指定していなければ空。
    var optionNotes: [String] {
        var notes: [String] = []
        if omitsBlobs {
            notes.append(tr("あとで差分の表示・Blame・変更内容の検索・過去のコミットへの切り替えをすると、足りない中身をリモートから取るため通信が起きます。リモートにつながらないと、それらの操作は失敗します。"))
        }
        if isShallow {
            notes.append(tr("指定した数より前の履歴は取りません。既定のブランチだけを取ります（--single-branch）。"))
        }
        // git は、file:// でない手元のパスからの Clone では --filter も --depth も無視する。
        if !notes.isEmpty, trimmedURL.hasPrefix("/"), FileManager.default.fileExists(atPath: trimmedURL) {
            notes.append(tr("ローカルのパスからの Clone では、git はこの指定を無視します。効かせるには、file:// で始まる URL にしてください。"))
        }
        return notes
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
        guard canStart, let options else { return }
        lines = []
        resultNotes = []
        lastLineIndex = [:]
        clonedPath = nil
        phase = .running
        task = Task { await self.run(options: options) }
    }

    func cancel() {
        task?.cancel()
    }

    @MainActor
    private func run(options: CloneOptions) async {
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
            try await RepositoryOperations.clone(
                url: address, into: destination, options: options, runner: runner, onOutput: sink
            )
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
            if options != CloneOptions() {
                resultNotes = await Self.notes(afterCloning: destination, options: options, runner: runner)
            }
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

    /// 指定が効いたかを、出来たリポジトリで確かめる（読むだけで、リモートへは取りに行かない）。
    /// git は、リモートが対応していない指定を警告だけ出して無視するので、出力の中の 1 行に気づかないと分からない。
    @MainActor
    private static func notes(afterCloning root: String, options: CloneOptions, runner: GitRunner) async -> [String] {
        let service = PartialCloneService(runner: runner)
        do {
            let outcome = CloneOutcome(
                isShallow: try await service.state(root: root).isShallow,
                hasOmittedObjects: try await service.hasOmittedObjects(root: root)
            )
            return outcome.notes(for: options)
        } catch {
            Log.host.error("checking the clone result failed: \(String(describing: error), privacy: .public)")
            return [tr("Clone はできましたが、取り方の指定が効いたかを確かめられませんでした: \(DailyErrorText.describe(error))")]
        }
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
            if !model.resultNotes.isEmpty {
                Divider()
                Text(model.resultNotes.joined(separator: "\n"))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.orange)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("clone-result-notes")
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
            optionsSection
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

    /// 取り方の指定（部分クローン・浅い複製）と、その案内。
    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("取り方").font(.system(size: 11)).foregroundStyle(.secondary)
            Toggle("過去のファイルの中身は、必要になったときに取る（--filter=blob:none）", isOn: $model.omitsBlobs)
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("clone-filter-blobs")
            HStack(spacing: 8) {
                Toggle("履歴を浅く取る（--depth）", isOn: $model.isShallow)
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("clone-shallow")
                TextField("コミットの数", text: $model.depthText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                    .disabled(!model.isShallow)
                    .accessibilityLabel("コミットの数")
                    .accessibilityIdentifier("clone-depth")
            }
            if let problem = model.depthProblem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.orange)
                    .accessibilityIdentifier("clone-depth-problem")
            }
            if !model.optionNotes.isEmpty {
                Text(model.optionNotes.joined(separator: "\n"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("clone-options-note")
            }
        }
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
