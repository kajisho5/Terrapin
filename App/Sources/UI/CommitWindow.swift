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
    /// 一部のハンクだけを選んだファイル（パス → 選んだハンク）。全部選んだ・何も選んでいないファイルは入らない。
    private(set) var hunkChoices: [String: HunkSelection] = [:]
    /// 画面を開いたときの start-commit フックが「止める」で失敗した（または登録を読めない）理由。
    /// あるあいだはコミットできない。
    private(set) var hookBlockText: String?
    var message = ""
    var filter = ""
    var mode: DiffMode = .unified

    // コミットのオプション（「詳細」）。
    var showsDetails = false
    var signOff = false
    var sign = false
    /// 署名の鍵。空欄なら git の設定（user.signingKey）に従う。
    var signingKey = ""
    var overridesAuthor = false
    /// 「名前 <メール>」。
    var authorText = ""
    var overridesAuthorDate = false
    var authorDate = Date()
    var allowEmpty = false
    var noVerify = false

    let root: String
    private let runner: GitRunner
    private let operations: RepositoryOperations
    private let queue: RepositoryQueue
    /// コミットの前後に実行するクライアント側フック（設定の「フック」タブで登録したもの）。
    private let hooks: ClientHookGate
    /// 右の差分を読み込んだ回数。画像の比較を読み直すきっかけにも使う。
    private(set) var diffGeneration = 0
    private var startCommitDone = false

    init(root: String, runner: GitRunner, queue: RepositoryQueue, hookStorePath: String = ClientHookGate.defaultStorePath) {
        self.root = root
        self.runner = runner
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.queue = queue
        // フックは git と同じ環境（ログインシェルから引き継いだ PATH など）で動かす。
        self.hooks = ClientHookGate(storePath: hookStorePath, environment: runner.baseEnvironment)
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var checkedCount: Int { files.filter(\.isChecked).count }

    var visibleFiles: [FileItem] {
        let keyword = filter.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return files }
        return files.filter { $0.id.localizedCaseInsensitiveContains(keyword) }
    }

    var canCommit: Bool {
        !isWorking && hookBlockText == nil && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (checkedCount > 0 || amend || allowEmpty)
    }

    /// 「詳細」の指定を `CommitOptions` にしたもの。形の確かめはコミットのときに TerrapinCore が行う。
    var commitOptions: CommitOptions {
        let key = signingKey.trimmingCharacters(in: .whitespaces)
        return CommitOptions(
            signOff: signOff, sign: sign, signingKey: sign && !key.isEmpty ? key : nil,
            author: overridesAuthor ? authorText : nil, authorDate: overridesAuthorDate ? authorDate : nil,
            allowEmpty: allowEmpty, noVerify: noVerify
        )
    }

    /// 「詳細」で何か指定しているか（畳んでいても分かるように見出しに出す）。
    var hasCustomOptions: Bool { commitOptions != CommitOptions() }

    // MARK: - ハンク

    /// いま右に出ている差分で、ハンクごとのチェックを出せるか。
    /// 中身の変更だけ（リネーム・バイナリ・新規・削除・競合・読めない文字を含むものは、ファイル単位のみ）。
    var canSelectHunks: Bool {
        guard let diff, let selection, let item = files.first(where: { $0.id == selection }) else { return false }
        return item.state == .modified && item.originalPath == nil && diff.path == selection
            && HunkPatch.allowsHunkSelection(diff)
    }

    /// 右に、テキストの差分の代わりに画像の比較を出すか。ハンクを選べる差分では出さない（選ぶ流れを変えないため）。
    var showsImageDiff: Bool {
        guard let diff, !canSelectHunks else { return false }
        return ImageDiffDisplay.showsImage(for: diff)
    }

    /// 右に出ている画像ファイルの、HEAD と作業ツリーの内容を取り出す。
    @MainActor
    func loadImagePair(for file: FileDiff) async throws -> ImageDiffPair {
        let (path, oldPath) = ImageDiffDisplay.sourcePaths(for: file)
        return try await ImageDiffSource(runner: runner).workingTree(root: root, path: path, oldPath: oldPath, against: .head)
    }

    /// 右に出ている差分のハンクを含めるか。
    func isHunkIncluded(_ index: Int) -> Bool {
        guard let selection, let item = files.first(where: { $0.id == selection }), item.isChecked else { return false }
        guard let choice = hunkChoices[selection] else { return true }
        return choice.hunks.contains(index)
    }

    /// 右に出ている差分のハンクを含める／外す。全部そろえばファイル単位のチェックに戻す。
    func setHunk(_ index: Int, included: Bool) {
        guard canSelectHunks, let diff, let selection,
              let fileIndex = files.firstIndex(where: { $0.id == selection }), diff.hunks.indices.contains(index) else { return }
        let all = Set(diff.hunks.indices)
        var current: Set<Int>
        if !files[fileIndex].isChecked {
            current = []
        } else if let choice = hunkChoices[selection] {
            current = choice.hunks
        } else {
            current = all
        }
        if included { current.insert(index) } else { current.remove(index) }
        if current.isEmpty {
            files[fileIndex].isChecked = false
            hunkChoices[selection] = nil
        } else if current == all {
            files[fileIndex].isChecked = true
            hunkChoices[selection] = nil
        } else {
            files[fileIndex].isChecked = true
            hunkChoices[selection] = HunkSelection(diff: diff, hunks: current)
        }
    }

    /// 一部のハンクだけを選んだファイルの「選んだ数 / 全体」。それ以外は nil。
    func hunkSummary(_ path: String) -> (selected: Int, total: Int)? {
        guard let choice = hunkChoices[path] else { return nil }
        return (choice.hunks.count, choice.diff.hunks.count)
    }

    // MARK: - 読み込み

    /// 画面を開いたとき: 一覧を読み、そのあと start-commit フックを 1 度だけ実行する。
    @MainActor
    func open() async {
        await load()
        guard !startCommitDone else { return }
        startCommitDone = true
        await runStartCommitHooks()
    }

    /// start-commit: 対象ファイルは最初にチェックが入っているもの、メッセージは入力欄の内容。
    @MainActor
    private func runStartCommitHooks() async {
        let hooks = self.hooks
        let root = self.root
        let checked = files.filter(\.isChecked).map(\.id)
        let text = message
        do {
            let report = try await hooks.run(.startCommit, repositoryRoot: root, files: checked, message: text)
            if let summary = report.failureSummary {
                errorText = Self.joined(errorText, "フックが失敗しました（コミットはできます）。\n" + summary)
            }
        } catch {
            hookBlockText = Self.describe(error)
        }
    }

    private static func joined(_ first: String?, _ second: String) -> String {
        guard let first, !first.isEmpty else { return second }
        return first + "\n\n" + second
    }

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
            let present = Set(files.map(\.id))
            hunkChoices = hunkChoices.filter { present.contains($0.key) }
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
            guard generation == diffGeneration else { return }
            diff = loaded
            // ハンクを選んだあとで中身が変わっていたら、選んだ添字はもう同じハンクを指さない。
            // 意図より多くコミットしないよう、ファイルをコミットの対象から外して選び直してもらう。
            if let choice = hunkChoices[path], choice.diff != loaded {
                setChecked(path, false)
                errorText = "「\(path)」の内容が変わったため、ハンクの選択を解除し、コミットの対象から外しました。選び直してください。"
            }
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
        hunkChoices[path] = nil
    }

    func toggleSelected() {
        guard let selection, let index = files.firstIndex(where: { $0.id == selection }) else { return }
        files[index].isChecked.toggle()
        hunkChoices[selection] = nil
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
        var selections: [HunkSelection] = []
        for item in files where item.isChecked {
            if let choice = hunkChoices[item.id] {
                selections.append(choice)
                continue
            }
            paths.append(item.id)
            if let original = item.originalPath { paths.append(original) }
        }
        let operations = self.operations
        let text = message
        let amendFlag = amend
        let options = commitOptions
        let wholePaths = paths
        let hunkSelections = selections
        let hooks = self.hooks
        let root = self.root
        let hookFiles = wholePaths + hunkSelections.map(\.diff.path)
        // フックが「止める」ほどではない失敗をしたときの知らせ。あればコミット後も画面を閉じずに見せる。
        var notices: [String] = []
        do {
            let report = try await hooks.run(.preCommit, repositoryRoot: root, files: hookFiles, message: text)
            if let summary = report.failureSummary { notices.append(summary) }
        } catch {
            // 「止める」フックの失敗、または登録を読めない: コミットしない。
            errorText = Self.describe(error)
            return false
        }
        do {
            if !hunkSelections.isEmpty {
                // 一部のハンクだけを選んだファイルがある: 索引を整えて（stageHunks）から、索引をそのままコミットする（commitStaged）。
                _ = try await queue.write(root: root) {
                    try await operations.commitSelectingHunks(
                        message: text, wholePaths: wholePaths, selections: hunkSelections, amend: amendFlag, options: options
                    )
                }
            } else if options == CommitOptions() {
                _ = try await queue.write(root: root) {
                    try await operations.commit(message: text, paths: wholePaths, amend: amendFlag)
                }
            } else {
                _ = try await queue.write(root: root) {
                    try await operations.commit(message: text, paths: wholePaths, amend: amendFlag, options: options)
                }
            }
            hunkChoices = [:]
        } catch {
            errorText = Self.joined(notices.isEmpty ? nil : notices.joined(separator: "\n\n"), Self.describe(error))
            return false
        }
        do {
            let report = try await hooks.run(.postCommit, repositoryRoot: root, files: hookFiles, message: text)
            if let summary = report.failureSummary { notices.append(summary) }
        } catch {
            notices.append(Self.describe(error))
        }
        if notices.isEmpty { return true }
        // コミットは済んでいる。同じ内容を二重にコミットしないよう入力を空にし、一覧を読み直してから知らせる。
        message = ""
        amend = false
        await load()
        let notice = "コミットしました。ただし、次のフックが失敗したため、画面を閉じずにいます。\n" + notices.joined(separator: "\n\n")
        errorText = errorText.map { notice + "\n\n" + $0 } ?? notice
        return false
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
        if let hook = error as? ClientHookGateError { return hook.message }
        if let extras = error as? CommitExtrasError { return extras.message }
        if let hunk = error as? HunkCommitError { return hunk.message }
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
        .task { await model.open() }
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
                        CommitFileRow(item: item, hunkSummary: model.hunkSummary(item.id)) { model.setChecked(item.id, $0) }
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
    /// 一部のハンクだけを選んでいるときの「選んだ数 / 全体」。
    let hunkSummary: (selected: Int, total: Int)?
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
            if let hunkSummary {
                Text("\(hunkSummary.selected)/\(hunkSummary.total) ハンク")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help("一部のハンクだけをコミットします")
                    .accessibilityIdentifier("commit-hunk-summary")
            }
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
            if model.showsImageDiff, let file = model.diff {
                ImageDiffLoaderView(
                    key: "\(file.path)\n\(model.diffGeneration)", beforeLabel: "HEAD", afterLabel: "作業ツリー",
                    load: { try await model.loadImagePair(for: file) }
                )
            } else {
                DiffContentView(
                    file: model.diff, mode: model.mode,
                    hunkChecks: model.canSelectHunks
                        ? DiffHunkChecks(
                            isIncluded: { model.isHunkIncluded($0) },
                            setIncluded: { model.setHunk($0, included: $1) }
                        )
                        : nil
                )
            }
        }
    }
}

private struct CommitBottomBar: View {
    @Bindable var model: CommitWindowModel
    let onCommit: () -> Void
    let onCommitAndPush: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let blocked = model.hookBlockText {
                ScrollView {
                    Text(blocked)
                        .font(Theme.monospaced)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 72)
            }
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
            CommitOptionsSection(model: model)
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
