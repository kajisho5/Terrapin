import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// 履歴の行の右クリックから選べる操作。中身の実行は `LogWindowModel.onAction` を受け取った側が行う。
enum LogAction: String, CaseIterable, Identifiable {
    case checkout
    case revert
    case reset
    case cherryPick
    case createBranch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .checkout: return "Checkout"
        case .revert: return "Revert Commit"
        case .reset: return "Reset..."
        case .cherryPick: return "Cherry-pick"
        case .createBranch: return "このコミットからブランチを作成..."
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

    var id: String { commit.hash }
}

/// 履歴画面（右クリックの「Log」から開く）。
@Observable
final class LogWindowModel {
    static let pageSize = 200

    let root: String
    /// 履歴を絞るファイルまたはフォルダ。nil はリポジトリ全体。開いたあとは変えない。
    let pathFilter: LogPathFilter?
    /// 右クリックの操作が選ばれたときに呼ばれる。
    @ObservationIgnored var onAction: (LogAction, Commit) -> Void = { _, _ in }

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
    /// 今出している結果が検索で絞り込んだものか（入力途中の文字ではなく、実際に使った条件で決める）。
    private(set) var isShowingFilteredResults = false

    // MARK: 選択中のコミット

    private(set) var selectedHash: String?
    private(set) var selectedCommit: Commit?
    private(set) var changedFiles: [ChangedFile] = []
    private(set) var fileDiffs: [FileDiff] = []
    private(set) var isLoadingDetail = false
    private(set) var detailErrorText: String?
    var selectedFilePath: String?
    var diffMode: DiffMode = .unified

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
    @ObservationIgnored private var detailTask: Task<Void, Never>?

    /// - Parameters:
    ///   - initialScope: 最初に出す表示範囲。参照ブラウザから開くときは、選んだ参照（refs/heads/main など）を渡す。
    ///     タグやハッシュも `.branch` で渡せる（起点のコミットになる）。
    ///   - pathFilter: 履歴を絞るファイルまたはフォルダ。nil はリポジトリ全体。
    init(root: String, runner: GitRunner, initialScope: LogScopeChoice = .current, pathFilter: LogPathFilter? = nil) {
        self.root = root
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

    /// 図を出すか。
    var showsGraph: Bool {
        !isShowingFilteredResults
    }

    // MARK: - 操作（画面から呼ぶ）

    /// 画面が出たときに 1 回だけ読み込む。
    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        reload()
    }

    func changeScope(_ newScope: LogScopeChoice) {
        guard newScope != scope else { return }
        scope = newScope
        reload()
    }

    func changeSearchField(_ field: LogSearchField) {
        guard field != searchField else { return }
        searchField = field
        if LogDisplay.isFiltering(searchText: searchText) { reload() }
    }

    /// 検索欄の入力。打ち終わるのを 300ms 待ってから読み直す。
    func updateSearchText(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        searchTask?.cancel()
        searchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.reload()
        }
    }

    /// 履歴を最初から読み直す。
    func reload() {
        searchTask?.cancel()
        historyGeneration += 1
        let generation = historyGeneration
        let query = LogDisplay.query(
            scope: scope, searchText: searchText, searchField: searchField, pageSize: Self.pageSize, skip: 0,
            pathFilter: pathFilter
        )
        // パスで絞った履歴も親が抜けるので、検索と同じく図を出さない。
        let filtering = LogDisplay.isFiltering(searchText: searchText) || pathFilter != nil
        isLoading = true
        isLoadingMore = false
        errorText = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let list = try await self.logService.branches(root: self.root)
                let page = try await self.logService.commits(root: self.root, query: query)
                guard generation == self.historyGeneration else { return }
                self.branches = list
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
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(commit.hash, forType: .string)
    }

    // MARK: - 内部

    private func loadMore() {
        guard hasMore, !isLoading, !isLoadingMore else { return }
        let generation = historyGeneration
        var query = appliedQuery
        query.skip = fetchedCount
        isLoadingMore = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let page = try await self.logService.commits(root: self.root, query: query)
                guard generation == self.historyGeneration else { return }
                self.fetchedCount += page.count
                self.hasMore = page.count >= Self.pageSize
                self.applyCommits(LogDisplay.appendingPage(self.commits, page))
            } catch {
                guard generation == self.historyGeneration else { return }
                self.errorText = Self.message(for: error)
                self.hasMore = false
            }
            self.isLoadingMore = false
        }
    }

    private func applyCommits(_ newCommits: [Commit]) {
        commits = newCommits
        let layout: GraphLayout? = isShowingFilteredResults ? nil : GraphLayout.compute(newCommits)
        graphColumnCount = layout?.columnCount ?? 0
        let now = Date()
        var built: [LogRow] = []
        built.reserveCapacity(newCommits.count)
        for (index, commit) in newCommits.enumerated() {
            var graph: GraphRow?
            if let layout, index < layout.rows.count { graph = layout.rows[index] }
            built.append(LogRow(
                index: index, commit: commit, graph: graph, refs: LogDisplay.orderedRefs(commit.refs),
                dateText: LogDisplay.listDate(commit.authorDate, now: now)
            ))
        }
        rows = built
    }

    /// 読み直したあと、選んでいたコミットがまだあれば選んだまま、無ければ先頭を選ぶ。
    private func keepOrResetSelection() {
        if let hash = selectedHash, let commit = commits.first(where: { $0.hash == hash }) {
            selectedCommit = commit
            return
        }
        select(hash: commits.first?.hash)
    }

    private func loadDetail() {
        detailTask?.cancel()
        detailGeneration += 1
        let generation = detailGeneration
        changedFiles = []
        fileDiffs = []
        selectedFilePath = nil
        detailErrorText = nil
        guard let hash = selectedHash else {
            isLoadingDetail = false
            return
        }
        isLoadingDetail = true

        detailTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let files = try await self.logService.changedFiles(root: self.root, commit: hash)
                let diffs = try await self.diffService.commitDiff(root: self.root, commit: hash)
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

    private static func message(for error: Error) -> String {
        if let error = error as? GitError {
            return error.stderr.isEmpty ? "git の実行に失敗しました（終了コード \(error.exitCode)）。" : error.stderr
        }
        return String(describing: error)
    }
}
