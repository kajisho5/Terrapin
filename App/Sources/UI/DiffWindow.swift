import AppKit
import Observation
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 単体の差分画面（右クリックの「Diff」、コミット 1 件、2 つのコミットの比較で使う）。
@Observable
final class DiffWindowModel {
    struct Item: Identifiable, Equatable {
        let id: String          // リポジトリの最上位からの相対パス
        var diff: FileDiff?
    }

    private(set) var items: [Item] = []
    private(set) var isLoading = true
    private(set) var errorText: String?
    var selection: String?
    var mode: DiffMode = .unified
    /// 空白の扱いと文脈の行数。変えると読み直す（画面の `.task(id:)` から）。
    var options: DiffOptions = .standard
    /// 空白とタブを印で見せるか（表示だけ。読み直さない）。
    var showsWhitespace = false
    /// 読み込んだ回数。画像の比較を読み直すきっかけに使う。
    private(set) var loadCount = 0

    let root: String
    private let relativePaths: [String]
    private let service: DiffService
    private let imageSource: ImageDiffSource

    /// 見せるコミット。nil のときは、作業ツリーと HEAD の差分を見せる。
    private let commit: String?
    /// 比べる 2 つのコミット。あるときは `commit` より優先して、その間の差分を見せる。
    private let comparison: (base: String, target: String)?

    /// 選んだファイルについて、作業ツリーと HEAD の差分を見せる。
    init(root: String, relativePaths: [String], runner: GitRunner) {
        self.root = root
        self.relativePaths = relativePaths
        self.commit = nil
        self.comparison = nil
        self.service = DiffService(runner: runner)
        self.imageSource = ImageDiffSource(runner: runner)
    }

    /// コミット 1 件で変わった内容を見せる。
    init(root: String, commit: String, runner: GitRunner) {
        self.root = root
        self.relativePaths = []
        self.commit = commit
        self.comparison = nil
        self.service = DiffService(runner: runner)
        self.imageSource = ImageDiffSource(runner: runner)
    }

    /// 2 つのコミット（または参照）の間の差分を、`base` から `target` への変更として見せる。
    init(root: String, base: String, target: String, runner: GitRunner) {
        self.root = root
        self.relativePaths = []
        self.commit = nil
        self.comparison = (base, target)
        self.service = DiffService(runner: runner)
        self.imageSource = ImageDiffSource(runner: runner)
    }

    var selectedDiff: FileDiff? {
        items.first { $0.id == selection }?.diff
    }

    /// 選んだファイルを、テキストの差分ではなく画像の比較で見せるか。
    var selectedShowsImage: Bool {
        selectedDiff.map(ImageDiffDisplay.showsImage) ?? false
    }

    /// 画像の比較の読み直しのきっかけ。
    var imageKey: String {
        "\(selection ?? "")\n\(loadCount)"
    }

    /// 画像の比較の、変更前の見出し。
    var imageBeforeLabel: String {
        if let comparison { return comparison.base }
        if commit != nil { return "1 番目の親" }
        return "HEAD"
    }

    /// 画像の比較の、変更後の見出し。
    var imageAfterLabel: String {
        if let comparison { return comparison.target }
        if let commit { return commit }
        return "作業ツリー"
    }

    /// 差分のファイルが 1 つも無いときに出す文言。nil のときは一覧と差分の表示のまま。
    var emptyListText: String? {
        guard items.isEmpty else { return nil }
        if comparison != nil {
            return options.ignoresWhitespace
                ? "空白の違いを除くと、2 つのコミットの間に差分はありません。"
                : "2 つのコミットの間に差分はありません。"
        }
        if commit != nil && options.ignoresWhitespace {
            return "空白の違いを除くと、このコミットに変更はありません。"
        }
        return nil
    }

    /// 選んだファイルにハンクが無いときの文言。空白を無視しているときは、そのことも示す。
    var emptyDiffText: String {
        options.ignoresWhitespace
            ? "表示する変更はありません（空白の違いは無視しています）。"
            : "内容の変更はありません。"
    }

    // MARK: - 差分の文字（コピーと保存）

    /// 表示している差分（すべてのファイル）を unified 形式にした文字。変更の無いファイルは含まない。
    var exportText: String {
        DiffExport.unifiedText(items.compactMap(\.diff))
    }

    /// コピー・保存できる差分があるか。
    var canExport: Bool {
        !isLoading && errorText == nil && !exportText.isEmpty
    }

    /// 保存するときに最初に入れておくファイル名。
    var defaultExportFileName: String {
        let name = (root as NSString).lastPathComponent
        if let comparison {
            return "\(name)-\(LogDisplay.shortRevision(comparison.base))..\(LogDisplay.shortRevision(comparison.target)).diff"
        }
        if let commit { return "\(name)-\(LogDisplay.shortRevision(commit)).diff" }
        return "\(name).diff"
    }

    func copyExportText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(exportText, forType: .string)
    }

    /// - Throws: 書き込めないとき、Foundation のエラーをそのまま投げる。
    func saveExportText(to url: URL) throws {
        try Data(exportText.utf8).write(to: url, options: .atomic)
    }

    /// サブモジュールの差分の、間のコミットの数。
    @MainActor
    func countSubmoduleCommits(_ change: SubmoduleChange) async throws -> SubmoduleCommitCount {
        try await service.submoduleCommitCount(root: root, change: change)
    }

    /// 選んだ画像ファイルの、変更前と変更後を取り出す。
    @MainActor
    func loadImagePair(for file: FileDiff) async throws -> ImageDiffPair {
        let (path, oldPath) = ImageDiffDisplay.sourcePaths(for: file)
        if let comparison {
            return try await imageSource.compare(
                root: root, from: comparison.base, to: comparison.target, path: path, oldPath: oldPath
            )
        }
        if let commit {
            return try await imageSource.commit(root: root, commit: commit, path: path, oldPath: oldPath)
        }
        return try await imageSource.workingTree(root: root, path: path, oldPath: oldPath, against: .head)
    }

    @MainActor
    func load() async {
        loadCount += 1
        let generation = loadCount
        let options = self.options
        isLoading = true
        errorText = nil
        var loaded: [Item] = []
        do {
            let revisionDiffs: [FileDiff]?
            if let comparison {
                revisionDiffs = try await service.compareDiff(
                    root: root, base: comparison.base, target: comparison.target, options: options
                )
            } else if let commit {
                revisionDiffs = try await service.commitDiff(root: root, commit: commit, options: options)
            } else {
                revisionDiffs = nil
            }
            if let revisionDiffs {
                // 読み込み中に切り替えが変わっていたら、古い結果で上書きしない。
                guard generation == loadCount else { return }
                loaded = revisionDiffs.map { Item(id: $0.path, diff: $0) }
                items = loaded
                if selection == nil || !loaded.contains(where: { $0.id == selection }) { selection = loaded.first?.id }
                isLoading = false
                return
            }
            // どのファイルが未追跡かを先に調べる（未追跡は git の差分に出ないため、直接読んで見せる）。
            let snapshot = try await StatusService(runner: service.runner).snapshot(root: root)
            for path in relativePaths {
                if snapshot.badge(forRelativePath: path) == .untracked {
                    loaded.append(Item(id: path, diff: try await service.untrackedDiff(root: root, path: path)))
                } else {
                    let diffs = try await service.diffAgainstHead(root: root, path: path, options: options)
                    if diffs.isEmpty {
                        loaded.append(Item(id: path, diff: FileDiff(oldPath: path, newPath: path, kind: .modified)))
                    } else {
                        loaded.append(contentsOf: diffs.map { Item(id: $0.path, diff: $0) })
                    }
                }
            }
        } catch let error as GitError {
            guard generation == loadCount else { return }
            errorText = error.stderr.isEmpty ? "git の実行に失敗しました（終了コード \(error.exitCode)）。" : error.stderr
        } catch {
            guard generation == loadCount else { return }
            errorText = String(describing: error)
        }
        guard generation == loadCount else { return }
        items = loaded
        if selection == nil || !loaded.contains(where: { $0.id == selection }) { selection = loaded.first?.id }
        isLoading = false
    }
}

struct DiffWindowView: View {
    @Bindable var model: DiffWindowModel

    var body: some View {
        VStack(spacing: 0) {
            DiffHeaderBar(path: model.selection, mode: $model.mode)
            Divider()
            DiffOptionsBar(
                options: $model.options, showsWhitespace: $model.showsWhitespace, canExport: model.canExport,
                onCopy: { model.copyExportText() }, onSave: { saveExportText() }
            )
            Divider()
            if let errorText = model.errorText {
                ErrorTextView(text: errorText)
            } else if model.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let emptyListText = model.emptyListText {
                Text(emptyListText)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("diff-empty-list")
            } else {
                HStack(spacing: 0) {
                    if model.items.count > 1 {
                        List(model.items, selection: $model.selection) { item in
                            Text(item.id)
                                .font(Theme.monospaced)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .accessibilityIdentifier("diff-file-\(item.id)")
                        }
                        .frame(width: 260)
                        Divider()
                    }
                    if model.selectedShowsImage, let file = model.selectedDiff {
                        ImageDiffLoaderView(
                            key: model.imageKey,
                            beforeLabel: model.imageBeforeLabel, afterLabel: model.imageAfterLabel,
                            load: { try await model.loadImagePair(for: file) }
                        )
                    } else {
                        DiffContentView(
                            file: model.selectedDiff, mode: model.mode, emptyText: model.emptyDiffText,
                            showsWhitespace: model.showsWhitespace,
                            countSubmoduleCommits: { try await model.countSubmoduleCommits($0) }
                        )
                    }
                }
            }
        }
        // 最初の読み込みと、空白の扱い・文脈の行数を変えたときの読み直し。
        .task(id: model.options) { await model.load() }
    }

    /// 保存先を選んで、差分の文字を書く。
    private func saveExportText() {
        let panel = NSSavePanel() // PanelChooser に置き換え対象
        panel.title = "差分を保存"
        panel.message = "表示している差分を unified 形式で保存します。"
        panel.nameFieldStringValue = model.defaultExportFileName
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.saveExportText(to: url)
            Log.host.notice("diff saved to file")
        } catch {
            HistoryAlerts.showError(title: "差分を保存できませんでした", text: String(describing: error))
        }
    }
}

/// git の出力などを、選択・コピーできる形でそのまま見せる。
struct ErrorTextView: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(Theme.monospaced)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
