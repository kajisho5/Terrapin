import XCTest
@testable import TerrapinCore

/// 統計の集計のテスト。名前はすべて架空。
final class LogStatsTests: XCTestCase {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    /// 月曜始まりの、東京時間のカレンダー。
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tokyo
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func testParseShortlog() throws {
        let data = Data((
            "    12\tTest User <test@example.invalid>\n"
                + "     3\tSample Dev <dev@example.invalid>\n"
                + "     1\t開発 <太郎> <taro@example.invalid>\n"
                + "     1\tNo Mail\n"
        ).utf8)
        XCTAssertEqual(try LogStats.parseShortlog(data), [
            AuthorCommitCount(name: "Test User", email: "test@example.invalid", count: 12),
            AuthorCommitCount(name: "Sample Dev", email: "dev@example.invalid", count: 3),
            AuthorCommitCount(name: "開発 <太郎>", email: "taro@example.invalid", count: 1),
            AuthorCommitCount(name: "No Mail", email: "", count: 1),
        ])
        XCTAssertEqual(try LogStats.parseShortlog(Data()), [])
        XCTAssertThrowsError(try LogStats.parseShortlog(Data("abc\tTest User <t@example.invalid>\n".utf8)))
        XCTAssertThrowsError(try LogStats.parseShortlog(Data("no tab here\n".utf8)))
    }

    /// 変更の中身で絞った統計に使う、作者の並びの数え方。件数の多い順、同じ件数なら名前の順。
    func testCountAuthors() throws {
        let data = Data((
            "Sample Dev\u{0}dev@example.invalid\u{0}\n"
                + "Test User\u{0}test@example.invalid\u{0}\n"
                + "Kana Sample\u{0}kana@example.invalid\u{0}\n"
                + "Test User\u{0}test@example.invalid\u{0}\n"
        ).utf8)
        XCTAssertEqual(try LogStats.countAuthors(data), [
            AuthorCommitCount(name: "Test User", email: "test@example.invalid", count: 2),
            AuthorCommitCount(name: "Kana Sample", email: "kana@example.invalid", count: 1),
            AuthorCommitCount(name: "Sample Dev", email: "dev@example.invalid", count: 1),
        ])
        XCTAssertEqual(try LogStats.countAuthors(Data()), [])
        XCTAssertThrowsError(try LogStats.countAuthors(Data("Test User\u{0}".utf8)))
    }

    func testParseTimestamps() throws {
        XCTAssertEqual(
            try LogStats.parseTimestamps(Data("1700000060\n1700000000\n".utf8)),
            [Date(timeIntervalSince1970: 1_700_000_060), Date(timeIntervalSince1970: 1_700_000_000)]
        )
        XCTAssertEqual(try LogStats.parseTimestamps(Data()), [])
        XCTAssertThrowsError(try LogStats.parseTimestamps(Data("x\n".utf8)))
    }

    func testWeeklyCountsFillsEmptyWeeks() {
        // 2026-03-02 は月曜。
        let dates = [
            date(2026, 3, 2), date(2026, 3, 8, 23),   // 同じ週（月曜と日曜の夜）
            date(2026, 3, 23),                        // 2 週あけた週
        ]
        XCTAssertEqual(LogStats.weeklyCounts(dates.reversed(), calendar: calendar), [
            WeeklyCommitCount(weekStart: date(2026, 3, 2, 0), count: 2),
            WeeklyCommitCount(weekStart: date(2026, 3, 9, 0), count: 0),
            WeeklyCommitCount(weekStart: date(2026, 3, 16, 0), count: 0),
            WeeklyCommitCount(weekStart: date(2026, 3, 23, 0), count: 1),
        ])
        XCTAssertEqual(LogStats.weeklyCounts([], calendar: calendar), [])
    }

    func testWeeklyCountsAcrossYearBoundary() {
        let dates = [date(2025, 12, 31), date(2026, 1, 2), date(2026, 1, 6)]
        XCTAssertEqual(LogStats.weeklyCounts(dates, calendar: calendar), [
            WeeklyCommitCount(weekStart: date(2025, 12, 29, 0), count: 2),
            WeeklyCommitCount(weekStart: date(2026, 1, 5, 0), count: 1),
        ])
    }

    func testWeeklyCountsWithSundayStart() {
        var sunday = calendar
        sunday.firstWeekday = 1
        // 2026-03-08 は日曜。月曜始まりなら前の週、日曜始まりなら次の週になる。
        let counts = LogStats.weeklyCounts([date(2026, 3, 7), date(2026, 3, 8)], calendar: sunday)
        XCTAssertEqual(counts.map(\.count), [1, 1])
        XCTAssertEqual(counts.first?.weekStart, date(2026, 3, 1, 0))
    }

    func testBarFraction() {
        XCTAssertEqual(LogStats.barFraction(5, maximum: 10), 0.5)
        XCTAssertEqual(LogStats.barFraction(10, maximum: 10), 1)
        XCTAssertEqual(LogStats.barFraction(0, maximum: 10), 0)
        XCTAssertEqual(LogStats.barFraction(3, maximum: 0), 0)
        XCTAssertEqual(LogStats.barFraction(12, maximum: 10), 1)
    }
}
