import AppKit
import Observation
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 状態の一覧画面（Check for modifications）の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class StatusWindowModel {
    private(set) var files: [StatusOverview.File] = []
    private(set) var branch: String?
    private(set) var upstream: String?
    private(set) var aheadBehind: HistoryOperations.AheadBehind?
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var diff: FileDiff?
    private(set) var selection: String?
    var showUntracked = true
    var showIgnored = false
    var filter = ""
    var mode: DiffMode = .unified

    let root: String
    private let runner: GitRunner
    private let operations: RepositoryOperations
    private let queue: RepositoryQueue
    private var diffGeneration = 0

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.runner = runner
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var visibleFiles: [StatusOverview.File] {
        let keyword = filter.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return files }
        return files.filter { $0.path.localizedCaseInsensitiveContains(keyword) }
    }

    var selectedFile: StatusOverview.File? {
        guard let selection else { return nil }
        return files.first { $0.path == selection }
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        let service = StatusOverviewService(runner: runner)
        do {
            let overview = try await service.load(root: root, includeUntracked: showUntracked, includeIgnored: showIgnored)
            files = overview.files
            branch = overview.branch
            upstream = overview.upstream
            aheadBehind = overview.aheadBehind
        } catch {
            errorText = CommitWindowModel.describe(error)
        }
        isLoading = false
        if selection == nil || !files.contains(where: { $0.path == selection }) {
            await select(files.first?.path)
        } else {
            await select(selection)
        }
    }

    @MainActor
    func setShowUntracked(_ value: Bool) async {
        showUntracked = value
        await load()
    }

    @MainActor
    func setShowIgnored(_ value: Bool) async {
        showIgnored = value
        await load()
    }

    @MainActor
    func select(_ path: String?) async {
        selection = path
        diffGeneration += 1
        let generation = diffGeneration
        guard let path, let item = files.first(where: { $0.path == path }) else {
            diff = nil
            return
        }
        let service = DiffService(runner: runner)
        do {
            let loaded: FileDiff?
            switch item.kind {
            case .untracked, .ignored:
                // フォルダは中身を 1 つの差分として見せられないので、表示なしにする。
                loaded = item.isDirectory ? nil : try await service.untrackedDiff(root: root, path: path)
            default:
                loaded = try await service.diffAgainstHead(root: root, path: path).first
            }
            // 読み込み中に別のファイルが選ばれていたら、古い結果で上書きしない。
            if generation == diffGeneration { diff = loaded }
        } catch {
            if generation == diffGeneration {
                diff = nil
                errorText = CommitWindowModel.describe(error)
            }
        }
    }

    // MARK: - 操作

    /// 選んだファイルの変更を捨てる。取り消せないので、呼ぶ前に確認を出すこと。
    @MainActor
    func revert(_ path: String) async {
        isWorking = true
        errorText = nil
        let operations = self.operations
        do {
            try await queue.write(root: root) { try await operations.revert(paths: [path]) }
        } catch {
            errorText = CommitWindowModel.describe(error)
        }
        isWorking = false
        await load()
    }

    /// 未追跡のファイルをステージする。
    @MainActor
    func add(_ path: String) async {
        isWorking = true
        errorText = nil
        let operations = self.operations
        do {
            try await queue.write(root: root) { try await operations.add(paths: [path]) }
        } catch {
            errorText = CommitWindowModel.describe(error)
        }
        isWorking = false
        await load()
    }

    /// 未追跡・無視のファイルやフォルダをゴミ箱に入れる（Cleanup の窓と同じ `FileManager.trashItem`）。
    /// 呼ぶ前に確認を出すこと。
    @MainActor
    func moveToTrash(_ path: String) async {
        isWorking = true
        errorText = nil
        let url = URL(fileURLWithPath: (root as NSString).appendingPathComponent(path))
        do {
            try await queue.write(root: root) {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
        } catch {
            errorText = tr("ゴミ箱に入れられなかったもの:\n") + url.lastPathComponent + ": " + error.localizedDescription
        }
        isWorking = false
        await load()
    }
}

struct StatusWindowView: View {
    @Bindable var model: StatusWindowModel
    /// Commit 画面を開く。
    let onCommit: () -> Void
    /// 1 ファイルの差分画面を開く（リポジトリの最上位からの相対パス）。
    let onDiff: (String) -> Void
    /// .gitignore に追加する画面を開く（リポジトリの最上位からの相対パス）。
    let onIgnore: (String) -> Void
    /// 「Git から削除」の画面を開く（リポジトリの最上位からの相対パス）。
    let onRemove: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            StatusTopBar(model: model)
            Divider()
            HSplitView {
                StatusFileList(model: model, onDiff: onDiff, onIgnore: onIgnore, onRemove: onRemove)
                    .frame(minWidth: 300, idealWidth: 420, maxWidth: 620)
                StatusDiffPane(model: model)
                    .frame(minWidth: 300, maxWidth: .infinity)
            }
            Divider()
            StatusBottomBar(model: model, onCommit: onCommit)
        }
        .task { await model.load() }
    }
}

private struct StatusTopBar: View {
    @Bindable var model: StatusWindowModel

    var body: some View {
        HStack(spacing: 10) {
            BranchPill(name: model.branch)
            UpstreamDifference(upstream: model.upstream, counts: model.aheadBehind)
            Spacer(minLength: 8)
            Toggle("未追跡を表示", isOn: Binding(
                get: { model.showUntracked },
                set: { value in Task { await model.setShowUntracked(value) } }
            ))
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("status-show-untracked")
            Toggle("無視ファイルも表示", isOn: Binding(
                get: { model.showIgnored },
                set: { value in Task { await model.setShowIgnored(value) } }
            ))
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("status-show-ignored")
            Button {
                Task { await model.load() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("更新")
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.isLoading || model.isWorking)
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }
}

/// 上流との差（↑N ↓M）。
private struct UpstreamDifference: View {
    let upstream: String?
    let counts: HistoryOperations.AheadBehind?

    var body: some View {
        if let upstream, let counts {
            HStack(spacing: 6) {
                Text("↑\(counts.ahead)")
                    .accessibilityIdentifier("status-ahead")
                Text("↓\(counts.behind)")
                    .accessibilityIdentifier("status-behind")
                Text(upstream)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("status-upstream")
            }
            .font(.system(size: 11, design: .monospaced))
            .help(tr("↑ は \(upstream) へまだ送っていないコミット、↓ は取り込んでいないコミットの数です（最後に Fetch した時点）。"))
        } else {
            Text("上流なし")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

private struct StatusFileList: View {
    @Bindable var model: StatusWindowModel
    let onDiff: (String) -> Void
    let onIgnore: (String) -> Void
    let onRemove: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            TextField("ファイルを絞り込み", text: $model.filter)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("status-filter")
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            if model.isLoading && model.files.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.files.isEmpty {
                Text("変更はありません。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: Binding(
                    get: { model.selection },
                    set: { path in Task { await model.select(path) } }
                )) {
                    ForEach(model.visibleFiles) { item in
                        StatusFileRow(item: item)
                            .contextMenu { rowMenu(for: item) }
                    }
                }
                .listStyle(.plain)
            }
        }
        .background(Theme.panel)
    }

    @ViewBuilder
    private func rowMenu(for item: StatusOverview.File) -> some View {
        if !item.isDirectory {
            Button("Diff") { onDiff(item.id) }
        }
        if item.kind != .untracked && item.kind != .ignored {
            Button("Revert...") { confirmRevert(item) }
        }
        if item.kind == .untracked {
            Button("Add") { Task { await model.add(item.id) } }
            Button(".gitignore に追加...") { onIgnore(item.id) }
        }
        if Self.canRemoveFromGit(item) {
            Divider()
            Button("Git から削除...") { onRemove(item.id) }
                .accessibilityIdentifier("status-menu-remove")
        }
        if item.kind == .untracked || item.kind == .ignored {
            Divider()
            Button("ゴミ箱に入れる...") { confirmTrash(item) }
                .accessibilityIdentifier("status-menu-trash")
        }
        Divider()
        Button("Finder で表示") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.root).appendingPathComponent(item.id)])
        }
        Button("パスをコピー") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.id, forType: .string)
        }
    }

    private func confirmRevert(_ item: StatusOverview.File) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("「\(StatusPathText.name(of: item.id))」の変更を捨てますか？")
        alert.informativeText = tr("コミットされていない変更が失われます。この操作は取り消せません。")
        alert.addButton(withTitle: tr("変更を捨てる"))
        alert.addButton(withTitle: tr("キャンセル"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await model.revert(item.id) }
    }

    /// 「Git から削除」を出す行か。競合中のものは競合の解決の窓で扱う。未追跡・無視のものは Git が知らないので
    /// ゴミ箱に入れる。索引からもう消してある行（索引側が D）は、もう一度 `git rm` しても失敗するだけなので出さない。
    static func canRemoveFromGit(_ item: StatusOverview.File) -> Bool {
        switch item.kind {
        case .conflicted, .untracked, .ignored: return false
        case .modified, .added, .deleted, .renamed: return item.xy.first != "D"
        }
    }

    private func confirmTrash(_ item: StatusOverview.File) {
        let ok = DailyAlert.confirm(
            title: tr("「\(StatusPathText.name(of: item.id))」をゴミ箱に入れますか？"),
            message: tr("ゴミ箱から元に戻せます。"),
            actionTitle: tr("ゴミ箱に入れる"),
            isDestructive: false
        )
        guard ok else { return }
        Task { await model.moveToTrash(item.id) }
    }
}

/// パスをフォルダ部分と名前に分ける。
private enum StatusPathText {
    static func directory(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[...slash])
    }

    static func name(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }
}

private struct StatusFileRow: View {
    let item: StatusOverview.File

    var body: some View {
        HStack(spacing: 8) {
            BadgeIcon(state: item.state)
            pathText
                .font(Theme.monospaced)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(helpText)
                .accessibilityIdentifier("status-path-\(item.path)")
            Spacer(minLength: 6)
            StatusCountText(count: item.count)
            Text(item.kind.rawValue)
                .font(.system(size: 11))
                .foregroundStyle(Theme.badgeColor(item.state))
                .frame(width: 76, alignment: .leading)
                .accessibilityIdentifier("status-kind-\(item.path)")
        }
        .frame(height: 22)
    }

    private var pathText: Text {
        let directory = StatusPathText.directory(of: item.path)
        let name = StatusPathText.name(of: item.path) + (item.isDirectory ? "/" : "")
        return Text(directory).foregroundColor(.secondary) + Text(name)
    }

    private var helpText: String {
        if let original = item.originalPath { return "\(original) → \(item.path)" }
        return item.path
    }
}

private struct StatusCountText: View {
    let count: LineCount?

    var body: some View {
        if let count {
            HStack(spacing: 4) {
                Text("+\(count.added)")
                    .foregroundStyle(Theme.addedText)
                Text("−\(count.deleted)")
                    .foregroundStyle(Theme.removedText)
            }
            .font(.system(size: 11, design: .monospaced))
        }
    }
}

private struct StatusDiffPane: View {
    @Bindable var model: StatusWindowModel

    var body: some View {
        VStack(spacing: 0) {
            DiffHeaderBar(path: model.selection, mode: $model.mode)
            Divider()
            DiffContentView(file: model.diff, mode: model.mode)
        }
    }
}

private struct StatusBottomBar: View {
    @Bindable var model: StatusWindowModel
    let onCommit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let errorText = model.errorText {
                ScrollView {
                    Text(errorText)
                        .font(Theme.monospaced)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 72)
            }
            HStack(spacing: 10) {
                Text(tr("\(model.visibleFiles.count) / \(model.files.count) ファイル"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("status-file-count")
                if model.isWorking {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button("Commit...") { onCommit() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}
