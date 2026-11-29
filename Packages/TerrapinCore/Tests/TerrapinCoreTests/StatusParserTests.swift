import XCTest
import TerrapinIPC
@testable import TerrapinCore

final class StatusParserTests: XCTestCase {
    private func data(_ records: [String]) -> Data {
        Data(records.map { $0 + "\0" }.joined().utf8)
    }

    func testBranchHeader() throws {
        let report = try StatusParser.parse(data(["# branch.oid 1234abcd", "# branch.head feature/cart-badge"]))
        XCTAssertEqual(report.branch, "feature/cart-badge")
        XCTAssertTrue(report.entries.isEmpty)
    }

    func testAheadBehindHeader() throws {
        let report = try StatusParser.parse(data([
            "# branch.oid 1234abcd", "# branch.head main", "# branch.upstream origin/main", "# branch.ab +2 -1",
        ]))
        XCTAssertEqual(report.ahead, 2)
        XCTAssertEqual(report.behind, 1)
    }

    func testNoUpstreamHasNoAheadBehind() throws {
        let report = try StatusParser.parse(data(["# branch.oid 1234abcd", "# branch.head main"]))
        XCTAssertNil(report.ahead)
        XCTAssertNil(report.behind)
    }

    func testMalformedAheadBehindIsAnError() {
        XCTAssertThrowsError(try StatusParser.parse(data(["# branch.ab 2 1"])))
        XCTAssertThrowsError(try StatusParser.parse(data(["# branch.ab +x -1"])))
    }

    func testSnapshotsDifferWhenOnlyAheadBehindChanges() {
        // 上流との差だけが変わっても「変わった」と扱い、拡張へ知らせる（ツールバーのメニューを新しくするため）。
        let before = RepoSnapshot(root: "/repo", branch: "main", badges: [:], inheritedDirectories: [:], ahead: 0, behind: 0)
        let after = RepoSnapshot(root: "/repo", branch: "main", badges: [:], inheritedDirectories: [:], ahead: 0, behind: 3)
        XCTAssertNotEqual(before, after)
        XCTAssertEqual(after, RepoSnapshot(root: "/repo", branch: "main", badges: [:], inheritedDirectories: [:], ahead: 0, behind: 3))
    }

    func testDetachedHeadHasNoBranch() throws {
        XCTAssertNil(try StatusParser.parse(data(["# branch.head (detached)"])).branch)
    }

    func testOrdinaryChanges() throws {
        let report = try StatusParser.parse(data([
            "1 .M N... 100644 100644 100644 aaaa bbbb Sources/Cart/CartView.swift",
            "1 A. N... 000000 100644 100644 0000 cccc Sources/Cart/BadgeLabel.swift",
            "1 D. N... 100644 000000 000000 dddd 0000 Sources/Legacy/OldCart.swift",
            "1 AM N... 000000 100644 100644 0000 eeee new and edited.txt",
        ]))
        XCTAssertEqual(report.entries.map(\.path), [
            "Sources/Cart/CartView.swift", "Sources/Cart/BadgeLabel.swift", "Sources/Legacy/OldCart.swift", "new and edited.txt",
        ])
        XCTAssertEqual(report.entries.map(\.state), [.modified, .added, .modified, .added])
        XCTAssertEqual(report.entries.map(\.xy), [".M", "A.", "D.", "AM"])
    }

    func testPathWithSpacesAndJapanese() throws {
        let report = try StatusParser.parse(data([
            "1 M. N... 100644 100644 100644 aaaa bbbb 作業 フォルダ/設計 メモ.md",
            "? scratch notes.txt",
        ]))
        XCTAssertEqual(report.entries[0].path, "作業 フォルダ/設計 メモ.md")
        XCTAssertEqual(report.entries[1], StatusEntry(path: "scratch notes.txt", state: .untracked, xy: "??"))
    }

    func testRenameConsumesOriginalPathRecord() throws {
        let report = try StatusParser.parse(data([
            "2 R. N... 100644 100644 100644 aaaa aaaa R100 docs/new name.md", "docs/old name.md",
            "? after.txt",
        ]))
        XCTAssertEqual(report.entries.count, 2)
        XCTAssertEqual(report.entries[0].path, "docs/new name.md")
        XCTAssertEqual(report.entries[0].originalPath, "docs/old name.md")
        XCTAssertEqual(report.entries[0].state, .modified)
        XCTAssertEqual(report.entries[1].path, "after.txt")
    }

    func testUnmergedIsConflict() throws {
        let report = try StatusParser.parse(data(["u UU N... 100644 100644 100644 100644 aaaa bbbb cccc Package.resolved"]))
        XCTAssertEqual(report.entries, [StatusEntry(path: "Package.resolved", state: .conflict, xy: "UU")])
    }

    func testUntrackedAndIgnoredDirectories() throws {
        let report = try StatusParser.parse(data(["? Tests/CartTests/", "! build/", "! .env"]))
        XCTAssertEqual(report.entries, [
            StatusEntry(path: "Tests/CartTests", state: .untracked, isDirectory: true, xy: "??"),
            StatusEntry(path: "build", state: .ignored, isDirectory: true, xy: "!!"),
            StatusEntry(path: ".env", state: .ignored, xy: "!!"),
        ])
    }

    func testDecomposedPathIsStoredComposed() throws {
        let decomposed = "\u{30C8}\u{3099}キュメント/a.md"   // ト + 濁点
        let report = try StatusParser.parse(data(["? " + decomposed]))
        XCTAssertEqual(Array(report.entries[0].path.unicodeScalars), Array("\u{30C9}キュメント/a.md".unicodeScalars))
    }

    func testBrokenRecordsThrow() {
        XCTAssertThrowsError(try StatusParser.parse(data(["1 .M N... 100644"])))
        XCTAssertThrowsError(try StatusParser.parse(data(["2 R. N... 100644 100644 100644 aaaa aaaa R100 only-new-name"])))
        XCTAssertThrowsError(try StatusParser.parse(data(["x unknown"])))
    }

    func testEmptyOutput() throws {
        XCTAssertEqual(try StatusParser.parse(Data()), StatusReport())
    }
}
