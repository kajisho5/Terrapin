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
}
