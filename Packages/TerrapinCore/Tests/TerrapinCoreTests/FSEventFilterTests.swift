import XCTest
@testable import TerrapinCore

final class FSEventFilterTests: XCTestCase {
    func testWorkTreeIsAlwaysRelevant() {
        XCTAssertTrue(FSEventFilter.isRelevant(relativePath: "Sources/Cart/CartView.swift"))
        XCTAssertTrue(FSEventFilter.isRelevant(relativePath: "Package.lock"))
        XCTAssertTrue(FSEventFilter.isRelevant(relativePath: ".gitignore"))
        XCTAssertTrue(FSEventFilter.isRelevant(relativePath: ".github/workflows/ci.yml"))
        XCTAssertTrue(FSEventFilter.isRelevant(relativePath: ""))
    }

    func testOnlySelectedGitInternalsAreRelevant() {
        XCTAssertTrue(FSEventFilter.isRelevant(relativePath: ".git/HEAD"))
        XCTAssertTrue(FSEventFilter.isRelevant(relativePath: ".git/index"))
        XCTAssertTrue(FSEventFilter.isRelevant(relativePath: ".git/refs/heads/feature/cart-badge"))
        XCTAssertTrue(FSEventFilter.isRelevant(relativePath: ".git/MERGE_HEAD"))
        XCTAssertFalse(FSEventFilter.isRelevant(relativePath: ".git/index.lock"))
        XCTAssertFalse(FSEventFilter.isRelevant(relativePath: ".git/refs/heads/main.lock"))
        XCTAssertFalse(FSEventFilter.isRelevant(relativePath: ".git/objects/ab/cdef"))
        XCTAssertFalse(FSEventFilter.isRelevant(relativePath: ".git/logs/HEAD"))
        XCTAssertFalse(FSEventFilter.isRelevant(relativePath: ".git/COMMIT_EDITMSG"))
        XCTAssertFalse(FSEventFilter.isRelevant(relativePath: ".git"))
    }

    func testRelativePath() {
        XCTAssertEqual(FSEventFilter.relativePath(of: "/Users/sample/repo/a b/c.txt", root: "/Users/sample/repo"), "a b/c.txt")
        XCTAssertEqual(FSEventFilter.relativePath(of: "/private/tmp/repo/.git/index", root: "/tmp/repo"), ".git/index")
        XCTAssertEqual(FSEventFilter.relativePath(of: "/Users/sample/repo", root: "/Users/sample/repo"), "")
        XCTAssertNil(FSEventFilter.relativePath(of: "/Users/sample/repo2/x", root: "/Users/sample/repo"))
    }

    func testNeedsRefresh() {
        let root = "/Users/sample/repo"
        XCTAssertFalse(FSEventFilter.needsRefresh(eventPaths: [root + "/.git/objects/ab/cd", root + "/.git/index.lock"], root: root))
        XCTAssertTrue(FSEventFilter.needsRefresh(eventPaths: [root + "/.git/objects/ab/cd", root + "/.git/index"], root: root))
        XCTAssertTrue(FSEventFilter.needsRefresh(eventPaths: [root + "/ドキュメント/設計メモ.md"], root: root))
        XCTAssertFalse(FSEventFilter.needsRefresh(eventPaths: [], root: root))
    }
}
