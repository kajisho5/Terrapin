import XCTest
@testable import TerrapinCore

final class GitBinaryLocatorTests: XCTestCase {
    private func locator(existing: Set<String>, tools: Bool) -> GitBinaryLocator {
        GitBinaryLocator(isExecutable: { existing.contains($0) }, hasCommandLineTools: { tools })
    }

    func testUserPathWinsWhenItExists() {
        let sut = locator(existing: ["/custom/git", "/opt/homebrew/bin/git"], tools: true)
        XCTAssertEqual(sut.locate(userPath: "/custom/git"), "/custom/git")
    }

    func testMissingUserPathFallsBackInOrder() {
        let sut = locator(existing: ["/usr/local/bin/git", "/usr/bin/git"], tools: true)
        XCTAssertEqual(sut.locate(userPath: "/custom/git"), "/usr/local/bin/git")
    }

    func testSystemGitIsSkippedWithoutCommandLineTools() {
        XCTAssertNil(locator(existing: ["/usr/bin/git"], tools: false).locate())
        XCTAssertEqual(locator(existing: ["/usr/bin/git"], tools: true).locate(), "/usr/bin/git")
    }

    func testNothingFound() {
        XCTAssertNil(locator(existing: [], tools: true).locate(userPath: ""))
    }
}

final class WatchedFolderRulesTests: XCTestCase {
    func testAcceptsSiblings() {
        XCTAssertEqual(WatchedFolderRules.check(adding: "/Users/sample/Projects", existing: ["/Users/sample/Developer"]), .ok)
    }

    func testSimilarPrefixIsNotNested() {
        XCTAssertEqual(WatchedFolderRules.check(adding: "/Users/sample/Dev2", existing: ["/Users/sample/Dev"]), .ok)
    }

    func testDuplicateIgnoresTrailingSlash() {
        XCTAssertEqual(WatchedFolderRules.check(adding: "/Users/sample/Dev/", existing: ["/Users/sample/Dev"]), .duplicate)
    }

    func testNestedBothDirections() {
        XCTAssertEqual(WatchedFolderRules.check(adding: "/Users/sample/Dev/作業 フォルダ", existing: ["/Users/sample/Dev"]),
                       .insideExisting("/Users/sample/Dev"))
        XCTAssertEqual(WatchedFolderRules.check(adding: "/Users/sample", existing: ["/Users/sample/Dev"]),
                       .containsExisting("/Users/sample/Dev"))
    }

    func testRootIsRejected() {
        XCTAssertEqual(WatchedFolderRules.check(adding: "/", existing: []), .rootNotAllowed)
    }
}
