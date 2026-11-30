import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Repository Browser 画面の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class RepoBrowserWindowModel {
    enum ExportPhase: Equatable {
        case idle
        case running(String)
        case done(String)
        case failed(String)
    }

    /// 画面で下見する上限（バイト）。これより大きいファイルは表示を断る。
    static let previewLimit = 512 * 1024

    /// 参照の入力欄。
    var revisionText: String
    private(set) var branchNames: [String] = []
    private(set) var tagNames: [String] = []
    /// 表示中のコミット（完全なハッシュ）。読み込みに失敗したあいだは nil。
    private(set) var commit: String?
    private(set) var commitInfo: Commit?
    /// 表示中の参照（入力された名前）。
    private(set) var shownRevision: String?

    private(set) var topLevel: [RepoTreeEntry] = []
    private(set) var children: [String: [RepoTreeEntry]] = [:]
    private(set) var expanded: Set<String> = []
    private(set) var loadingFolders: Set<String> = []
    private(set) var rows: [RepoTreeRow] = []
    private(set) var isLoading = true
    private(set) var errorText: String?

    private(set) var selection: String?
    private(set) var preview: RepoFilePreview?
    private(set) var isLoadingPreview = false
    private(set) var previewErrorText: String?
    private(set) var exportPhase: ExportPhase = .idle

    let root: String
    private let runner: GitRunner
    private let service: RepoBrowserService
    private var previewGeneration = 0

    init(root: String, runner: GitRunner, revision: String) {
        self.root = root
        self.runner = runner
        self.service = RepoBrowserService(runner: runner)
        self.revisionText = revision
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var selectedEntry: RepoTreeEntry? {
        guard let selection else { return nil }
        return rows.first { $0.entry.path == selection }?.entry
    }

    /// 下見のテキストを行に分けたもの（大きなファイルでも、見えている行だけを描くため）。
    var previewLines: [String] {
        guard case .text(let text) = preview else { return [] }
        var lines = text.components(separatedBy: "\n")
        if text.hasSuffix("\n") { lines.removeLast() }
        return lines
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        await open(revisionText)
        // 参照の一覧は「選ぶ」メニューのためだけに使う。読めなくてもツリーは見られるので、理由を並べて出す。
        do {
            let branches = try await LogService(runner: runner).branches(root: root)
            branchNames = branches.local.map(\.name) + branches.remote.map(\.name)
            tagNames = try await HistoryOperations(root: root, runner: runner).tags().map(\.name)
        } catch {
            let text = tr("ブランチ・タグの一覧を読めませんでした: ") + ToolsText.describe(error)
            errorText = errorText.map { $0 + "\n" + text } ?? text
        }
    }

    /// 参照を開き直す。展開・選択・下見は最初の状態に戻す。
    @MainActor
    func open(_ revision: String) async {
        let name = revision.trimmingCharacters(in: .whitespaces)
        revisionText = name
        isLoading = true
        errorText = nil
        expanded = []
        children = [:]
        loadingFolders = []
        selection = nil
        preview = nil
        previewErrorText = nil
        previewGeneration += 1
        do {
            let resolved = try await service.resolveCommit(root: root, revision: name)
            let entries = try await service.entries(root: root, commit: resolved)
            commitInfo = try await ToolsActions.lookupCommit(root: root, runner: runner, revision: resolved)
            commit = resolved
            shownRevision = name
            topLevel = entries
        } catch {
            commit = nil
            commitInfo = nil
            shownRevision = nil
            topLevel = []
            errorText = ToolsText.describe(error)
        }
        refreshRows()
        isLoading = false
    }

    /// フォルダの展開・折りたたみ。中身は初めて開くときに読む。
    @MainActor
    func toggle(_ entry: RepoTreeEntry) async {
        guard entry.kind == .folder, let commit else { return }
        if expanded.contains(entry.path) {
            expanded.remove(entry.path)
            refreshRows()
            return
        }
        expanded.insert(entry.path)
        if children[entry.path] == nil {
            loadingFolders.insert(entry.path)
            refreshRows()
            do {
                let inner = try await service.entries(root: root, commit: commit, folder: entry.path)
                // 読み込み中に別の参照を開いていたら、古い結果を入れない。
                if self.commit == commit { children[entry.path] = inner }
            } catch {
                expanded.remove(entry.path)
                errorText = ToolsText.describe(error)
            }
            loadingFolders.remove(entry.path)
        }
        refreshRows()
    }

    @MainActor
    func select(_ path: String?) async {
        selection = path
        previewGeneration += 1
        let generation = previewGeneration
        preview = nil
        previewErrorText = nil
        guard let entry = selectedEntry, entry.kind != .folder else {
            isLoadingPreview = false
            return
        }
        isLoadingPreview = true
        do {
            let loaded = try await service.preview(root: root, entry: entry, limit: Self.previewLimit)
            // 読み込み中に別のファイルが選ばれていたら、古い結果で上書きしない。
            if generation == previewGeneration { preview = loaded }
        } catch {
            if generation == previewGeneration { previewErrorText = ToolsText.describe(error) }
        }
        if generation == previewGeneration { isLoadingPreview = false }
    }

    /// 選んだ項目を書き出す。`destination` は保存パネルで選んだ場所（同じ名前は置き換えを確かめ済み）。
    @MainActor
    func export(_ entry: RepoTreeEntry, to destination: String) async {
        guard let commit else { return }
        exportPhase = .running(entry.path)
        do {
            try await service.export(root: root, commit: commit, entry: entry, destination: destination, replaceExisting: true)
            exportPhase = .done(destination)
        } catch {
            exportPhase = .failed(ToolsText.describe(error))
        }
    }

    func dismissExportResult() {
        exportPhase = .idle
    }

    private func refreshRows() {
        rows = RepoBrowserService.visibleRows(topLevel: topLevel, children: children, expanded: expanded)
    }
}

/// Repository Browser 画面。上に参照の指定、左にファイルツリー、右に選んだファイルの中身。
struct RepoBrowserWindowView: View {
    @Bindable var model: RepoBrowserWindowModel
    /// 「このファイルの履歴」。引数はリポジトリの最上位からの相対パスと、フォルダ（サブモジュールを含む）かどうか。
    let onShowHistory: (_ path: String, _ isFolder: Bool) -> Void
    /// 「Blame」。引数は相対パスと、表示中のコミット（完全なハッシュ）。
    let onBlame: (_ path: String, _ commit: String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            RepoBrowserToolbar(model: model)
            Divider()
            HSplitView {
                RepoBrowserTreePane(model: model, onShowHistory: onShowHistory, onBlame: onBlame)
                    .frame(minWidth: 260, idealWidth: 340)
                RepoBrowserPreviewPane(model: model, onShowHistory: onShowHistory, onBlame: onBlame)
                    .frame(minWidth: 320, idealWidth: 560)
            }
            RepoBrowserExportStatus(model: model)
        }
        .task { await model.load() }
    }
}

/// 上の帯: 参照の入力と選択、表示中のコミット。
private struct RepoBrowserToolbar: View {
    @Bindable var model: RepoBrowserWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("参照").font(.system(size: 12, weight: .semibold))
                TextField("ブランチ名・タグ名・ハッシュ", text: $model.revisionText)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .frame(maxWidth: 320)
                    .onSubmit { Task { await model.open(model.revisionText) } }
                    .accessibilityIdentifier("repo-browser-revision")
                Menu("選ぶ") {
                    Button("HEAD") { Task { await model.open("HEAD") } }
                    if !model.branchNames.isEmpty {
                        Divider()
                        ForEach(model.branchNames, id: \.self) { name in
                            Button(name) { Task { await model.open(name) } }
                        }
                    }
                    if !model.tagNames.isEmpty {
                        Divider()
                        ForEach(model.tagNames, id: \.self) { name in
                            Button(name) { Task { await model.open(name) } }
                        }
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("repo-browser-revision-menu")
                Button(tr("表示", context: "ボタン")) { Task { await model.open(model.revisionText) } }
                    .disabled(model.isLoading || model.revisionText.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("repo-browser-open")
                Spacer(minLength: 0)
                if model.isLoading {
                    ProgressView().controlSize(.small)
                }
            }
            if let info = model.commitInfo {
                Text(tr("\(info.shortHash)  \(info.subject)  — \(info.authorName)、\(LogDisplay.fullDate(info.authorDate))"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("repo-browser-commit")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.panel)
    }
}

/// 左: ファイルツリー。フォルダは ▸ で展開する。
private struct RepoBrowserTreePane: View {
    @Bindable var model: RepoBrowserWindowModel
    let onShowHistory: (String, Bool) -> Void
    let onBlame: (String, String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let errorText = model.errorText {
                ToolsErrorBox(text: errorText)
                    .padding(10)
                Divider()
            }
            if model.isLoading && model.rows.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.rows.isEmpty {
                Text(model.commit == nil ? tr("表示できるファイルがありません。") : tr("このコミットにはファイルがありません。"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(model.rows) { row in
                            RepoBrowserTreeRow(
                                row: row, isSelected: row.id == model.selection,
                                isLoading: model.loadingFolders.contains(row.id),
                                onToggle: { Task { await model.toggle(row.entry) } }
                            )
                            .onTapGesture(count: 2) {
                                if row.entry.isFolder { Task { await model.toggle(row.entry) } }
                            }
                            .onTapGesture { Task { await model.select(row.id) } }
                            .contextMenu {
                                RepoBrowserEntryMenu(
                                    model: model, entry: row.entry, onShowHistory: onShowHistory, onBlame: onBlame
                                )
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("repo-browser-tree")
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// ツリーの 1 行。
private struct RepoBrowserTreeRow: View {
    let row: RepoTreeRow
    let isSelected: Bool
    let isLoading: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: CGFloat(row.depth) * 14, height: 1)
            if row.entry.isFolder {
                Button(action: onToggle) {
                    Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 12, height: 12)
                }
                .buttonStyle(.plain)
                .foregroundStyle(secondaryColor)
                .accessibilityIdentifier("repo-browser-disclosure-\(row.entry.path)")
            } else {
                Color.clear.frame(width: 12, height: 12)
            }
            Image(systemName: icon)
                .foregroundStyle(secondaryColor)
                .frame(width: 16)
            Text(row.entry.name)
                .foregroundStyle(primaryColor)
                .lineLimit(1)
                .truncationMode(.middle)
            if isLoading {
                ProgressView().controlSize(.mini)
            }
            Spacer(minLength: 8)
            if let size = row.entry.size, row.entry.kind != .symlink {
                Text(RepoBrowserDisplay.sizeText(size))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(secondaryColor)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("repo-browser-row-\(row.entry.path)")
    }

    private var icon: String {
        switch row.entry.kind {
        case .folder: return row.isExpanded ? "folder.fill" : "folder"
        case .file: return "doc.text"
        case .executable: return "terminal"
        case .symlink: return "arrow.turn.up.right"
        case .submodule: return "shippingbox"
        }
    }

    private var primaryColor: Color {
        isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color(nsColor: .labelColor)
    }

    private var secondaryColor: Color {
        isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color(nsColor: .secondaryLabelColor)
    }
}

/// 項目のショートカットメニューと、下見の上の操作で共通に使うボタン。
private struct RepoBrowserEntryMenu: View {
    let model: RepoBrowserWindowModel
    let entry: RepoTreeEntry
    let onShowHistory: (String, Bool) -> Void
    let onBlame: (String, String) -> Void

    var body: some View {
        Button("書き出し…") { RepoBrowserExport.choose(model: model, entry: entry) }
            .disabled(entry.kind == .submodule)
        Divider()
        Button("このファイルの履歴") { onShowHistory(entry.path, RepoBrowserExport.isFolderForHistory(entry)) }
        Button("Blame") {
            if let commit = model.commit { onBlame(entry.path, commit) }
        }
        .disabled(!RepoBrowserExport.canBlame(entry) || model.commit == nil)
        Divider()
        Button("パスをコピー") { ToolsActions.copy(entry.path) }
    }
}

/// 書き出しの保存先を選ぶ。
enum RepoBrowserExport {
    static func choose(model: RepoBrowserWindowModel, entry: RepoTreeEntry) {
        let message = entry.isFolder
            ? tr("フォルダ「\(entry.name)」を、表示中のコミットの中身で書き出します。")
            : tr("ファイル「\(entry.name)」を、表示中のコミットの中身で書き出します。")
        guard let url = PanelChooser.chooseSaveLocation(
            suggestedName: entry.name, title: tr("書き出し先を選ぶ"), message: message, canCreateDirectories: true
        ) else { return }
        Task { await model.export(entry, to: url.path) }
    }

    /// 履歴をフォルダとして絞るか（リネームを辿らない）。サブモジュールも作業ツリーではフォルダなので同じに扱う。
    static func isFolderForHistory(_ entry: RepoTreeEntry) -> Bool {
        entry.kind == .folder || entry.kind == .submodule
    }

    /// Blame できるのは中身を持つファイルだけ。
    static func canBlame(_ entry: RepoTreeEntry) -> Bool {
        entry.kind == .file || entry.kind == .executable
    }
}

/// 右: 選んだファイルの中身。テキストは行番号つきで、見えている行だけを描く。
private struct RepoBrowserPreviewPane: View {
    @Bindable var model: RepoBrowserWindowModel
    let onShowHistory: (String, Bool) -> Void
    let onBlame: (String, String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let entry = model.selectedEntry {
                Text(entry.path)
                    .font(Theme.monospaced)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("repo-browser-preview-path")
                Spacer(minLength: 8)
                Button("書き出し…") { RepoBrowserExport.choose(model: model, entry: entry) }
                    .disabled(entry.kind == .submodule || isExporting)
                    .accessibilityIdentifier("repo-browser-export")
                Button("このファイルの履歴") { onShowHistory(entry.path, RepoBrowserExport.isFolderForHistory(entry)) }
                    .accessibilityIdentifier("repo-browser-history")
                Button("Blame") {
                    if let commit = model.commit { onBlame(entry.path, commit) }
                }
                .disabled(!RepoBrowserExport.canBlame(entry) || model.commit == nil)
                .accessibilityIdentifier("repo-browser-blame")
            } else {
                Text("ファイルを選ぶと中身が出ます。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Theme.panel)
    }

    private var isExporting: Bool {
        if case .running = model.exportPhase { return true }
        return false
    }

    @ViewBuilder
    private var content: some View {
        if let errorText = model.previewErrorText {
            ToolsErrorBox(text: errorText)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if model.isLoadingPreview {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let entry = model.selectedEntry, entry.isFolder {
            placeholder(tr("フォルダです。左の ▸ で中身を開けます。書き出しはフォルダごとできます。"))
        } else if let preview = model.preview {
            if let refusal = RepoBrowserDisplay.refusal(preview) {
                placeholder(refusal)
            } else if model.previewLines.isEmpty {
                placeholder(tr("空のファイルです。"))
            } else {
                RepoBrowserTextView(lines: model.previewLines)
            }
        } else {
            Color.clear
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .multilineTextAlignment(.center)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("repo-browser-preview-message")
    }
}

/// テキストの中身を行番号つきで並べる。
private struct RepoBrowserTextView: View {
    let lines: [String]

    var body: some View {
        let numberWidth = CGFloat(String(lines.count).count) * 8 + 12
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { offset, line in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(offset + 1)")
                            .foregroundStyle(.secondary)
                            .frame(width: numberWidth, alignment: .trailing)
                        Text(line.isEmpty ? " " : line)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .font(Theme.monospaced)
                    .frame(height: 17, alignment: .leading)
                }
            }
            .padding(.vertical, 6)
            .padding(.trailing, 12)
        }
        .accessibilityIdentifier("repo-browser-preview-text")
    }
}

/// 下の帯: 書き出しの進み具合と結果。
private struct RepoBrowserExportStatus: View {
    @Bindable var model: RepoBrowserWindowModel

    var body: some View {
        switch model.exportPhase {
        case .idle:
            EmptyView()
        case .running(let path):
            bar {
                ProgressView().controlSize(.small)
                Text(tr("書き出し中: \(path)"))
                    .font(.system(size: 12))
                Spacer(minLength: 0)
            }
        case .done(let destination):
            bar {
                Label(tr("書き出しました: \(destination)"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("repo-browser-export-result")
                Spacer(minLength: 8)
                Button("Finder で表示") { ToolsActions.reveal([destination]) }
                Button("閉じる") { model.dismissExportResult() }
            }
        case .failed(let text):
            bar {
                ToolsErrorBox(text: text)
                    .accessibilityIdentifier("repo-browser-export-error")
                Button("閉じる") { model.dismissExportResult() }
            }
        }
    }

    private func bar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8, content: content)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Theme.panel)
        }
    }
}
