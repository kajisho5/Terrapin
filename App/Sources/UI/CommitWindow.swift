import AppKit
import Observation
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// Commit 画面の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class CommitWindowModel {
    struct FileItem: Identifiable, Equatable {
        let id: String              // リポジトリの最上位からの相対パス
        let state: BadgeState
        let isDirectory: Bool
        let originalPath: String?   // リネーム前の名前
        var isChecked: Bool
        var count: LineCount?

        var directory: String {
            guard let slash = id.lastIndex(of: "/") else { return "" }
            return String(id[...slash])
        }

        var name: String {
            guard let slash = id.lastIndex(of: "/") else { return id }
            return String(id[id.index(after: slash)...])
        }
    }

    private(set) var files: [FileItem] = []
    private(set) var branch: String?
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var diff: FileDiff?
    private(set) var recentMessages: [String] = []
    private(set) var selection: String?
    private(set) var amend = false
    var message = ""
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
    var checkedCount: Int { files.filter(\.isChecked).count }

    var visibleFiles: [FileItem] {
        let keyword = filter.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return files }
        return files.filter { $0.id.localizedCaseInsensitiveContains(keyword) }
    }

    var canCommit: Bool {
        !isWorking && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (checkedCount > 0 || amend)
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        do {
            let status = try await runner.run(StatusService.statusArguments, in: root, readOnly: true)
            let report = try StatusParser.parse(status.stdout)
            var counts: [String: LineCount] = [:]
            // 最初のコミットの前は比べる相手（HEAD）が無いので、増減行数は出さない。
            if try await operations.lastCommitMessage() != nil {
                let numstat = try await runner.run(NumstatParser.argumentsAgainstHead, in: root, readOnly: true)
                counts = try NumstatParser.parse(numstat.stdout)
            }
            let previous = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0.isChecked) })
            branch = report.branch
            files = report.entries.filter { $0.state != .ignored }.map { entry in
                // 追跡中の変更は最初からチェックを入れ、未追跡と競合は利用者に選んでもらう。
                let initial = entry.state == .modified || entry.state == .added
                return FileItem(
                    id: entry.path, state: entry.state, isDirectory: entry.isDirectory, originalPath: entry.originalPath,
                    isChecked: previous[entry.path] ?? initial, count: counts[entry.path]
                )
            }
            recentMessages = try await operations.recentMessages(limit: 15)
        } catch {
            errorText = Self.describe(error)
        }
        isLoading = false
        if selection == nil || !files.contains(where: { $0.id == selection }) {
            await select(files.first?.id)
        } else {
            await select(selection)
        }
    }

    @MainActor
    func select(_ path: String?) async {
        selection = path
        diffGeneration += 1
        let generation = diffGeneration
        guard let path, let item = files.first(where: { $0.id == path }) else {
            diff = nil
            return
        }
        let service = DiffService(runner: runner)
        do {
            let loaded: FileDiff?
            if item.state == .untracked {
                // 未追跡のフォルダは中身を 1 つの差分として見せられないので、表示なしにする。
                loaded = item.isDirectory ? nil : try await service.untrackedDiff(root: root, path: path)
            } else {
                loaded = try await service.diffAgainstHead(root: root, path: path).first
            }
            // 読み込み中に別のファイルが選ばれていたら、古い結果で上書きしない。
            if generation == diffGeneration { diff = loaded }
        } catch {
            if generation == diffGeneration {
                diff = nil
                errorText = Self.describe(error)
            }
        }
    }

    // MARK: - 操作

    func setChecked(_ path: String, _ value: Bool) {
        guard let index = files.firstIndex(where: { $0.id == path }) else { return }
        files[index].isChecked = value
    }

    func toggleSelected() {
        guard let selection, let index = files.firstIndex(where: { $0.id == selection }) else { return }
        files[index].isChecked.toggle()
    }

    @MainActor
    func setAmend(_ value: Bool) async {
        amend = value
        guard value, message.isEmpty else { return }
        do {
            if let last = try await operations.lastCommitMessage() { message = last }
        } catch {
            errorText = Self.describe(error)
        }
    }

    /// - Returns: コミットできたら true。
    @MainActor
    func commit() async -> Bool {
        guard canCommit else { return false }
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        // リネームは元の名前も渡さないと、削除側がコミットに入らない。
        var paths: [String] = []
        for item in files where item.isChecked {
            paths.append(item.id)
            if let original = item.originalPath { paths.append(original) }
        }
        let operations = self.operations
        let text = message
        let amendFlag = amend
        do {
            _ = try await queue.write(root: root) {
                try await operations.commit(message: text, paths: paths, amend: amendFlag)
            }
            return true
        } catch {
            errorText = Self.describe(error)
            return false
        }
    }

    /// 選んだファイルの変更を捨てる。取り消せないので、呼ぶ前に確認を出すこと。
    @MainActor
    func revert(_ path: String) async {
        isWorking = true
        errorText = nil
        let operations = self.operations
        do {
            try await queue.write(root: root) { try await operations.revert(paths: [path]) }
        } catch {
            errorText = Self.describe(error)
        }
        isWorking = false
        await load()
    }

    static func describe(_ error: Error) -> String {
        if let git = error as? GitError {
            return git.stderr.isEmpty ? "git の実行に失敗しました（終了コード \(git.exitCode)）。" : git.stderr
        }
        return String(describing: error)
    }
}

struct CommitWindowView: View {
    @Bindable var model: CommitWindowModel
    let onClose: () -> Void
    /// コミットのあとに Push 画面を開く。
    let onPush: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            CommitTopBar(model: model)
            Divider()
            HSplitView {
                CommitFileList(model: model)
                    .frame(minWidth: 260, idealWidth: 372, maxWidth: 560)
                CommitDiffPane(model: model)
                    .frame(minWidth: 320, maxWidth: .infinity)
            }
            Divider()
            CommitBottomBar(model: model, onCommit: { commit(thenPush: false) }, onCommitAndPush: { commit(thenPush: true) })
        }
        .task { await model.load() }
    }

    private func commit(thenPush: Bool) {
        Task {
            guard await model.commit() else { return }
            onClose()
            if thenPush { onPush() }
        }
    }
}

private struct CommitTopBar: View {
    @Bindable var model: CommitWindowModel

    var body: some View {
        HStack(spacing: 10) {
            BranchPill(name: model.branch)
            Text("\(model.checkedCount) / \(model.files.count) ファイルを選択")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Toggle("Amend last commit", isOn: Binding(
                get: { model.amend },
                set: { value in Task { await model.setAmend(value) } }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            Menu("最近のメッセージ") {
                if model.recentMessages.isEmpty {
                    Text("まだありません")
                }
                ForEach(Array(model.recentMessages.enumerated()), id: \.offset) { _, text in
                    Button(Self.firstLine(text)) { model.message = text }
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }

    private static func firstLine(_ text: String) -> String {
        let line = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? text
        return line.count > 60 ? String(line.prefix(60)) + "…" : line
    }
}

struct BranchPill: View {
    let name: String?

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 11, weight: .semibold))
            Text(name ?? "(detached HEAD)")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.separator, lineWidth: 1))
    }
}

private struct CommitFileList: View {
    @Bindable var model: CommitWindowModel

    var body: some View {
        VStack(spacing: 0) {
            TextField("ファイルを絞り込み", text: $model.filter)
                .textFieldStyle(.roundedBorder)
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
                        CommitFileRow(item: item) { model.setChecked(item.id, $0) }
                            .contextMenu { rowMenu(for: item) }
                    }
                }
                .listStyle(.plain)
                .onKeyPress(.space) {
                    model.toggleSelected()
                    return .handled
                }
            }
        }
        .background(Theme.panel)
    }

    @ViewBuilder
    private func rowMenu(for item: CommitWindowModel.FileItem) -> some View {
        if item.state != .untracked {
            Button("Revert...") { confirmRevert(item) }
            Divider()
        }
        Button("Finder で表示") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.root).appendingPathComponent(item.id)])
        }
        Button("パスをコピー") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.id, forType: .string)
        }
    }

    private func confirmRevert(_ item: CommitWindowModel.FileItem) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "「\(item.name)」の変更を捨てますか？"
        alert.informativeText = "コミットされていない変更が失われます。この操作は取り消せません。"
        alert.addButton(withTitle: "変更を捨てる")
        alert.addButton(withTitle: "キャンセル")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await model.revert(item.id) }
    }
}

private struct CommitFileRow: View {
    let item: CommitWindowModel.FileItem
    let onCheck: (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { item.isChecked }, set: onCheck))
                .toggleStyle(.checkbox)
                .labelsHidden()
            BadgeIcon(state: item.state)
            (Text(item.directory).foregroundColor(.secondary) + Text(item.name + (item.isDirectory ? "/" : "")))
                .font(Theme.monospaced)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(item.id)
            Spacer(minLength: 6)
            if let count = item.count {
                Text("+\(count.added)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.addedText)
                Text("−\(count.deleted)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.removedText)
            }
        }
        .frame(height: 22)
    }
}

private struct CommitDiffPane: View {
    @Bindable var model: CommitWindowModel

    var body: some View {
        VStack(spacing: 0) {
            DiffHeaderBar(path: model.selection, mode: $model.mode)
            Divider()
            DiffContentView(file: model.diff, mode: model.mode)
        }
    }
}

private struct CommitBottomBar: View {
    @Bindable var model: CommitWindowModel
    let onCommit: () -> Void
    let onCommitAndPush: () -> Void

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
            HStack(alignment: .bottom, spacing: 14) {
                MessageEditor(text: $model.message)
                VStack(spacing: 8) {
                    Button(action: onCommit) {
                        ButtonLabel(title: "Commit", shortcut: "⌘↩")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityIdentifier("commit-button")
                    Button(action: onCommitAndPush) {
                        ButtonLabel(title: "Commit & Push", shortcut: "⇧⌘↩")
                    }
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .accessibilityIdentifier("commit-push-button")
                }
                .controlSize(.large)
                .frame(width: 190)
                .disabled(!model.canCommit)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.panel)
    }
}

private struct ButtonLabel: View {
    let title: String
    let shortcut: String

    var body: some View {
        HStack {
            Text(title).fontWeight(.semibold)
            Spacer()
            Text(shortcut).font(.system(size: 11)).opacity(0.75)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct MessageEditor: View {
    @Binding var text: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(6)
                .accessibilityIdentifier("commit-message")
            if text.isEmpty {
                Text("コミットメッセージ")
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 104)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.separator, lineWidth: 1))
    }
}
