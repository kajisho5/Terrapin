import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// 履歴の行のショートカットメニューから選べる操作。中身の実行は `LogWindowModel.onAction` を受け取った側が行う。
/// （ハッシュ・メッセージのコピーと、2 つ選んでの比較は `LogWindowModel` が自分で扱う。）
enum LogAction: String, CaseIterable, Identifiable {
    /// このコミットへ Switch（Switch / Checkout 画面にコミットを入れて開く）。
    case checkout
    case revert
    case reset
    case cherryPick
    case createBranch
    case createTag
    case compareWithWorkingTree
    case compareWithParent
    case browse
    case exportPatch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .checkout: return tr("このコミットへ Switch...")
        case .revert: return "Revert Commit"
        case .reset: return tr("このコミットに Reset...")
        case .cherryPick: return "Cherry-pick"
        case .createBranch: return tr("このコミットからブランチを作成...")
        case .createTag: return tr("このコミットにタグを作成...")
        case .compareWithWorkingTree: return tr("作業ツリーと比較")
        case .compareWithParent: return tr("ひとつ前と比較")
        case .browse: return tr("Repo-browser で開く")
        case .exportPatch: return tr("パッチとして書き出す...")
        }
    }

    /// そのコミットで使えるか。ひとつ前との比較は、親の無い最初のコミットでは使えない。
    func isAvailable(for commit: Commit) -> Bool {
        switch self {
        case .compareWithParent: return !commit.parents.isEmpty
        default: return true
        }
    }
}

/// 履歴の表の 1 行。表示に使う文字はここで先に作っておく（描画のたびに計算しない）。
struct LogRow: Identifiable {
    /// 一覧の中の位置（0 始まり）。続きを読むかどうかの判断に使う。
    let index: Int
    let commit: Commit
    /// 枝分かれ図の 1 行。検索で絞り込んでいるときは nil（図を出さない）。
    let graph: GraphRow?
    /// 並べ替え済みの参照ラベル。
    let refs: [CommitRef]
    let dateText: String
    /// メッセージから拾った課題番号（bugtraq の設定が無いリポジトリでは空）。
    var issues: [BugtraqIssueReference] = []

    var id: String { commit.hash }
}

/// 履歴画面（ショートカットメニューの「Log」から開く）。
@Observable
final class LogWindowModel {
    static let pageSize = 200
    /// 親へ移るとき、見つかるまで続きを読むページ数の上限。
    static let maxJumpPages = 10

    let root: String
    let runner: GitRunner
    /// 履歴を絞るファイルまたはフォルダ。nil はリポジトリ全体。開いたあとは変えない。
    let pathFilter: LogPathFilter?
    /// ショートカットメニューの操作が選ばれたときに呼ばれる。
    @ObservationIgnored var onAction: (LogAction, Commit) -> Void = { _, _ in }
    /// 2 つのコミットを比べるときに呼ばれる。base が古い側（一覧の下）、target が新しい側。どちらも完全なハッシュ。
    @ObservationIgnored var onCompare: (_ base: String, _ target: String) -> Void = { _, _ in }
    /// ショートカットメニューの「Squash」「Reword」で、対話式 Rebase の画面を開くときに呼ばれる。
    @ObservationIgnored var onRebase: (LogRebasePreset) -> Void = { _ in }

    /// 隠している列を保存する UserDefaults のキー。
    static let hiddenColumnsKey = "LogHiddenColumns"

    // MARK: 履歴

    private(set) var commits: [Commit] = []
    private(set) var rows: [LogRow] = []
    /// 図の列の数（図を出さないときは 0）。
    private(set) var graphColumnCount = 0
    private(set) var branches = BranchList()
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    /// 前回のページが満杯だった（続きがありそう）。
    private(set) var hasMore = false
    private(set) var errorText: String?

    /// 表示範囲。変えるときは `changeScope(_:)` を使う。
    private(set) var scope: LogScopeChoice = .current
    /// 検索欄の文字。変えるときは `updateSearchText(_:)` を使う。
    private(set) var searchText = ""
    private(set) var searchField: LogSearchField = .message
    /// 今出している結果が絞り込んだものか（入力途中の文字ではなく、実際に使った条件で決める）。
    private(set) var isShowingFilteredResults = false
    /// 作者・期間・マージ・最初の親の絞り込み。変えるときは `updateFilterAuthor(_:)` などを使う。
    private(set) var filter = LogFilter()
    /// 絞り込みの帯を出しているか。
    var isFilterBarShown = false
    /// 統計の画面を出しているか。
    var isStatsShown = false
    /// 統計の画面の中身。開くたびに、そのときの条件で作り直す。
    private(set) var statsModel: LogStatsModel?
    /// メッセージ・作者の検索語の解釈。変えるときは `setSearchMatching(_:)` を使う。
    private(set) var searchMatching: LogSearchMatching = .fixedStrings
    /// 検索で大文字小文字を区別しないか。変えるときは `setSearchIgnoresCase(_:)` を使う。
    private(set) var searchIgnoresCase = true
    /// 「参照へ移動」の選択肢（ブランチとタグ）。
    private(set) var jumpTargets: [LogJumpTarget] = []
    /// 隠している列。UserDefaults に保存する。
    private(set) var columns = LogColumnVisibility(storedValue: Preferences.defaults.string(forKey: LogWindowModel.hiddenColumnsKey))
    /// 課題管理システムとの連携設定。設定が無いリポジトリでは nil（課題番号の列を出さない）。
    private(set) var bugtraq: BugtraqConfig?
    /// bugtraq の設定を読めなかった・正規表現が不正だったときの理由。
    private(set) var bugtraqErrorText: String?
    /// リモート（origin）の Web のページの元の場所。origin が無い・ホスティングの種類が分からないときは nil
    /// （そのときは「リモートで開く」などの項目を出さない）。
    private(set) var remoteWeb: RemoteWebRepository?
    /// 部分クローンのリポジトリで出す案内（差分の表示や変更内容の検索で通信が起きること）。そうでなければ nil。
    private(set) var partialCloneNotice: String?

    // MARK: 選択中のコミット

    private(set) var selectedHash: String?
    private(set) var selectedCommit: Commit?
    private(set) var changedFiles: [ChangedFile] = []
    private(set) var fileDiffs: [FileDiff] = []
    private(set) var isLoadingDetail = false
    private(set) var detailErrorText: String?
    var selectedFilePath: String?
    var diffMode: DiffMode = .unified
    /// コミッターとメッセージ全文（選んでから読む）。
    private(set) var commitDetail: CommitDetail?
    /// 選んだコミットを含むブランチとタグ。重いので、求められたときだけ読む（`loadContainment()`）。
    private(set) var containment: CommitContainment?
    private(set) var isLoadingContainment = false
    private(set) var containmentErrorText: String?
    /// 親へ移るときなど、一覧をそこまで動かしてほしいコミット。画面が動かしたら `scrollTargetHandled()` で消す。
    private(set) var scrollTarget: String?
    /// 親を探して続きを読んでいる途中か。
    private(set) var isJumping = false
    /// 親へ移れなかった理由（今の条件の一覧に無い、など）。
    private(set) var jumpNotice: String?

    // MARK: 2 つ選んで比べる

    /// ⌘ クリックで選んだ、比べる相手のコミット。選択中のコミットと組にして比べる。
    private(set) var markedHash: String?

    private let logService: LogService
    private let diffService: DiffService
    @ObservationIgnored private var hasStarted = false
    /// 履歴の読み込みの世代。読み直しのたびに増やし、古い結果が後から届いても捨てる。
    @ObservationIgnored private var historyGeneration = 0
    @ObservationIgnored private var detailGeneration = 0
    /// git から受け取った件数（重複を捨てる前）。続きを読むときの読み飛ばし件数に使う。
    @ObservationIgnored private var fetchedCount = 0
    /// 今出している結果に使った条件（続きを読むときに同じ条件を使う）。
    @ObservationIgnored private var appliedQuery = LogQuery()
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// 最初のページを読む処理。読み直すとき・変更の中身の検索を中止するときにキャンセルする
    /// （変更の中身の検索では、キャンセルすると git も止まる。`LogService.commits`）。
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    @ObservationIgnored private var containmentTask: Task<Void, Never>?
    @ObservationIgnored private var jumpTask: Task<Void, Never>?
    @ObservationIgnored private var hasLoadedBugtraq = false
    @ObservationIgnored private var hasLoadedRemoteWeb = false
    /// 行の範囲の履歴で、コミットごとの「範囲の中の変更だけ」のパッチ（ハッシュ → パッチ）。一覧と一緒に読む。
    @ObservationIgnored private var lineRangePatches: [String: String] = [:]
    @ObservationIgnored private var hasLoadedPartialClone = false

    /// - Parameters:
    ///   - initialScope: 最初に出す表示範囲。参照ブラウザから開くときは、選んだ参照（refs/heads/main など）を渡す。
    ///     タグやハッシュも `.branch` で渡せる（起点のコミットになる）。
    ///   - pathFilter: 履歴を絞るファイルまたはフォルダ。nil はリポジトリ全体。
    init(root: String, runner: GitRunner, initialScope: LogScopeChoice = .current, pathFilter: LogPathFilter? = nil) {
        self.root = root
        self.runner = runner
        self.scope = initialScope
        self.pathFilter = pathFilter
        self.logService = LogService(runner: runner)
        self.diffService = DiffService(runner: runner)
    }

    /// 選択中のファイルの差分。差分が見つからないファイル（中身の変更が無いものなど）は空の差分を返す。
    var selectedDiff: FileDiff? {
        guard let path = selectedFilePath else { return nil }
        if let diff = fileDiffs.first(where: { $0.path == path }) { return diff }
        return FileDiff(oldPath: path, newPath: path, kind: .modified)
    }

    /// 行の範囲の履歴（`git log -L`）を出しているときの、その範囲。ふつうの履歴では nil。
    var lineRange: LogLineRange? { pathFilter?.lineRange }

    /// 表示範囲（ブランチ）を切り替えられるか。行の範囲の履歴では、行番号が起点のコミットのものなので切り替えない。
    var canChangeScope: Bool { lineRange == nil }

    /// 統計を出せるか。行の範囲の履歴では、同じ範囲を数える手段（`git shortlog`）が `-L` を受け取らないので出せない。
    var canShowStatistics: Bool { lineRange == nil }

    /// その検索の対象を、今の履歴で使えるか。
    func isAvailable(_ field: LogSearchField) -> Bool {
        LogDisplay.isAvailable(field, pathFilter: pathFilter)
    }

    /// 図を出すか。
    var showsGraph: Bool {
        !isShowingFilteredResults
    }

    /// 変更の中身（`-S` / `-G`）で最初のページを探している途中か。
    var isSearchingContent: Bool {
        isLoading && appliedContentSearch
    }

    /// 読み込み中の条件が、変更の中身の検索か。
    private(set) var appliedContentSearch = false

    /// 検索欄の文字が今の検索の対象に使えない理由（ハッシュに 16 進数以外の文字がある、など）。
    var searchProblem: String? {
        LogDisplay.searchProblem(searchText, field: searchField)
    }

    /// 今出している結果の条件（統計の画面で同じ範囲を数えるのに使う）。件数の上限と読み飛ばしは外してある。
    var statisticsQuery: LogQuery {
        var query = appliedQuery
        query.maxCount = nil
        query.skip = 0
        return query
    }

    /// 課題番号の列を出すか（bugtraq の設定があり、隠していないとき）。
    var showsIssueColumn: Bool {
        bugtraqErrorText == nil && LogDisplay.showsIssueColumn(bugtraq: bugtraq, visibility: columns)
    }

    /// 課題番号の列を選べるか（bugtraq の設定があるリポジトリだけ）。
    var hasIssueColumn: Bool {
        bugtraq?.isEnabled == true
    }

    /// 比べる 2 つ（選択中と、⌘ クリックで選んだもの）がそろっていれば、古い側と新しい側。
    var markedComparison: (base: String, target: String)? {
        guard let selected = selectedHash, let marked = markedHash, selected != marked,
              let selectedIndex = rows.firstIndex(where: { $0.id == selected }),
              let markedIndex = rows.firstIndex(where: { $0.id == marked })
        else { return nil }
        return LogDisplay.comparisonOrder((selected, selectedIndex), (marked, markedIndex))
    }

    // MARK: - 操作（画面から呼ぶ）

    /// 画面が出たときに 1 回だけ読み込む。
    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        reload()
    }

    func changeScope(_ newScope: LogScopeChoice) {
        guard canChangeScope, newScope != scope else { return }
        scope = newScope
        reload()
    }

    func changeSearchField(_ field: LogSearchField) {
        guard field != searchField, isAvailable(field) else { return }
        searchField = field
        if LogDisplay.isFiltering(searchText: searchText) { reload() }
    }

    /// 検索欄の入力。打ち終わるのを 300ms 待ってから読み直す。
    func updateSearchText(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        reloadAfterTyping()
    }

    /// 絞り込みの作者の入力。検索欄と同じく、打ち終わるのを待ってから読み直す。
    func updateFilterAuthor(_ text: String) {
        guard text != filter.author else { return }
        filter.author = text
        reloadAfterTyping()
    }

    /// 期間の開始日。nil で絞り込みをやめる。
    func setStartDay(_ day: Date?) {
        guard day != filter.startDay else { return }
        filter.startDay = day
        reload()
    }

    /// 期間の終了日。nil で絞り込みをやめる。
    func setEndDay(_ day: Date?) {
        guard day != filter.endDay else { return }
        filter.endDay = day
        reload()
    }

    func setHidesMerges(_ value: Bool) {
        guard value != filter.hidesMerges else { return }
        filter.hidesMerges = value
        reload()
    }

    func setFirstParentOnly(_ value: Bool) {
        guard value != filter.firstParentOnly else { return }
        filter.firstParentOnly = value
        reload()
    }

    func setSearchMatching(_ value: LogSearchMatching) {
        guard value != searchMatching else { return }
        searchMatching = value
        if usesTextSearch { reload() }
    }

    func setSearchIgnoresCase(_ value: Bool) {
        guard value != searchIgnoresCase else { return }
        searchIgnoresCase = value
        if usesTextSearch { reload() }
    }

    /// 検索語の解釈が効く検索（メッセージ・作者の検索欄か、絞り込みの作者）をしているか。
    private var usesTextSearch: Bool {
        let searching = LogDisplay.isFiltering(searchText: searchText)
            && (searchField == .message || searchField == .author || searchField.searchesContent)
        return searching || !filter.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 列を出す・隠す。設定は UserDefaults に残し、次に開いたときも同じにする。
    func setColumn(_ column: LogColumn, shown: Bool) {
        guard columns.isShown(column) != shown else { return }
        columns.set(column, shown: shown)
        Preferences.defaults.set(columns.storedValue, forKey: Self.hiddenColumnsKey)
    }

    /// 「参照へ移動」。その参照の指すコミットの行まで読み進めて選ぶ。
    func jump(toRef target: LogJumpTarget) {
        jump(to: target.commitHash)
    }

    /// 課題を既定のブラウザで開く。http / https 以外は開かない（URL は TerrapinCore でも確かめている）。
    func openIssue(_ reference: BugtraqIssueReference) {
        guard let url = reference.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            HistoryAlerts.showError(title: tr("課題を開けません"), text: tr("課題の URL が http / https ではないため開きません。"))
            return
        }
        if !NSWorkspace.shared.open(url) {
            HistoryAlerts.showError(title: tr("課題を開けません"), text: tr("課題の URL を開けませんでした: \(url.absoluteString)"))
        }
    }

    // MARK: - リモートのページ

    /// コミットのリモートのページ。リモートが分からない・ハッシュでないときは nil。
    func remoteCommitURL(_ commit: Commit) -> URL? {
        remoteWeb?.commitURL(commit.hash)
    }

    /// 選択中のコミットでの、ファイルのリモートのページ。消したファイル（そのコミットには無い）は nil。
    func remoteFileURL(_ file: ChangedFile) -> URL? {
        guard file.status != .deleted, let hash = selectedHash else { return nil }
        return remoteWeb?.fileURL(path: file.path, commit: hash)
    }

    /// リモートのページを既定のブラウザで開く。Terrapin は通信せず、URL（https だけ。TerrapinCore で組み立てたもの）を渡すだけ。
    func openRemotePage(_ url: URL) {
        guard url.scheme == "https" else { return }
        if !NSWorkspace.shared.open(url) {
            HistoryAlerts.showError(title: tr("リモートのページを開けません"), text: tr("URL を開けませんでした: \(url.absoluteString)"))
        }
    }

    func copyRemoteLink(_ url: URL) {
        copyToPasteboard(url.absoluteString)
    }

    // MARK: - 対話式 Rebase へ

    /// 「このコミットのメッセージを修正」の指示。親が 1 つのコミットだけ。
    func rewordPreset(for commit: Commit) -> LogRebasePreset? {
        LogRebasePreset.reword(commit)
    }

    /// 「このコミットからここまでを 1 つにまとめる」の指示。ショートカットメニューを開いた行が選択中か印の行なら、その 2 つの間を、
    /// そうでなければ選択中の行とショートカットメニューを開いた行の間をまとめる。一続きでないときは nil。
    func squashPreset(for commit: Commit) -> LogRebasePreset? {
        let other: String?
        if commit.hash == selectedHash {
            other = markedHash
        } else if commit.hash == markedHash {
            other = selectedHash
        } else {
            other = selectedHash
        }
        guard let other, let first = commits.firstIndex(where: { $0.hash == commit.hash }),
              let second = commits.firstIndex(where: { $0.hash == other }),
              let range = LogRebasePreset.range(in: commits, between: first, and: second)
        else { return nil }
        return LogRebasePreset.squash(newestFirst: range)
    }

    /// 「このコミットを載せ替え先にして Rebase」の指示（行の指示は無し）。
    func ontoPreset(for commit: Commit) -> LogRebasePreset {
        LogRebasePreset.onto(commit)
    }

    /// 「ひとつ前のコミットとまとめる」の指示。親は読み込み済みの行から引く（git は動かさない）。使えないときは nil。
    func squashIntoParentPreset(for commit: Commit) -> LogRebasePreset? {
        LogRebasePreset.squashIntoParent(commit, parent: loadedParent(of: commit))
    }

    /// 「ひとつ前のコミットとまとめる」を使えない理由（ツールチップに出す）。使えるときは nil。
    func squashIntoParentProblemText(for commit: Commit) -> String? {
        switch LogRebasePreset.squashIntoParentProblem(commit, parent: loadedParent(of: commit)) {
        case nil: return nil
        case .firstCommit?: return tr("最初のコミットとはまとめられません。")
        case .mergeCommit?: return tr("マージコミットはまとめられません。")
        case .parentNotShown?: return tr("ひとつ前のコミットが、表示中の一覧にありません。")
        }
    }

    /// 1 番目の親のコミット。読み込み済みの行に無ければ nil。
    private func loadedParent(of commit: Commit) -> Commit? {
        guard let parent = commit.parents.first else { return nil }
        return commits.first { $0.hash == parent }
    }

    func openRebase(_ preset: LogRebasePreset) {
        onRebase(preset)
    }

    /// 絞り込みをすべてやめる（検索欄はそのまま）。
    func clearFilter() {
        guard filter != LogFilter() else { return }
        filter = LogFilter()
        reload()
    }

    /// 変更の中身の検索を途中でやめる。git を止め、一覧を空にして、やめたことを出す。
    func cancelContentSearch() {
        guard isSearchingContent else { return }
        historyTask?.cancel()
        historyTask = nil
        historyGeneration += 1
        isLoading = false
        isShowingFilteredResults = true
        applyCommits([])
        hasMore = false
        select(hash: nil)
        errorText = tr("変更の中身の検索を中止しました。")
    }

    /// 履歴を最初から読み直す。
    func reload() {
        searchTask?.cancel()
        jumpTask?.cancel()
        historyTask?.cancel()
        historyGeneration += 1
        let generation = historyGeneration
        let query = LogDisplay.query(
            scope: scope, searchText: searchText, searchField: searchField, pageSize: Self.pageSize, skip: 0,
            pathFilter: pathFilter, filter: filter, matching: searchMatching, ignoresCase: searchIgnoresCase
        )
        // パスで絞った履歴も、作者・期間などで絞った履歴も親が抜けるので、検索と同じく図を出さない。
        let filtering = LogDisplay.isFiltering(searchText: searchText) || pathFilter != nil || filter.isActive
        isLoading = true
        appliedContentSearch = query.contentSearch?.isEmpty == false
        isLoadingMore = false
        isJumping = false
        jumpNotice = nil
        errorText = nil

        if let problem = searchProblem {
            // git に渡しても失敗するだけの文字は渡さず、理由を見せる。
            isShowingFilteredResults = true
            errorText = problem
            applyCommits([])
            hasMore = false
            select(hash: nil)
            isLoading = false
            return
        }

        historyTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.loadBugtraqIfNeeded()
            await self.loadRemoteWebIfNeeded()
            await self.loadPartialCloneIfNeeded()
            do {
                let list = try await self.logService.branches(root: self.root)
                let tags = try await HistoryOperations(root: self.root, runner: self.runner).tags()
                let loaded = try await self.loadPage(query)
                guard generation == self.historyGeneration else { return }
                self.lineRangePatches = loaded.patches
                let page = loaded.commits
                self.branches = list
                self.jumpTargets = LogDisplay.jumpTargets(branches: list, tags: tags)
                self.appliedQuery = query
                self.isShowingFilteredResults = filtering
                self.fetchedCount = page.count
                self.hasMore = page.count >= Self.pageSize
                self.applyCommits(LogDisplay.appendingPage([], page))
                self.keepOrResetSelection()
            } catch {
                guard generation == self.historyGeneration else { return }
                self.errorText = Self.message(for: error)
                self.applyCommits([])
                self.hasMore = false
                self.select(hash: nil)
            }
            self.isLoading = false
        }
    }

    /// 行が画面に出たとき。末尾が近ければ続きを読む。
    func rowAppeared(at index: Int) {
        guard LogDisplay.shouldLoadMore(visibleIndex: index, count: rows.count, hasMore: hasMore) else { return }
        loadMore()
    }

    func select(hash: String?) {
        guard hash != selectedHash else { return }
        selectedHash = hash
        selectedCommit = hash.flatMap { hash in commits.first { $0.hash == hash } }
        loadDetail()
    }

    /// 選択中の行から `offset` 行ずらした行のハッシュ。何も選んでいなければ先頭。
    func neighborHash(offset: Int) -> String? {
        guard !rows.isEmpty else { return nil }
        guard let current = selectedHash, let index = rows.firstIndex(where: { $0.id == current }) else {
            return rows.first?.id
        }
        let target = min(max(index + offset, 0), rows.count - 1)
        return target == index ? nil : rows[target].id
    }

    func perform(_ action: LogAction, on commit: Commit) {
        onAction(action, commit)
    }

    func copyHash(of commit: Commit) {
        copyToPasteboard(commit.hash)
    }

    /// メッセージ全文をコピーする。詳細を読み込み済みなら git が持っているとおりの全文、まだなら件名と本文。
    func copyMessage(of commit: Commit) {
        if let detail = commitDetail, selectedHash == commit.hash {
            copyToPasteboard(detail.message)
        } else {
            copyToPasteboard(LogDisplay.fullMessage(commit))
        }
    }

    /// 統計の画面を、今出している一覧と同じ範囲・条件で開く。
    func showStatistics() {
        guard canShowStatistics else { return }
        statsModel = LogStatsModel(root: root, runner: runner, query: statisticsQuery, conditionText: conditionText)
        isStatsShown = true
    }

    /// 統計の画面に出す、数えている範囲の説明。
    private var conditionText: String {
        var parts: [String]
        switch scope {
        case .current: parts = [tr("現在のブランチ")]
        case .all: parts = [tr("すべてのブランチ")]
        case .branch(let name): parts = [LogDisplay.shortRevision(name)]
        }
        if let pathFilter { parts.append(pathFilter.displayText) }
        if isShowingFilteredResults && (LogDisplay.isFiltering(searchText: searchText) || filter.isActive) {
            parts.append(tr("絞り込みあり"))
        }
        return parts.joined(separator: tr("、"))
    }

    // MARK: - 2 つ選んで比べる

    /// ⌘ クリック。比べる相手として印を付ける・外す。選択中のコミットには付けない。
    func toggleMark(hash: String) {
        if markedHash == hash {
            markedHash = nil
        } else if hash != selectedHash {
            markedHash = hash
        }
    }

    /// ショートカットメニューの「比較の相手に選ぶ」。
    func mark(hash: String) {
        markedHash = hash == selectedHash ? nil : hash
    }

    func clearMark() {
        markedHash = nil
    }

    func compareMarked() {
        guard let pair = markedComparison else { return }
        onCompare(pair.base, pair.target)
    }

    // MARK: - 親・子への移動

    /// 表示中の範囲（読み込み済みの行）の中の、`hash` を親に持つコミット。git は動かさない。
    /// 一覧は新しい順なので、子は選んだ行より上にあり、読み込み済み（範囲の外の子は見つからない）。
    func children(of hash: String) -> [Commit] {
        LogNavigation.children(of: hash, in: commits)
    }

    /// そのコミットへ移る。まだ読み込んでいなければ、見つかるまで（最大 `maxJumpPages` ページ）続きを読む。
    func jump(to hash: String) {
        jumpNotice = nil
        if commits.contains(where: { $0.hash == hash }) {
            select(hash: hash)
            scrollTarget = hash
            return
        }
        guard hasMore else {
            jumpNotice = tr("このコミットは今の表示範囲と条件の一覧にはありません。")
            return
        }
        jumpTask?.cancel()
        isJumping = true
        let generation = historyGeneration
        jumpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var pages = 0
            while !Task.isCancelled, generation == self.historyGeneration, self.hasMore, pages < Self.maxJumpPages,
                  !self.commits.contains(where: { $0.hash == hash }) {
                if self.isLoadingMore {
                    // スクロールで始まった続きの読み込みが終わるのを待つ。
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    continue
                }
                pages += 1
                guard await self.loadNextPage(generation: generation) else { break }
            }
            guard !Task.isCancelled, generation == self.historyGeneration else { return }
            self.isJumping = false
            if self.commits.contains(where: { $0.hash == hash }) {
                self.select(hash: hash)
                self.scrollTarget = hash
            } else if self.errorText == nil {
                self.jumpNotice = tr("このコミットは読み込んだ範囲（\(count: self.commits.count) 件）には見つかりませんでした。")
            }
        }
    }

    func scrollTargetHandled() {
        scrollTarget = nil
    }

    // MARK: - 含まれるブランチとタグ

    func loadContainment() {
        guard let hash = selectedHash else { return }
        containmentTask?.cancel()
        isLoadingContainment = true
        containmentErrorText = nil
        let generation = detailGeneration
        containmentTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let found = try await self.logService.containment(root: self.root, commit: hash)
                guard generation == self.detailGeneration else { return }
                self.containment = found
            } catch {
                guard generation == self.detailGeneration else { return }
                self.containmentErrorText = Self.message(for: error)
            }
            self.isLoadingContainment = false
        }
    }

    // MARK: - 内部

    /// bugtraq の設定（git の設定と `.tgitconfig`）を、開いたときに 1 回だけ読む。
    @MainActor
    private func loadBugtraqIfNeeded() async {
        guard !hasLoadedBugtraq else { return }
        hasLoadedBugtraq = true
        do {
            let loaded = try await GitConfigService(runner: runner).bugtraqConfig(repositoryRoot: root)
            bugtraq = loaded.isEnabled ? loaded : nil
        } catch {
            bugtraqErrorText = tr("課題管理システムとの連携設定（bugtraq）を読めません。\n") + CommitWindowModel.describe(error)
        }
    }

    /// origin の URL を、開いたときに 1 回だけ読む（設定を読むだけで通信しない）。読めなければ項目を出さないだけにする。
    @MainActor
    private func loadRemoteWebIfNeeded() async {
        guard !hasLoadedRemoteWeb else { return }
        hasLoadedRemoteWeb = true
        do {
            remoteWeb = try await RemoteWebRepository.origin(root: root, runner: runner)
        } catch {
            remoteWeb = nil
            Log.host.error("reading origin url failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// 部分クローンかどうかを、開いたときに 1 回だけ読む（設定を読むだけで通信しない）。読めなければ案内を出さないだけにする。
    @MainActor
    private func loadPartialCloneIfNeeded() async {
        guard !hasLoadedPartialClone else { return }
        hasLoadedPartialClone = true
        do {
            partialCloneNotice = try await PartialCloneService(runner: runner).state(root: root).readingNotice
        } catch {
            partialCloneNotice = nil
            Log.host.error("reading partial clone state failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func reloadAfterTyping() {
        searchTask?.cancel()
        searchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.reload()
        }
    }

    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func loadMore() {
        guard hasMore, !isLoading, !isLoadingMore, !isJumping else { return }
        let generation = historyGeneration
        Task { @MainActor [weak self] in
            _ = await self?.loadNextPage(generation: generation)
        }
    }

    /// 続きのページを 1 つ読む。
    /// - Returns: 読めたら true。失敗したとき・途中で読み直しが始まったときは false。
    @MainActor
    private func loadNextPage(generation: Int) async -> Bool {
        guard hasMore, !isLoading, !isLoadingMore else { return false }
        var query = appliedQuery
        query.skip = fetchedCount
        isLoadingMore = true
        do {
            let loaded = try await loadPage(query)
            guard generation == historyGeneration else { return false }
            lineRangePatches.merge(loaded.patches) { _, new in new }
            let page = loaded.commits
            fetchedCount += page.count
            hasMore = page.count >= Self.pageSize
            applyCommits(LogDisplay.appendingPage(commits, page))
            isLoadingMore = false
            return true
        } catch {
            guard generation == historyGeneration else { return false }
            errorText = Self.message(for: error)
            hasMore = false
            isLoadingMore = false
            return false
        }
    }

    /// 履歴の 1 ページを読む。行の範囲の履歴では、コミットごとのパッチも一緒に受け取る（`-L` はパッチを伴う）。
    @MainActor
    private func loadPage(_ query: LogQuery) async throws -> LineRangeLogPage {
        if query.lineRange != nil {
            return try await logService.lineRangePage(root: root, query: query)
        }
        return LineRangeLogPage(commits: try await logService.commits(root: root, query: query), patches: [:])
    }

    /// 行の範囲の履歴で、選んだコミットの「範囲の中の変更だけ」を差分の欄に出す形にする。
    private func lineRangeDetail(for hash: String) throws -> (files: [ChangedFile], diffs: [FileDiff]) {
        guard let patch = lineRangePatches[hash] else { return ([], []) }
        let diffs = try DiffParser.parse(patch)
        let files = diffs.map { diff -> ChangedFile in
            let status: ChangedFile.Status
            switch diff.kind {
            case .added: status = .added
            case .deleted: status = .deleted
            case .renamed: status = .renamed
            case .modified, .binary: status = .modified
            }
            return ChangedFile(path: diff.path, status: status, originalPath: diff.kind == .renamed ? diff.oldPath : nil)
        }
        return (files, diffs)
    }

    private func applyCommits(_ newCommits: [Commit]) {
        commits = newCommits
        let layout: GraphLayout? = isShowingFilteredResults ? nil : GraphLayout.compute(newCommits)
        graphColumnCount = layout?.columnCount ?? 0
        let now = Date()
        var built: [LogRow] = []
        built.reserveCapacity(newCommits.count)
        // 正規表現の設定の誤りは全コミットで同じなので、見つけたら理由を出して課題番号の列をやめる。
        var issueConfig = bugtraqErrorText == nil ? bugtraq : nil
        for (index, commit) in newCommits.enumerated() {
            var graph: GraphRow?
            if let layout, index < layout.rows.count { graph = layout.rows[index] }
            var row = LogRow(
                index: index, commit: commit, graph: graph, refs: LogDisplay.orderedRefs(commit.refs),
                dateText: LogDisplay.listDate(commit.authorDate, now: now)
            )
            if let config = issueConfig {
                do {
                    row.issues = try LogDisplay.issues(in: commit, bugtraq: config)
                } catch {
                    bugtraqErrorText = tr("課題番号を探せません（bugtraq の設定を確かめてください）。\n") + CommitWindowModel.describe(error)
                    issueConfig = nil
                }
            }
            built.append(row)
        }
        rows = built
    }

    /// 読み直したあと、選んでいたコミットがまだあれば選んだまま、無ければ先頭を選ぶ。
    /// 比べる相手の印も、一覧から消えていたら外す。
    private func keepOrResetSelection() {
        if let marked = markedHash, !commits.contains(where: { $0.hash == marked }) { markedHash = nil }
        if let hash = selectedHash, let commit = commits.first(where: { $0.hash == hash }) {
            selectedCommit = commit
            return
        }
        select(hash: commits.first?.hash)
    }

    private func loadDetail() {
        detailTask?.cancel()
        containmentTask?.cancel()
        detailGeneration += 1
        let generation = detailGeneration
        changedFiles = []
        fileDiffs = []
        selectedFilePath = nil
        detailErrorText = nil
        commitDetail = nil
        containment = nil
        containmentErrorText = nil
        isLoadingContainment = false
        jumpNotice = nil
        if markedHash != nil, markedHash == selectedHash { markedHash = nil }
        guard let hash = selectedHash else {
            isLoadingDetail = false
            return
        }
        isLoadingDetail = true

        detailTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let detail = try await self.logService.commitDetail(root: self.root, commit: hash)
                guard generation == self.detailGeneration else { return }
                self.commitDetail = detail
                let files: [ChangedFile]
                let diffs: [FileDiff]
                if self.lineRange != nil {
                    // コミット全体の差分ではなく、選んだ行の範囲の中の変更だけを出す。
                    let ranged = try self.lineRangeDetail(for: hash)
                    files = ranged.files
                    diffs = ranged.diffs
                } else {
                    files = try await self.logService.changedFiles(root: self.root, commit: hash)
                    diffs = try await self.diffService.commitDiff(root: self.root, commit: hash)
                }
                guard generation == self.detailGeneration else { return }
                self.changedFiles = files
                self.fileDiffs = diffs
                self.selectedFilePath = files.first?.path
            } catch {
                guard generation == self.detailGeneration else { return }
                self.detailErrorText = Self.message(for: error)
            }
            self.isLoadingDetail = false
        }
    }

    static func message(for error: Error) -> String {
        if let error = error as? GitError {
            return CommitWindowModel.describeGit(error)
        }
        return String(describing: error)
    }
}
