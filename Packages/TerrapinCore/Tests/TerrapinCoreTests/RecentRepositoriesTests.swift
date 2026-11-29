import XCTest
@testable import TerrapinCore

final class RecentRepositoriesTests: XCTestCase {
    func testRecordPutsNewestFirst() {
        var sut = RecentRepositories(paths: [])
        sut.record("/Users/tester/sample-shop")
        sut.record("/Users/tester/garden-notes")
        XCTAssertEqual(sut.paths, ["/Users/tester/garden-notes", "/Users/tester/sample-shop"])
    }

    func testRecordingAgainMovesToFrontWithoutDuplicate() {
        var sut = RecentRepositories(paths: ["/w/a", "/w/b", "/w/c"])
        sut.record("/w/c")
        XCTAssertEqual(sut.paths, ["/w/c", "/w/a", "/w/b"])
        sut.record("/w/c/")
        XCTAssertEqual(sut.paths, ["/w/c", "/w/a", "/w/b"], "末尾の / の有無は同じものとして扱う")
    }

    func testLimitDropsOldest() {
        var sut = RecentRepositories(paths: [], limit: 3)
        for name in ["a", "b", "c", "d"] { sut.record("/w/\(name)") }
        XCTAssertEqual(sut.paths, ["/w/d", "/w/c", "/w/b"])
    }

    func testDefaultLimitIsTen() {
        var sut = RecentRepositories(paths: [])
        for index in 0..<15 { sut.record("/w/repo\(index)") }
        XCTAssertEqual(sut.paths.count, 10)
        XCTAssertEqual(sut.paths.first, "/w/repo14")
        XCTAssertEqual(sut.paths.last, "/w/repo5")
    }

    func testLoadingCleansStoredList() {
        let sut = RecentRepositories(paths: ["/w/a", "", "/w/b", "/w/a/", "/w/c", "/w/d"], limit: 3)
        XCTAssertEqual(sut.paths, ["/w/a", "/w/b", "/w/c"])
    }

    func testIgnoresEmptyPath() {
        var sut = RecentRepositories(paths: ["/w/a"])
        sut.record("")
        XCTAssertEqual(sut.paths, ["/w/a"])
    }

    func testZeroLimitKeepsNothing() {
        var sut = RecentRepositories(paths: ["/w/a"], limit: 0)
        sut.record("/w/b")
        XCTAssertEqual(sut.paths, [])
    }

    func testRemoveAll() {
        var sut = RecentRepositories(paths: ["/w/a", "/w/b"])
        sut.removeAll()
        XCTAssertEqual(sut.paths, [])
    }

    func testAvailableHidesMissingButKeepsThemStored() {
        let sut = RecentRepositories(paths: ["/w/a", "/Volumes/外付け/b", "/w/c"])
        let shown = sut.available { !$0.hasPrefix("/Volumes/") }
        XCTAssertEqual(shown, ["/w/a", "/w/c"])
        XCTAssertEqual(sut.paths.count, 3)
    }

    func testTitlesUseFolderName() {
        XCTAssertEqual(RecentRepositories.titles(for: ["/w/sample-shop", "/w/設計メモ"]), ["sample-shop", "設計メモ"])
    }

    func testTitlesDisambiguateSameFolderName() {
        let titles = RecentRepositories.titles(for: ["/w/work/app", "/w/private/app", "/w/notes"])
        XCTAssertEqual(titles, ["app — work", "app — private", "notes"])
    }
}
