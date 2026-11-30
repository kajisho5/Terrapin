import XCTest
@testable import TerrapinCore

final class LogDisplayTests: XCTestCase {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private let ja = Locale(identifier: "ja_JP")
    private let en = Locale(identifier: "en_US")

    /// 東京時間で日時を作る。
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tokyo
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    // MARK: - 日時

    func testListDateTodayShowsTimeOnly() {
        let now = date(2026, 11, 29, 18, 0)
        XCTAssertEqual(LogDisplay.listDate(date(2026, 11, 29, 9, 5), now: now, locale: ja, timeZone: tokyo), "09:05")
        XCTAssertEqual(LogDisplay.listDate(date(2026, 11, 29, 0, 0), now: now, locale: en, timeZone: tokyo), "00:00")
    }

    func testListDateYesterdayJustBeforeMidnightIsNotToday() {
        let now = date(2026, 11, 29, 0, 10)
        XCTAssertEqual(LogDisplay.listDate(date(2026, 11, 28, 23, 59), now: now, locale: ja, timeZone: tokyo), "11月28日 23:59")
    }

    func testListDateThisYearShowsMonthDayAndTime() {
        let now = date(2026, 11, 29, 18, 0)
        XCTAssertEqual(LogDisplay.listDate(date(2026, 3, 4, 14, 7), now: now, locale: ja, timeZone: tokyo), "3月4日 14:07")
        XCTAssertEqual(LogDisplay.listDate(date(2026, 3, 4, 14, 7), now: now, locale: en, timeZone: tokyo), "Mar 4 14:07")
    }

    func testListDateOtherYearShowsDateOnly() {
        let now = date(2026, 1, 2, 9, 0)
        XCTAssertEqual(LogDisplay.listDate(date(2025, 12, 31, 23, 0), now: now, locale: ja, timeZone: tokyo), "2025年12月31日")
        XCTAssertEqual(LogDisplay.listDate(date(2025, 12, 31, 23, 0), now: now, locale: en, timeZone: tokyo), "Dec 31, 2025")
    }

    func testListDateUsesGivenTimeZone() {
        // 東京の 1 月 1 日 08:00 は UTC では前年の 12 月 31 日 23:00。
        let utc = TimeZone(identifier: "UTC")!
        let now = date(2026, 1, 1, 12, 0)
        XCTAssertEqual(LogDisplay.listDate(date(2026, 1, 1, 8, 0), now: now, locale: ja, timeZone: tokyo), "08:00")
        XCTAssertEqual(LogDisplay.listDate(date(2026, 1, 1, 8, 0), now: now, locale: ja, timeZone: utc), "2025年12月31日")
    }

    func testDayText() {
        XCTAssertEqual(LogDisplay.dayText(date(2026, 3, 2, 0, 0), locale: ja, timeZone: tokyo), "2026年3月2日")
    }

    func testFullDate() {
        XCTAssertEqual(LogDisplay.fullDate(date(2026, 3, 4, 14, 7, 9), locale: ja, timeZone: tokyo), "2026年3月4日 14:07:09")
    }

    // MARK: - 参照ラベル

    func testOrderedRefs() {
        let refs = [
            CommitRef(kind: .tag, name: "v0.1.0"),
            CommitRef(kind: .remoteBranch, name: "origin/main"),
            CommitRef(kind: .localBranch, name: "develop"),
            CommitRef(kind: .other, name: "refs/stash"),
            CommitRef(kind: .localBranch, name: "main", isCurrent: true),
            CommitRef(kind: .head, name: "HEAD"),
            CommitRef(kind: .localBranch, name: "feature/a"),
            CommitRef(kind: .tag, name: "v0.0.9"),
        ]
        XCTAssertEqual(
            LogDisplay.orderedRefs(refs).map(\.name),
            ["HEAD", "main", "develop", "feature/a", "origin/main", "v0.1.0", "v0.0.9", "refs/stash"]
        )
    }

    func testRefStyle() {
        XCTAssertEqual(LogDisplay.style(CommitRef(kind: .head, name: "HEAD")), .head)
        XCTAssertEqual(LogDisplay.style(CommitRef(kind: .localBranch, name: "main", isCurrent: true)), .currentBranch)
        XCTAssertEqual(LogDisplay.style(CommitRef(kind: .localBranch, name: "dev")), .localBranch)
        XCTAssertEqual(LogDisplay.style(CommitRef(kind: .remoteBranch, name: "origin/main")), .remoteBranch)
        XCTAssertEqual(LogDisplay.style(CommitRef(kind: .tag, name: "v1")), .tag)
        XCTAssertEqual(LogDisplay.style(CommitRef(kind: .other, name: "refs/stash")), .other)
    }

    // MARK: - 図

    func testGraphWidth() {
        XCTAssertEqual(LogDisplay.graphWidth(columnCount: 0, columnWidth: 12, padding: 4, maxWidth: 160), 20)
        XCTAssertEqual(LogDisplay.graphWidth(columnCount: 3, columnWidth: 12, padding: 4, maxWidth: 160), 44)
        XCTAssertEqual(LogDisplay.graphWidth(columnCount: 30, columnWidth: 12, padding: 4, maxWidth: 160), 160)
    }

    func testColorIndexCycles() {
        XCTAssertEqual((0..<10).map { LogDisplay.colorIndex(lane: $0, paletteCount: 8) }, [0, 1, 2, 3, 4, 5, 6, 7, 0, 1])
        XCTAssertEqual(LogDisplay.colorIndex(lane: -1, paletteCount: 8), 7)
        XCTAssertEqual(LogDisplay.colorIndex(lane: 5, paletteCount: 0), 0)
    }

    // MARK: - その他

    func testStatusMark() {
        XCTAssertEqual(
            [ChangedFile.Status.added, .modified, .deleted, .renamed, .copied, .typeChanged].map(LogDisplay.statusMark),
            ["A", "M", "D", "R", "C", "T"]
        )
    }

    func testQuery() {
        let plain = LogDisplay.query(scope: .current, searchText: "  ", searchField: .message, pageSize: 200, skip: 0)
        XCTAssertEqual(plain, LogQuery(scope: .head, maxCount: 200, skip: 0))

        let message = LogDisplay.query(scope: .all, searchText: " fix ", searchField: .message, pageSize: 200, skip: 400)
        XCTAssertEqual(message, LogQuery(scope: .all, maxCount: 200, skip: 400, messageSearch: "fix"))

        let author = LogDisplay.query(scope: .branch("origin/main"), searchText: "Test", searchField: .author, pageSize: 50, skip: 0)
        XCTAssertEqual(author, LogQuery(scope: .ref("origin/main"), maxCount: 50, authorSearch: "Test"))
    }

    func testQueryWithPathFilter() {
        let file = LogDisplay.query(
            scope: .branch("v0.1.0"), searchText: "", searchField: .message, pageSize: 200, skip: 0,
            pathFilter: LogPathFilter(path: "Sources/Cart/CartView.swift", isFolder: false)
        )
        XCTAssertEqual(file, LogQuery(scope: .ref("v0.1.0"), maxCount: 200, path: "Sources/Cart/CartView.swift", followsRenames: true))

        let folder = LogDisplay.query(
            scope: .current, searchText: " cart ", searchField: .message, pageSize: 200, skip: 200,
            pathFilter: LogPathFilter(path: "Sources/Cart", isFolder: true)
        )
        XCTAssertEqual(
            folder,
            LogQuery(scope: .head, maxCount: 200, skip: 200, messageSearch: "cart", path: "Sources/Cart", followsRenames: false)
        )
    }

    func testShortenedInMiddleKeepsShortNames() {
        XCTAssertEqual(LogDisplay.shortenedInMiddle("main", limit: 18), "main")
        XCTAssertEqual(LogDisplay.shortenedInMiddle("feature/payment", limit: 18), "feature/payment")
        XCTAssertEqual(LogDisplay.shortenedInMiddle("origin/feature/pay", limit: 18), "origin/feature/pay", "ちょうど上限")
        XCTAssertEqual(LogDisplay.shortenedInMiddle("", limit: 18), "")
    }

    func testShortenedInMiddleCutsLongNames() {
        let long = "feature/very-long-branch-name-for-payment"
        let short = LogDisplay.shortenedInMiddle(long, limit: 18)
        XCTAssertEqual(short, "feature/v…-payment")
        XCTAssertEqual(short.count, 18)
        // 上限が偶数・奇数のどちらでも、幅は上限を超えない。
        for limit in 3...45 {
            let result = LogDisplay.shortenedInMiddle(long, limit: limit)
            XCTAssertLessThanOrEqual(result.count, limit, "上限 \(limit): \(result)")
            if limit < long.count {
                XCTAssertTrue(result.contains("…"), "上限 \(limit): \(result)")
                XCTAssertTrue(long.hasPrefix(String(result.prefix { $0 != "…" })))
            } else {
                XCTAssertEqual(result, long)
            }
        }
    }

    /// 全角の文字は 2 と数える（見出しの幅が、半角の名前と同じくらいになるように）。
    func testShortenedInMiddleCountsWideCharactersAsTwo() {
        XCTAssertEqual(LogDisplay.shortenedInMiddle("支払い方法の選択画面", limit: 20), "支払い方法の選択画面", "幅 20 でちょうど")
        XCTAssertEqual(LogDisplay.shortenedInMiddle("支払い方法の選択画面を作り直す", limit: 18), "支払い方…作り直す")
        let mixed = LogDisplay.shortenedInMiddle("feature/checkout-支払い方法の選択画面-and-refactor", limit: 18)
        XCTAssertEqual(mixed, "feature/c…refactor")
        let width = mixed.reduce(0) { $0 + LogDisplay.columns(of: $1) }
        XCTAssertLessThanOrEqual(width, 18)
    }

    func testScopeBranchTitle() {
        let hash = String(repeating: "a", count: 40)
        let branches = BranchList(
            current: "main",
            local: [Branch(name: "feature/payment", fullName: "refs/heads/feature/payment", isRemote: false, commitHash: hash)],
            remote: [Branch(name: "origin/main", fullName: "refs/remotes/origin/main", isRemote: true, commitHash: hash)]
        )
        XCTAssertEqual(LogDisplay.scopeBranchTitle("refs/heads/feature/payment", branches: branches), "feature/payment")
        XCTAssertEqual(LogDisplay.scopeBranchTitle("refs/remotes/origin/main", branches: branches), "origin/main")
        XCTAssertEqual(LogDisplay.scopeBranchTitle("refs/tags/v0.2.0", branches: branches), "v0.2.0", "一覧に無いものは短い名前")
        XCTAssertEqual(LogDisplay.scopeBranchTitle(String(repeating: "b", count: 40), branches: branches), "bbbbbbbb")
    }

    func testExtraScopeTitle() {
        let hash = String(repeating: "a", count: 40)
        let branches = BranchList(
            current: "main",
            local: [Branch(name: "main", fullName: "refs/heads/main", isRemote: false, commitHash: hash)],
            remote: [Branch(name: "origin/main", fullName: "refs/remotes/origin/main", isRemote: true, commitHash: hash)]
        )
        // 選択肢にあるものは足さない。
        XCTAssertNil(LogDisplay.extraScopeTitle(.current, branches: branches))
        XCTAssertNil(LogDisplay.extraScopeTitle(.all, branches: branches))
        XCTAssertNil(LogDisplay.extraScopeTitle(.branch("refs/heads/main"), branches: branches))
        XCTAssertNil(LogDisplay.extraScopeTitle(.branch("refs/remotes/origin/main"), branches: branches))
        // タグ・ハッシュ・一覧に無いブランチは、短い名前で足す。
        XCTAssertEqual(LogDisplay.extraScopeTitle(.branch("refs/tags/v0.2.0"), branches: branches), "v0.2.0")
        XCTAssertEqual(LogDisplay.extraScopeTitle(.branch(String(repeating: "b", count: 40)), branches: branches), "bbbbbbbb")
        XCTAssertEqual(LogDisplay.extraScopeTitle(.branch("refs/heads/feature/cart-badge"), branches: branches), "feature/cart-badge")
        XCTAssertEqual(LogDisplay.extraScopeTitle(.branch("main"), branches: branches), "main")
        XCTAssertEqual(LogDisplay.extraScopeTitle(.branch("HEAD~2"), branches: branches), "HEAD~2")
        // 一覧の読み込み前は、ブランチでも足す（空の表示にしない）。
        XCTAssertEqual(LogDisplay.extraScopeTitle(.branch("refs/heads/main"), branches: BranchList()), "main")
    }

    func testShortRevision() {
        XCTAssertEqual(LogDisplay.shortRevision("refs/heads/feature/cart-badge"), "feature/cart-badge")
        XCTAssertEqual(LogDisplay.shortRevision("refs/remotes/origin/main"), "origin/main")
        XCTAssertEqual(LogDisplay.shortRevision("refs/tags/v0.1.0"), "v0.1.0")
        XCTAssertEqual(LogDisplay.shortRevision(String(repeating: "c", count: 64)), "cccccccc")
        // 完全でないハッシュや、16 進数でない 40 文字はそのまま。
        XCTAssertEqual(LogDisplay.shortRevision("abc1234"), "abc1234")
        XCTAssertEqual(LogDisplay.shortRevision(String(repeating: "z", count: 40)), String(repeating: "z", count: 40))
        XCTAssertEqual(LogDisplay.shortRevision("HEAD"), "HEAD")
    }

    func testIsFiltering() {
        XCTAssertFalse(LogDisplay.isFiltering(searchText: ""))
        XCTAssertFalse(LogDisplay.isFiltering(searchText: " \n"))
        XCTAssertTrue(LogDisplay.isFiltering(searchText: "カート"))
    }

    private func commit(_ hash: String, subject: String = "s", body: String = "") -> Commit {
        Commit(
            hash: hash, shortHash: String(hash.prefix(7)), authorName: "A", authorEmail: "a@example.invalid",
            authorDate: Date(timeIntervalSince1970: 0), subject: subject, body: body
        )
    }

    func testAppendingPageSkipsDuplicates() {
        let merged = LogDisplay.appendingPage([commit("a"), commit("b")], [commit("b"), commit("c"), commit("c")])
        XCTAssertEqual(merged.map(\.hash), ["a", "b", "c"])
    }

    func testShouldLoadMore() {
        XCTAssertFalse(LogDisplay.shouldLoadMore(visibleIndex: 0, count: 200, hasMore: true))
        XCTAssertTrue(LogDisplay.shouldLoadMore(visibleIndex: 180, count: 200, hasMore: true))
        XCTAssertTrue(LogDisplay.shouldLoadMore(visibleIndex: 199, count: 200, hasMore: true))
        XCTAssertFalse(LogDisplay.shouldLoadMore(visibleIndex: 199, count: 200, hasMore: false))
        XCTAssertFalse(LogDisplay.shouldLoadMore(visibleIndex: 0, count: 0, hasMore: true))
    }

    func testFullMessage() {
        XCTAssertEqual(LogDisplay.fullMessage(commit("a", subject: "件名")), "件名")
        XCTAssertEqual(LogDisplay.fullMessage(commit("a", subject: "件名", body: "本文\n2 行目")), "件名\n\n本文\n2 行目")
    }

    func testScopeChoiceQueryScope() {
        XCTAssertEqual(LogScopeChoice.current.queryScope, .head)
        XCTAssertEqual(LogScopeChoice.all.queryScope, .all)
        XCTAssertEqual(LogScopeChoice.branch("dev").queryScope, .ref("dev"))
    }
    // MARK: - 絞り込み

    private var tokyoCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tokyo
        return calendar
    }

    func testQueryWithFilter() {
        let start = date(2026, 3, 10, 15, 0)
        let end = date(2026, 3, 12, 9, 30)
        let filter = LogFilter(author: "  Sample Dev ", startDay: start, endDay: end, hidesMerges: true, firstParentOnly: true)
        let query = LogDisplay.query(
            scope: .all, searchText: "cart", searchField: .message, pageSize: 200, skip: 0, filter: filter, calendar: tokyoCalendar
        )
        XCTAssertEqual(query, LogQuery(
            scope: .all, maxCount: 200, messageSearch: "cart", authorSearch: "Sample Dev",
            since: date(2026, 3, 10, 0, 0), until: date(2026, 3, 12, 23, 59, 59),
            excludesMerges: true, firstParentOnly: true
        ))
        XCTAssertTrue(filter.isActive)
        XCTAssertFalse(LogFilter(author: " ").isActive)
        XCTAssertTrue(LogFilter(firstParentOnly: true).isActive)

        // 検索欄の作者は、絞り込みの作者より優先する。
        let author = LogDisplay.query(
            scope: .current, searchText: "Test", searchField: .author, pageSize: 50, skip: 0,
            filter: LogFilter(author: "other"), calendar: tokyoCalendar
        )
        XCTAssertEqual(author.authorSearch, "Test")
    }

    func testQueryForHashAndPathSearch() {
        let hash = LogDisplay.query(scope: .all, searchText: " 1a2b3c4 ", searchField: .hash, pageSize: 200, skip: 400)
        XCTAssertEqual(hash, LogQuery(scope: .ref("1a2b3c4"), maxCount: 200, skip: 0, noWalk: true))

        let path = LogDisplay.query(scope: .current, searchText: "Cart", searchField: .path, pageSize: 200, skip: 0)
        XCTAssertEqual(path, LogQuery(scope: .head, maxCount: 200, pathSearch: "Cart"))

        // パスで絞っているときは、変更パスの検索をしない。
        let filtered = LogDisplay.query(
            scope: .current, searchText: "Cart", searchField: .path, pageSize: 200, skip: 0,
            pathFilter: LogPathFilter(path: "Sources", isFolder: true)
        )
        XCTAssertEqual(filtered, LogQuery(scope: .head, maxCount: 200, path: "Sources", followsRenames: false))
    }

    func testQueryForContentSearch() {
        let occurrences = LogDisplay.query(scope: .all, searchText: " applyCoupon ", searchField: .addedOrRemovedText, pageSize: 200, skip: 0)
        XCTAssertEqual(occurrences, LogQuery(scope: .all, maxCount: 200, contentSearch: "applyCoupon", contentSearchKind: .occurrences))
        // 変更の中身の検索は、パスで絞った履歴とも組み合わせられる。
        let changedLines = LogDisplay.query(
            scope: .current, searchText: "apply.*", searchField: .changedLines, pageSize: 200, skip: 200,
            pathFilter: LogPathFilter(path: "Cart.swift", isFolder: false), ignoresCase: false
        )
        XCTAssertEqual(changedLines, LogQuery(
            scope: .head, maxCount: 200, skip: 200, path: "Cart.swift", ignoresCase: false,
            contentSearch: "apply.*", contentSearchKind: .changedLines
        ))
        XCTAssertTrue(LogSearchField.addedOrRemovedText.searchesContent)
        XCTAssertTrue(LogSearchField.changedLines.searchesContent)
        XCTAssertFalse(LogSearchField.path.searchesContent)
        XCTAssertNil(LogDisplay.searchProblem("(", field: .changedLines), "正規表現の誤りはそのまま渡し、失敗の理由を出す")
    }

    func testDayRange() {
        let noon = date(2026, 3, 10, 12, 0)
        let range = LogDisplay.dayRange(start: noon, end: noon, calendar: tokyoCalendar)
        XCTAssertEqual(range.since, date(2026, 3, 10, 0, 0))
        XCTAssertEqual(range.until, date(2026, 3, 10, 23, 59, 59))
        let open = LogDisplay.dayRange(start: nil, end: nil, calendar: tokyoCalendar)
        XCTAssertNil(open.since)
        XCTAssertNil(open.until)
    }

    func testSearchProblem() {
        XCTAssertNil(LogDisplay.searchProblem("", field: .hash))
        XCTAssertNil(LogDisplay.searchProblem("1a2B", field: .hash))
        XCTAssertNotNil(LogDisplay.searchProblem("1a2", field: .hash))
        XCTAssertNotNil(LogDisplay.searchProblem("main", field: .hash))
        XCTAssertNil(LogDisplay.searchProblem("main", field: .message))
    }

    func testCommitterComparison() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let commit = Commit(
            hash: String(repeating: "a", count: 40), shortHash: "aaaaaaa", authorName: "Sample Dev",
            authorEmail: "dev@example.invalid", authorDate: date, subject: "件名"
        )
        let same = CommitDetail(committerName: "Sample Dev", committerEmail: "dev@example.invalid", committerDate: date, message: "件名")
        XCTAssertFalse(LogDisplay.committerDiffers(commit, same))
        XCTAssertFalse(LogDisplay.commitDateDiffers(commit, same))
        let other = CommitDetail(
            committerName: "Test User", committerEmail: "dev@example.invalid", committerDate: date.addingTimeInterval(60), message: ""
        )
        XCTAssertTrue(LogDisplay.committerDiffers(commit, other))
        XCTAssertTrue(LogDisplay.commitDateDiffers(commit, other))
        let otherEmail = CommitDetail(committerName: "Sample Dev", committerEmail: "ci@example.invalid", committerDate: date, message: "")
        XCTAssertTrue(LogDisplay.committerDiffers(commit, otherEmail))
    }

    func testComparisonOrder() {
        let order = LogDisplay.comparisonOrder(("new", 1), ("old", 5))
        XCTAssertEqual(order.base, "old")
        XCTAssertEqual(order.target, "new")
        let reversed = LogDisplay.comparisonOrder(("old", 5), ("new", 1))
        XCTAssertEqual(reversed.base, "old")
        XCTAssertEqual(reversed.target, "new")
    }
}
