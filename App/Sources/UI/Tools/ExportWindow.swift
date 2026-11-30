import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// 書き出す対象の種類。
enum ExportTarget: String, CaseIterable, Identifiable {
    case head = "HEAD"
    case branch = "ブランチ" // l10n-ignore（識別用。画面には title を出す）
    case tag = "タグ" // l10n-ignore（識別用。画面には title を出す）
    case hash = "ハッシュ" // l10n-ignore（識別用。画面には title を出す）

    var id: String { rawValue }

    /// 画面に出す名前。
    var title: String {
        switch self {
        case .head: return rawValue
        case .branch: return tr("ブランチ")
        case .tag: return tr("タグ", context: "1 つ")
        case .hash: return tr("ハッシュ")
        }
    }
}

/// Export 画面の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class ExportWindowModel {
    enum Phase: Equatable {
        case idle
        case running
        case done(String)
        case failed(String)
    }

    var target: ExportTarget = .head
    var branchName = ""
    var tagName = ""
    var hashText = ""
    private(set) var format: ExportFormat = .zip
    var usesPrefix = true
    var prefix: String
    private(set) var outputPath: String?
    private(set) var phase: Phase = .idle
    private(set) var branchNames: [String] = []
    private(set) var tagNames: [String] = []

    let root: String
    private let runner: GitRunner

    init(root: String, runner: GitRunner) {
        self.root = root
        self.runner = runner
        self.prefix = (root as NSString).lastPathComponent
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    /// 書き出す参照。
    var revision: String {
        switch target {
        case .head: return "HEAD"
        case .branch: return branchName
        case .tag: return tagName
        case .hash: return hashText.trimmingCharacters(in: .whitespaces)
        }
    }

    var defaultFileName: String {
        ExportDisplay.defaultFileName(repositoryName: repositoryName, revision: revision, format: format)
    }

    var canExport: Bool {
        phase != .running && outputPath != nil && !revision.isEmpty
    }

    @MainActor
    func load() async {
        do {
            let branches = try await LogService(runner: runner).branches(root: root)
            branchNames = branches.local.map(\.name) + branches.remote.map(\.name)
            branchName = branches.current ?? branchNames.first ?? ""
            let tags = try await HistoryOperations(root: root, runner: runner).tags()
            tagNames = tags.map(\.name)
            tagName = tagNames.first ?? ""
        } catch {
            phase = .failed(ToolsText.describe(error))
        }
    }

    func setFormat(_ value: ExportFormat) {
        format = value
        if let path = outputPath {
            outputPath = ExportDisplay.replacingExtension(path: path, format: value)
        }
    }

    func setOutputPath(_ path: String) {
        outputPath = ExportDisplay.replacingExtension(path: path, format: format)
    }

    @MainActor
    func runExport() async {
        guard canExport, let path = outputPath else { return }
        phase = .running
        let trimmedPrefix = prefix.trimmingCharacters(in: .whitespaces)
        let request = ExportRequest(
            revision: revision, outputPath: path, format: format,
            prefix: usesPrefix && !trimmedPrefix.isEmpty ? trimmedPrefix : nil
        )
        do {
            try await ExportService(runner: runner).export(root: root, request: request)
            phase = .done(path)
        } catch {
            phase = .failed(ToolsText.describe(error))
        }
    }
}

struct ExportWindowView: View {
    @Bindable var model: ExportWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ToolsHeader(
                title: "Export — \(model.repositoryName)",
                subtitle: tr("指定した時点のファイルを、Git の管理ファイルなしで zip / tar.gz に書き出します。")
            )
            Divider()
            ExportForm(model: model)
            Divider()
            ExportFooter(model: model, onClose: onClose)
        }
        .task { await model.load() }
    }
}

private struct ExportForm: View {
    @Bindable var model: ExportWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ExportTargetSection(model: model)
            VStack(alignment: .leading, spacing: 4) {
                Text("形式").font(.system(size: 12, weight: .semibold))
                Picker("", selection: Binding(get: { model.format }, set: { model.setFormat($0) })) {
                    Text("zip").tag(ExportFormat.zip)
                    Text("tar.gz").tag(ExportFormat.tarGz)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                // 区切りボタンは枠の中で中央に置かれ、見出しより右にずれるので、自分の幅にして左にそろえる。
                .fixedSize()
                .accessibilityIdentifier("export-format")
            }
            ExportDestinationSection(model: model)
            VStack(alignment: .leading, spacing: 4) {
                Toggle("中身を 1 つのフォルダに入れる", isOn: $model.usesPrefix)
                    .toggleStyle(.checkbox)
                TextField("フォルダ名", text: $model.prefix)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!model.usesPrefix)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ExportTargetSection: View {
    @Bindable var model: ExportWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("対象").font(.system(size: 12, weight: .semibold))
            Picker("", selection: $model.target) {
                ForEach(ExportTarget.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            // 区切りボタンは枠の中で中央に置かれ、見出しより右にずれるので、自分の幅にして左にそろえる。
            .fixedSize()
            switch model.target {
            case .head:
                Text("現在のコミットの内容を書き出します。コミットしていない変更は入りません。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            case .branch:
                Picker("", selection: $model.branchName) {
                    ForEach(model.branchNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .labelsHidden()
                .frame(width: 320)
            case .tag:
                if model.tagNames.isEmpty {
                    Text("タグがありません。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Picker("", selection: $model.tagName) {
                        ForEach(model.tagNames, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 320)
                }
            case .hash:
                TextField("コミットのハッシュ", text: $model.hashText)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
            }
        }
    }
}

private struct ExportDestinationSection: View {
    @Bindable var model: ExportWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("保存先").font(.system(size: 12, weight: .semibold))
            HStack(spacing: 8) {
                Text(model.outputPath ?? tr("まだ選んでいません"))
                    .font(Theme.monospaced)
                    .foregroundStyle(model.outputPath == nil ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("export-output-path")
                Button("選ぶ…") { chooseDestination() }
                    .accessibilityIdentifier("export-choose-destination")
            }
        }
    }

    private func chooseDestination() {
        guard let url = PanelChooser.chooseSaveLocation(suggestedName: model.defaultFileName, canCreateDirectories: true) else { return }
        model.setOutputPath(url.path)
    }
}

private struct ExportFooter: View {
    @Bindable var model: ExportWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.phase {
            case .idle:
                EmptyView()
            case .running:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("書き出し中")
                }
            case .done(let path):
                Label(tr("書き出しました: \(path)"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("export-result")
            case .failed(let text):
                ToolsErrorBox(text: text)
                    .accessibilityIdentifier("export-error")
            }
            HStack(spacing: 10) {
                Spacer()
                if case .done(let path) = model.phase {
                    Button("Finder で表示") { ToolsActions.reveal([path]) }
                }
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("Export") { Task { await model.runExport() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canExport)
                    .accessibilityIdentifier("export-run")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}
