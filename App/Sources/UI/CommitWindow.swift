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

    // メッセージの入力補助（ひな形・課題番号・書式チェック）。中身は Commit/CommitMessageAssist.swift。
    /// `commit.template` の中身。設定が無ければ nil。
    private(set) var template: String?
    /// 入力欄の文面がひな形から書き始めたものか。コミットのときにコメント行を消すかどうかに使う。
    var messageFromTemplate = false
    /// コメント行の後始末に関わる git 設定。
    private(set) var cleanupSettings = CommitMessageCleanup.Settings()
    /// 課題管理システムとの連携設定。設定が無いリポジトリでは nil。
    private(set) var bugtraq: BugtraqConfig?
    /// 課題番号の入力欄。
    var issueText = ""
    /// 入力欄のカーソルの位置（UTF-16 単位）。行と桁の表示に使う。
    var cursorOffset = 0
    /// Amend にしたときに入れた直前のメッセージ。手を加えずに Amend をやめたら、ひな形に戻すために覚えておく。
    var amendLoadedMessage: String?

    // 画面が覚えておくもの（書きかけのメッセージ・既定でチェックを付けないファイル・コミット後の扱い）。
    /// 「コミットの対象から外す」の印を付けたファイル。既定でチェックを付けない（変更は残る）。
    private(set) var excludedPaths: Set<String> = []
    /// コミットしたあとに画面を閉じるか、開いたままにするか。既定は閉じる（今までどおり）。
    private(set) var afterCommit: CommitAfterAction = .close
    /// 画面を開いたままにしたときの「コミットしました」などの知らせ。
    private(set) var noticeText: String?
    private let store: CommitWindowStore
    /// 保存してあるものを読み終えた。読む前の入力欄の変化で、書きかけを消さないための印。
    private var storedStateLoaded = false
    /// 最後に保存した書きかけ（同じ内容を何度も書かないため）。
    private var savedDraft: CommitMessageDraft?
    /// 保存ファイルを読めなかった。理由は開いたときに出したので、入力のたびに書こうとして同じ失敗を重ねない。
    private var storeUnreadable = false

    let root: String
    /// 大きなファイルの注意（Commit/CommitLargeFileNotice.swift）からも使う。
    let runner: GitRunner
    private let operations: RepositoryOperations
    private let queue: RepositoryQueue
    /// コミットの前後に実行するクライアント側フック（設定の「フック」タブで登録したもの）。
    private let hooks: ClientHookGate
    /// 右の差分を読み込んだ回数。画像の比較を読み直すきっかけにも使う。
    private(set) var diffGeneration = 0
    private var startCommitDone = false

    init(
        root: String, runner: GitRunner, queue: RepositoryQueue, hookStorePath: String = HooksModel.storePath,
        store: CommitWindowStore = .forApp
    ) {
        self.root = root
        self.runner = runner
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.queue = queue
        self.store = store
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
            && messageBlockReason == nil && issueInputProblem == nil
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
        let storeProblem = loadStoredState()
        await load()
        if let storeProblem { errorText = Self.joined(errorText, storeProblem) }
        guard !startCommitDone else { return }
        startCommitDone = true
        await loadMessageAssist()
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
                errorText = Self.joined(errorText, tr("フックが失敗しました（コミットはできます）。\n") + summary)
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
                // 「コミットの対象から外す」の印を付けたファイルは、追跡中でもチェックを入れない。
                let initial = Self.checksByDefault(entry.state) && !excludedPaths.contains(entry.path)
                return FileItem(
                    id: entry.path, state: entry.state, isDirectory: entry.isDirectory, originalPath: entry.originalPath,
                    isChecked: previous[entry.path] ?? initial, count: counts[entry.path]
                )
            }
            let present = Set(files.map(\.id))
            hunkChoices = hunkChoices.filter { present.contains($0.key) }
            recentMessages = try await CommitMessageHistory(runner: runner, root: root).recentMessages()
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
                errorText = tr("「\(path)」の内容が変わったため、ハンクの選択を解除し、コミットの対象から外しました。選び直してください。")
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

    /// 印が無いときに、最初からチェックを入れる状態か（追跡中の変更）。
    static func checksByDefault(_ state: BadgeState) -> Bool {
        state == .modified || state == .added
    }

    /// 「コミットの対象から外す（変更は残す）」の印を付ける・外す。リポジトリごとに覚え、次に開いたときも既定でチェックを付けない。
    /// `git update-index --skip-worktree` とは違い、git には何も記録しない（この画面での既定のチェックだけが変わる）。
    func setExcluded(_ path: String, _ excluded: Bool) {
        do {
            try store.setExcluded(path, excluded, for: root)
        } catch {
            errorText = Self.describe(error)
            return
        }
        if excluded { excludedPaths.insert(path) } else { excludedPaths.remove(path) }
        guard let item = files.first(where: { $0.id == path }) else { return }
        setChecked(path, excluded ? false : Self.checksByDefault(item.state))
    }

    func setAfterCommit(_ action: CommitAfterAction) {
        do {
            try store.setAfterCommit(action)
            afterCommit = action
        } catch {
            errorText = Self.describe(error)
        }
    }

    func toggleSelected() {
        guard let selection, let index = files.firstIndex(where: { $0.id == selection }) else { return }
        files[index].isChecked.toggle()
        hunkChoices[selection] = nil
    }

    @MainActor
    func setAmend(_ value: Bool) async {
        amend = value
        guard value else {
            restoreTemplateAfterAmend()
            return
        }
        // 空か、ひな形に手を加えていないときだけ、直前のメッセージに入れ替える（ひな形と二重にしない）。
        guard message.isEmpty || isUntouchedTemplate else { return }
        do {
            if let last = try await operations.lastCommitMessage() {
                message = last
                messageFromTemplate = false
                amendLoadedMessage = last
            }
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
        noticeText = nil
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
        let text: String
        do {
            text = try messageForCommit()
        } catch {
            errorText = Self.describe(error)
            return false
        }
        let operations = self.operations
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
        // 直前の操作を取り消せるように、前後の位置を控える（Undo Last Operation）。控えの失敗ではコミットを止めない。
        let recorder = OperationRecorder.forApp(root: root, runner: runner)
        let recorded = RecordedOperation.commit(amend: amendFlag)
        do {
            if !hunkSelections.isEmpty {
                // 一部のハンクだけを選んだファイルがある: 索引を整えて（stageHunks）から、索引をそのままコミットする（commitStaged）。
                _ = try await queue.write(root: root) {
                    try await recorder.record(recorded) {
                        try await operations.commitSelectingHunks(
                            message: text, wholePaths: wholePaths, selections: hunkSelections, amend: amendFlag, options: options
                        )
                    }
                }
            } else if options == CommitOptions() {
                _ = try await queue.write(root: root) {
                    try await recorder.record(recorded) {
                        try await operations.commit(message: text, paths: wholePaths, amend: amendFlag)
                    }
                }
            } else {
                _ = try await queue.write(root: root) {
                    try await recorder.record(recorded) {
                        try await operations.commit(message: text, paths: wholePaths, amend: amendFlag, options: options)
                    }
                }
            }
            hunkChoices = [:]
            // コミットしたので、書きかけはもう要らない。
            clearDraft()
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
        messageFromTemplate = false
        issueText = ""
        amendLoadedMessage = nil
        amend = false
        await load()
        let notice = tr("コミットしました。ただし、次のフックが失敗したため、画面を閉じずにいます。\n") + notices.joined(separator: "\n\n")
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
        if let store = error as? CommitWindowStoreError { return store.message }
        if let config = error as? GitConfigError { return describeConfig(config) }
        if let cleanup = error as? CommitMessageCleanupError { return cleanup.message }
        if let extras = error as? CommitExtrasError { return extras.message }
        if let hunk = error as? HunkCommitError { return hunk.message }
        if let undo = error as? UndoRefsError { return undo.message }
        if let git = error as? GitError { return describeGit(git) }
        return String(describing: error)
    }

    /// git の失敗を画面に出す文にする（git の標準エラーをそのまま。無ければ終了コード）。
    /// フォルダの持ち主が違うために断られたとき（safe.directory）は、理由と直し方の案内を足す。
    static func describeGit(_ git: GitError) -> String {
        let text = git.stderr.isEmpty ? tr("git の実行に失敗しました（終了コード \(git.exitCode)）。") : git.stderr
        return SafeDirectory.appendingAdvice(to: text, error: git)
    }
}

// MARK: - メッセージの入力補助（ひな形・課題番号・書式チェック）

extension CommitWindowModel {
    /// ひな形・後始末の設定・課題管理の設定を読み、入力欄が空ならひな形を入れる。画面を開いたときに 1 度だけ呼ぶ。
    /// 読めない設定があっても、コミットはできるようにして理由を知らせる。
    @MainActor
    func loadMessageAssist() async {
        let config = GitConfigService(runner: runner)
        do {
            cleanupSettings = CommitMessageCleanup.Settings(entries: try await config.listAll(in: root))
        } catch {
            errorText = Self.joined(errorText, tr("git の設定を読めません。\n") + Self.describe(error))
        }
        do {
            template = try await CommitTemplate.read(using: config, repositoryRoot: root)
        } catch {
            errorText = Self.joined(errorText, tr("コミットメッセージのひな形（commit.template）を読めません。\n") + Self.describe(error))
        }
        if let template, !template.isEmpty, message.isEmpty, !amend {
            message = template
            messageFromTemplate = true
        }
        do {
            let loaded = try await config.bugtraqConfig(repositoryRoot: root)
            bugtraq = loaded.isEnabled ? loaded : nil
        } catch {
            errorText = Self.joined(errorText, tr("課題管理システムとの連携設定（bugtraq）を読めません。\n") + Self.describe(error))
        }
    }

    // MARK: 書き出しの種類（Conventional Commits）

    /// 1 行目の先頭に `feat:` などを入れる（既に種類が付いていれば置き換える）。
    func applyCommitType(_ type: ConventionalCommitType) {
        message = type.apply(to: message)
    }

    // MARK: 書きかけ・保存してあるもの

    /// 保存してあるもの（対象外の印・コミット後の扱い・書きかけ）を読む。画面を開いたときに 1 度だけ。
    /// - Returns: 読めなかったときの説明（コミットはできるので、画面に出すだけ）。
    @MainActor
    func loadStoredState() -> String? {
        guard !storedStateLoaded else { return nil }
        defer { storedStateLoaded = true }
        do {
            excludedPaths = try store.excludedPaths(for: root)
            afterCommit = try store.afterCommit()
            if let draft = try store.draft(for: root), message.isEmpty {
                message = draft.text
                messageFromTemplate = draft.fromTemplate
                savedDraft = draft
                noticeText = tr("前に書きかけていたメッセージを戻しました。")
            }
            return nil
        } catch {
            storeUnreadable = true
            return tr("Commit 画面の保存ファイルを読めません（書きかけ・対象外の印は使えません）。\n") + Self.describe(error)
        }
    }

    /// 入力欄が変わったとき（画面から呼ぶ）: 書きかけとして残すものなら保存し、残さないものなら保存を消す。
    func messageDidChange() {
        guard storedStateLoaded, !storeUnreadable else { return }
        let draft = CommitMessageDraft.toSave(
            message: message, fromTemplate: messageFromTemplate,
            isUntouchedTemplate: isUntouchedTemplate, amendLoadedMessage: amendLoadedMessage
        )
        guard draft != savedDraft else { return }
        do {
            try store.saveDraft(draft, for: root)
            savedDraft = draft
        } catch {
            errorText = Self.describe(error)
        }
    }

    func clearDraft() {
        do {
            try store.saveDraft(nil, for: root)
            savedDraft = nil
        } catch {
            errorText = Self.describe(error)
        }
    }

    /// 「画面を開いたままにする」でコミットしたあと: 入力を空に（ひな形があれば入れ直し）、一覧を読み直して知らせる。
    @MainActor
    func prepareForNextCommit() async {
        amend = false
        amendLoadedMessage = nil
        issueText = ""
        if let template, !template.isEmpty {
            message = template
            messageFromTemplate = true
        } else {
            message = ""
            messageFromTemplate = false
        }
        await load()
        noticeText = tr("コミットしました。続けて次のコミットを作れます。")
    }

    /// 「最近のメッセージ」から選んだ文面を入れる。ひな形から書き始めたものではなくなる。
    func chooseRecentMessage(_ text: String) {
        message = text
        messageFromTemplate = false
        amendLoadedMessage = nil
    }

    /// Amend をやめたとき: 直前のメッセージに手を加えていなければ、ひな形（無ければ今のまま）に戻す。
    func restoreTemplateAfterAmend() {
        defer { amendLoadedMessage = nil }
        guard let loaded = amendLoadedMessage, message == loaded, let template, !template.isEmpty else { return }
        message = template
        messageFromTemplate = true
    }

    /// 入力欄がひな形のまま（空白の違いだけ）か。git と同じく、このままではコミットしない。
    var isUntouchedTemplate: Bool {
        guard messageFromTemplate, let template else { return false }
        return CommitMessageCleanup.whitespace(message) == CommitMessageCleanup.whitespace(template)
    }

    /// メッセージのせいでコミットできない理由（ひな形のまま、コメント行しか無い、など）。無ければ nil。
    /// ひな形を使っていないときは常に nil（今までどおり）。
    var messageBlockReason: String? {
        guard messageFromTemplate else { return nil }
        if isUntouchedTemplate { return tr("ひな形から書き換えていません。") }
        do {
            let prepared = try CommitMessageCleanup.prepareForFileCommit(message, fromTemplate: true, settings: cleanupSettings)
            if CommitMessageCleanup.whitespace(prepared).isEmpty {
                return tr("コメント行はコミットに含まれません。本文を書いてください。")
            }
            return nil
        } catch {
            return Self.describe(error)
        }
    }

    /// 書式の注意（件名の長さ、2 行目の空行）。コミットは止めない。
    var lintFindings: [CommitMessageLint.Finding] {
        let prefix = cleanupSettings.removedCommentPrefix(message: message, fromTemplate: messageFromTemplate)
        return CommitMessageLint.check(message, commentPrefix: prefix)
    }

    /// カーソルの行と桁（1 から）。
    var cursorPosition: (line: Int, column: Int) {
        CommitMessageLint.position(in: message, utf16Offset: cursorOffset)
    }

    // MARK: 課題番号

    /// 課題番号の入力欄を出すか（`bugtraq.message` に `%BUGID%` があるとき）。
    var showsIssueField: Bool { bugtraq?.acceptsIssueInput == true }

    /// 入力欄の名前（`bugtraq.label`、無ければ「課題番号」）。
    var issueLabel: String { bugtraq?.label ?? tr("課題番号") }

    /// 入力欄の課題番号の形が合わないときの説明。空・入力欄なしなら nil。
    var issueInputProblem: String? {
        guard showsIssueField, let bugtraq, !issueText.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        do {
            _ = try bugtraq.messageForCommit(issue: issueText, message: "")
            return nil
        } catch GitConfigError.invalidIssueNumber {
            return bugtraq.number ? tr("課題番号は数字で入れてください（複数はカンマで区切る）。") : tr("課題番号に改行は入れられません。")
        } catch {
            return Self.describe(error)
        }
    }

    /// 「課題を開く」に出す課題（入力欄の番号と、メッセージの中で見つけた番号。開く URL のあるものだけ、重複なし）と、
    /// 設定の誤りで調べられなかったときの説明。
    var issueLinks: (references: [BugtraqIssueReference], problem: String?) {
        guard let bugtraq, bugtraq.url != nil else { return ([], nil) }
        do {
            let fromField = showsIssueField ? try bugtraq.issuesFromInput(issueText) : []
            let found = fromField + (try bugtraq.detectIssues(in: message))
            var seen = Set<String>()
            return (found.filter { $0.url != nil && seen.insert($0.id).inserted }, nil)
        } catch {
            return ([], Self.describe(error))
        }
    }

    /// 課題を既定のブラウザで開く。http / https 以外は開かない（URL は TerrapinCore でも確かめている）。
    func openIssue(_ reference: BugtraqIssueReference) {
        guard let url = reference.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            errorText = tr("課題の URL が http / https ではないため開きません。")
            return
        }
        if !NSWorkspace.shared.open(url) {
            errorText = tr("課題の URL を開けませんでした: \(url.absoluteString)")
        }
    }

    /// コミットの前に「課題番号が入っていません」と確かめるべきか（`bugtraq.warnifnoissue`）。
    /// 設定の誤りで調べられないときは、理由を出したうえで確かめる側に倒す。
    func shouldConfirmMissingIssue() -> Bool {
        guard let bugtraq, bugtraq.warnIfNoIssue else { return false }
        do {
            let body = try CommitMessageCleanup.prepareForFileCommit(message, fromTemplate: messageFromTemplate, settings: cleanupSettings)
            return try bugtraq.shouldWarnMissingIssue(issue: issueText, message: body)
        } catch {
            errorText = Self.describe(error)
            return true
        }
    }

    /// 実際にコミットするメッセージ。ひな形から書いたものはコメント行を消し（git の設定が消さない場合）、
    /// 課題番号があれば `bugtraq.message` の書式で足す（同じ行が既にあれば足さない）。
    func messageForCommit() throws -> String {
        let body = try CommitMessageCleanup.prepareForFileCommit(message, fromTemplate: messageFromTemplate, settings: cleanupSettings)
        guard let bugtraq, bugtraq.acceptsIssueInput else { return body }
        return try bugtraq.messageForCommit(issue: issueText, message: body)
    }

    static func describeConfig(_ error: GitConfigError) -> String {
        switch error {
        case .invalidKey(let key): return tr("git の設定のキーが不正です: \(key)")
        case .invalidValue(let key, let reason): return tr("git の設定 \(key) の値が不正です: \(reason)")
        case .malformedOutput(let detail): return tr("git の出力を読めませんでした: \(detail)")
        case .unparsableVersion(let text): return tr("git のバージョンを読めませんでした: \(text)")
        case .invalidBugtraqRegex(let key, let pattern, let reason): return tr("\(key) の正規表現が不正です（\(pattern)）: \(reason)")
        case .invalidBugtraqLogRegexLines(let count): return tr("bugtraq.logregex は 1 行か 2 行で書きます（\(count: count) 行あります）。")
        case .bugtraqMessageUnusable(let detail): return tr("bugtraq.message を使えません: \(detail)")
        case .invalidBugtraqURL(let template): return tr("bugtraq.url が http / https の URL になりません: \(template)")
        case .invalidIssueNumber(let text): return tr("課題番号の形が合いません: \(text)")
        case .templateUnreadable(let path, let reason): return tr("\(path) を読めません: \(reason)")
        }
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
        .onChange(of: model.message) { model.messageDidChange() }
    }

    private func commit(thenPush: Bool) {
        // bugtraq.warnifnoissue: 課題番号が無ければ、コミットの前に確かめる。
        if model.shouldConfirmMissingIssue() && !CommitIssueConfirmation.confirm() { return }
        Task {
            guard await model.commit() else { return }
            switch model.afterCommit {
            case .close: onClose()
            case .keepOpen: await model.prepareForNextCommit()
            }
            if thenPush { onPush() }
        }
    }
}

private struct CommitTopBar: View {
    @Bindable var model: CommitWindowModel

    var body: some View {
        HStack(spacing: 10) {
            BranchPill(name: model.branch)
            Text(tr("\(model.checkedCount) / \(model.files.count) ファイルを選択"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Toggle("Amend last commit", isOn: Binding(
                get: { model.amend },
                set: { value in Task { await model.setAmend(value) } }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            Picker("コミット後", selection: Binding(
                get: { model.afterCommit },
                set: { model.setAfterCommit($0) }
            )) {
                Text("閉じる").tag(CommitAfterAction.close)
                Text("画面を開いたままにする").tag(CommitAfterAction.keepOpen)
            }
            .pickerStyle(.menu)
            .fixedSize()
            .help("コミットしたあとに、この画面を閉じるか、開いたままにして続けてコミットするか")
            .accessibilityIdentifier("commit-after-action")
            Menu("最近のメッセージ") {
                if model.recentMessages.isEmpty {
                    Text("まだありません")
                }
                ForEach(Array(model.recentMessages.enumerated()), id: \.offset) { _, text in
                    Button(Self.firstLine(text)) { model.chooseRecentMessage(text) }
                }
            }
            .fixedSize()
            .accessibilityIdentifier("commit-recent-messages")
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
                        CommitFileRow(
                            item: item, hunkSummary: model.hunkSummary(item.id), isExcluded: model.excludedPaths.contains(item.id)
                        ) { model.setChecked(item.id, $0) }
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
        if model.excludedPaths.contains(item.id) {
            Button("コミットの対象に戻す") { model.setExcluded(item.id, false) }
        } else {
            Button("コミットの対象から外す（変更は残す）") { model.setExcluded(item.id, true) }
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

    private func confirmRevert(_ item: CommitWindowModel.FileItem) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("「\(item.name)」の変更を捨てますか？")
        alert.informativeText = tr("コミットされていない変更が失われます。この操作は取り消せません。")
        alert.addButton(withTitle: tr("変更を捨てる"))
        alert.addButton(withTitle: tr("キャンセル"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await model.revert(item.id) }
    }
}

private struct CommitFileRow: View {
    let item: CommitWindowModel.FileItem
    /// 一部のハンクだけを選んでいるときの「選んだ数 / 全体」。
    let hunkSummary: (selected: Int, total: Int)?
    /// 「コミットの対象から外す」の印が付いている。
    let isExcluded: Bool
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
                .accessibilityIdentifier("commit-path-\(item.id)")
            Spacer(minLength: 6)
            if isExcluded {
                Text("対象外")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.separator, lineWidth: 1))
                    .help("この画面では既定でチェックを付けません（ショートカットメニューの「コミットの対象に戻す」で戻せます）")
                    .accessibilityIdentifier("commit-excluded-mark-\(item.id)")
            }
            if let hunkSummary {
                Text(tr("\(hunkSummary.selected)/\(hunkSummary.total) ハンク"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help("一部のハンクだけをコミットします")
                    .accessibilityIdentifier("commit-hunk-summary")
            }
            if let count = item.count {
                Text("+\(count.added)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.rowText(Theme.addedText))
                Text("−\(count.deleted)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.rowText(Theme.removedText))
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
                    key: "\(file.path)\n\(model.diffGeneration)", beforeLabel: "HEAD", afterLabel: tr("作業ツリー"),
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
            if let noticeText = model.noticeText {
                Text(noticeText)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.green)
                    .accessibilityIdentifier("commit-notice")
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
            if model.showsIssueField {
                CommitIssueField(model: model)
            }
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    MessageEditor(text: $model.message, cursorOffset: $model.cursorOffset)
                    CommitMessageFooter(model: model)
                }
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
        .modifier(CommitLargeFileNotice(model: model))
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
    @Binding var cursorOffset: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            // 行と桁を出すためにカーソルの位置が要るので、TextEditor ではなく NSTextView を使う（識別子 commit-message）。
            CommitMessageTextView(text: $text, cursorOffset: $cursorOffset)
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

extension CommitWindowStore {
    /// アプリで使う保存先。画面テスト（`--ui-test`）では、テストごとの対象のリポジトリで分けた一時フォルダにする
    /// （ふだんの保存先や、ほかのテストの記録に混ざらないように）。
    static var forApp: CommitWindowStore {
        let arguments = CommandLine.arguments
        guard arguments.contains("--ui-test") else { return CommitWindowStore(directory: defaultDirectory) }
        var folder = "default"
        if let index = arguments.firstIndex(of: "--target"), arguments.indices.contains(index + 1) {
            folder = arguments[index + 1].replacingOccurrences(of: "/", with: "_")
        }
        let directory = (NSTemporaryDirectory() as NSString).appendingPathComponent("terrapin-ui-test-state/" + folder)
        return CommitWindowStore(directory: directory)
    }
}
