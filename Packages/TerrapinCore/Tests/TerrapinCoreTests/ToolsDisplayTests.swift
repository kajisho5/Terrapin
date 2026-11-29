import XCTest
@testable import TerrapinCore

final class ToolsDisplayTests: XCTestCase {
    private func line(_ number: Int, commit: String, author: String = "sample-user") -> BlameLine {
        BlameLine(
            lineNumber: number, text: "line \(number)", commit: commit, authorName: author, authorEmail: "a@example.com",
            authorDate: Date(timeIntervalSince1970: 1_700_000_000), summary: "件名",
            originalPath: "a.txt", originalLineNumber: number
        )
    }

    private let aaa = String(repeating: "a", count: 40)
    private let bbb = String(repeating: "b", count: 40)
    private let zero = String(repeating: "0", count: 40)

    func testRowsGroupConsecutiveCommits() {
        let lines = [line(1, commit: aaa), line(2, commit: aaa), line(3, commit: bbb), line(4, commit: aaa)]
        let rows = BlameDisplay.rows(lines)
        XCTAssertEqual(rows.map(\.showsHeader), [true, false, true, true])
        XCTAssertEqual(rows.map(\.shade), [0, 0, 1, 0])
        XCTAssertEqual(rows[0].groupLength, 2)
        XCTAssertEqual(rows[2].groupLength, 1)
        XCTAssertEqual(rows.map(\.index), [0, 1, 2, 3])
    }

    func testRowsEmptyAndSingle() {
        XCTAssertEqual(BlameDisplay.rows([]), [])
        XCTAssertEqual(BlameDisplay.rows([line(1, commit: aaa)]).count, 1)
    }

    func testUncommittedLine() {
        let uncommitted = line(1, commit: zero)
        XCTAssertEqual(BlameDisplay.shortHash(uncommitted), "未コミット")
        XCTAssertEqual(BlameDisplay.authorText(uncommitted), "")
        XCTAssertNil(BlameDisplay.parentRevision(of: uncommitted))
        XCTAssertEqual(BlameDisplay.shortHash(line(1, commit: aaa)), "aaaaaaaa")
        XCTAssertEqual(BlameDisplay.parentRevision(of: line(1, commit: aaa)), aaa + "^")
    }

    func testDateTextUsesGivenTimeZone() {
        let date = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14 22:13:20 UTC
        XCTAssertEqual(BlameDisplay.dateText(date, timeZone: TimeZone(identifier: "UTC")!), "2023-11-14")
        XCTAssertEqual(BlameDisplay.dateText(date, timeZone: TimeZone(identifier: "Asia/Tokyo")!), "2023-11-15")
    }

    func testExportFileName() {
        XCTAssertEqual(ExportDisplay.defaultFileName(repositoryName: "sample-shop", revision: "HEAD", format: .zip), "sample-shop.zip")
        XCTAssertEqual(
            ExportDisplay.defaultFileName(repositoryName: "sample-shop", revision: "release/1.0", format: .tarGz),
            "sample-shop-release-1.0.tar.gz"
        )
    }

    func testReplacingExtension() {
        XCTAssertEqual(ExportDisplay.replacingExtension(path: "/tmp/a.zip", format: .tarGz), "/tmp/a.tar.gz")
        XCTAssertEqual(ExportDisplay.replacingExtension(path: "/tmp/a.tar.gz", format: .zip), "/tmp/a.zip")
        XCTAssertEqual(ExportDisplay.replacingExtension(path: "/tmp/a", format: .zip), "/tmp/a.zip")
    }

    func testPatchRangeAndStopText() {
        XCTAssertEqual(PatchDisplay.rangeIncluding(commit: "abc"), .commits(from: "abc^", to: "HEAD"))
        XCTAssertEqual(
            PatchDisplay.stopText(MailboxStop(message: "", patchNumber: 2, patchCount: 3)), "3 件中 2 件目のパッチで止まりました。"
        )
        XCTAssertEqual(PatchDisplay.stopText(MailboxStop(message: "", patchNumber: nil, patchCount: nil)), "パッチの取り込みが途中で止まっています。")
        XCTAssertEqual(PatchDisplay.fileName("/tmp/out/0001-sample.patch"), "0001-sample.patch")
    }

    func testBisectProgressText() {
        XCTAssertEqual(BisectDisplay.progressText(revisionsLeft: 7, estimatedSteps: 3), "あと約 3 回で見つかります（候補はあと 7 件）")
    }
}
