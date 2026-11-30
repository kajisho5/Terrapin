import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// パッチにするコミットの範囲の選び方。
enum PatchRangeKind: String, CaseIterable, Identifiable {
    case latest = "直近の N 件" // l10n-ignore（識別用。画面には title を出す）
    case fromCommit = "このコミットから HEAD まで" // l10n-ignore（識別用。画面には title を出す）

    var id: String { rawValue }

    /// 画面に出す名前。
    var title: String {
        switch self {
        case .latest: return tr("直近の N 件")
        case .fromCommit: return tr("このコミットから HEAD まで")
        }
    }
}

/// パッチの作成画面の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class CreatePatchWindowModel {
    enum Phase: Equatable {
        case idle
        case running
        case failed(String)
    }

    var kind: PatchRangeKind = .latest
    var count = 1
    var commitText = ""
    private(set) var outputDirectory: String?
    private(set) var createdFiles: [String] = []
    private(set) var phase: Phase = .idle
    private(set) var noticeText: String?

    let root: String
    private let service: PatchService

    init(root: String, runner: GitRunner) {
        self.root = root
        self.service = PatchService(runner: runner)
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var range: PatchRange? {
        switch kind {
        case .latest:
            return count >= 1 ? .latest(count) : nil
        case .fromCommit:
            let text = commitText.trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : PatchDisplay.rangeIncluding(commit: text)
        }
    }

    var canCreate: Bool {
        phase != .running && outputDirectory != nil && range != nil
    }

    func setOutputDirectory(_ path: String) {
        outputDirectory = path
    }

    /// 画面の外で起きた失敗（メールの下書きを開けないなど）を知らせる。
    func report(_ text: String) {
        noticeText = text
    }

    @MainActor
    func create() async {
        guard canCreate, let range = self.range, let directory = outputDirectory else { return }
        phase = .running
        noticeText = nil
        do {
            createdFiles = try await service.createPatches(root: root, range: range, outputDirectory: directory)
            phase = .idle
            if createdFiles.isEmpty { noticeText = tr("対象のコミットがないため、パッチは作られませんでした。") }
        } catch {
            createdFiles = []
            phase = .failed(ToolsText.describe(error))
        }
    }
}

struct CreatePatchWindowView: View {
    @Bindable var model: CreatePatchWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ToolsHeader(
                title: tr("パッチの作成 — \(model.repositoryName)"),
                subtitle: tr("コミットを、メールなどで渡せるパッチファイルにします。")
            )
            Divider()
            CreatePatchForm(model: model)
            Divider()
            CreatePatchResult(model: model)
            Divider()
            CreatePatchFooter(model: model, onClose: onClose)
        }
    }
}

private struct CreatePatchForm: View {
    @Bindable var model: CreatePatchWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("範囲").font(.system(size: 12, weight: .semibold))
                Picker("", selection: $model.kind) {
                    ForEach(PatchRangeKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                // 区切りボタンは枠の中で中央に置かれ、見出しより右にずれるので、自分の幅にして左にそろえる。
                .fixedSize()
                switch model.kind {
                case .latest:
                    Stepper(tr("直近 \(count: model.count) 件"), value: $model.count, in: 1...999)
                        .fixedSize()
                case .fromCommit:
                    TextField("開始のコミットのハッシュ（このコミットも含む）", text: $model.commitText)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                        .accessibilityIdentifier("create-patch-commit")
                }
            }
            CreatePatchDirectorySection(model: model)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct CreatePatchDirectorySection: View {
    @Bindable var model: CreatePatchWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("出力先のフォルダ").font(.system(size: 12, weight: .semibold))
            HStack(spacing: 8) {
                Text(model.outputDirectory ?? tr("まだ選んでいません"))
                    .font(Theme.monospaced)
                    .foregroundStyle(model.outputDirectory == nil ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("create-patch-output-directory")
                Button("選ぶ…") { chooseDirectory() }
                    .accessibilityIdentifier("create-patch-choose-directory")
            }
        }
    }

    private func chooseDirectory() {
        guard let url = PanelChooser.chooseFolder(prompt: tr("選ぶ"), canCreateDirectories: true) else { return }
        model.setOutputDirectory(url.path)
    }
}

private struct CreatePatchResult: View {
    @Bindable var model: CreatePatchWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .failed(let text) = model.phase {
                ToolsErrorBox(text: text)
                    .accessibilityIdentifier("create-patch-error")
            }
            if let notice = model.noticeText {
                Text(notice)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
            if model.createdFiles.isEmpty {
                if model.phase == .running {
                    ProgressView().controlSize(.small)
                } else {
                    Text("作ったパッチのファイルがここに並びます。")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
            } else {
                Text(tr("\(count: model.createdFiles.count) 件のパッチを作りました"))
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityIdentifier("create-patch-result-count")
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.createdFiles, id: \.self) { path in
                            Text(PatchDisplay.fileName(path))
                                .font(Theme.monospaced)
                                .textSelection(.enabled)
                                .help(path)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct CreatePatchFooter: View {
    @Bindable var model: CreatePatchWindowModel
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if !model.createdFiles.isEmpty {
                Button("Finder で表示") { ToolsActions.reveal(model.createdFiles) }
                Button("メールの下書きに添付") { attachToMail() }
            }
            Spacer()
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
            Button("パッチを作る") { Task { await model.create() } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canCreate)
                .accessibilityIdentifier("create-patch-run")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func attachToMail() {
        if !ToolsActions.composeMail(attaching: model.createdFiles) {
            model.report(tr("メールの下書きを開けませんでした。メールアプリの設定を確認してください。"))
        }
    }
}
