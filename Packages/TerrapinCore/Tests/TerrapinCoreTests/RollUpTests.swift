import XCTest
import TerrapinIPC
@testable import TerrapinCore

final class RollUpTests: XCTestCase {
    private func entry(_ path: String, _ state: BadgeState, dir: Bool = false) -> StatusEntry {
        StatusEntry(path: path, state: state, isDirectory: dir, xy: "..")
    }

    private func snapshot(tracked: [String], _ entries: [StatusEntry], propagateUntracked: Bool = true) -> RepoSnapshot {
        let result = RollUp.compute(tracked: tracked, entries: entries, propagateUntracked: propagateUntracked)
        return RepoSnapshot(root: "/repo", branch: "main", badges: result.badges, inheritedDirectories: result.inheritedDirectories)
    }

    func testAncestors() {
        XCTAssertEqual(RollUp.ancestors(of: "a/b/c.txt"), ["a/b", "a", ""])
        XCTAssertEqual(RollUp.ancestors(of: "c.txt"), [""])
        XCTAssertEqual(RollUp.ancestors(of: ""), [])
    }

    func testCleanRepository() {
        let sut = snapshot(tracked: ["README.md", "Sources/Cart/CartView.swift"], [])
        XCTAssertEqual(sut.badge(forRelativePath: ""), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: "Sources"), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: "Sources/Cart"), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: "Sources/Cart/CartView.swift"), .clean)
        XCTAssertFalse(sut.hasChanges)
    }

    func testEmptyRepositoryRootIsClean() {
        XCTAssertEqual(snapshot(tracked: [], []).badge(forRelativePath: ""), .clean)
    }

    func testModifiedPropagatesOnlyAlongItsPath() {
        let sut = snapshot(
            tracked: ["README.md", "Sources/Cart/CartView.swift", "Sources/Legacy/OldCart.swift", "Tests/A.swift"],
            [entry("Sources/Cart/CartView.swift", .modified)]
        )
        XCTAssertEqual(sut.badge(forRelativePath: "Sources/Cart/CartView.swift"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "Sources/Cart"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "Sources"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "Sources/Legacy"), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: "Tests"), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: "README.md"), .clean)
        XCTAssertTrue(sut.hasChanges)
    }

    func testHighestPriorityWinsRegardlessOfOrder() {
        let tracked = ["a/x.txt", "a/y.txt", "a/b/z.txt"]
        let entries = [entry("a/x.txt", .added), entry("a/b/z.txt", .conflict), entry("a/y.txt", .modified)]
        for order in [entries, entries.reversed()] {
            let sut = snapshot(tracked: tracked, Array(order))
            XCTAssertEqual(sut.badge(forRelativePath: "a/b"), .conflict)
            XCTAssertEqual(sut.badge(forRelativePath: "a"), .conflict)
            XCTAssertEqual(sut.badge(forRelativePath: ""), .conflict)
            XCTAssertEqual(sut.badge(forRelativePath: "a/x.txt"), .added)
            XCTAssertEqual(sut.badge(forRelativePath: "a/y.txt"), .modified)
        }
    }

    func testAddedDoesNotOverrideModifiedParent() {
        let sut = snapshot(tracked: ["a/x.txt", "a/y.txt"], [entry("a/x.txt", .modified), entry("a/y.txt", .added)])
        XCTAssertEqual(sut.badge(forRelativePath: "a"), .modified)
    }

    func testUntrackedPropagationSetting() {
        let tracked = ["README.md", "docs/guide.md"]
        let entries = [entry("docs/scratch notes.txt", .untracked)]
        let on = snapshot(tracked: tracked, entries, propagateUntracked: true)
        XCTAssertEqual(on.badge(forRelativePath: "docs"), .untracked)
        XCTAssertEqual(on.badge(forRelativePath: ""), .untracked)
        XCTAssertFalse(on.hasChanges)

        let off = snapshot(tracked: tracked, entries, propagateUntracked: false)
        XCTAssertEqual(off.badge(forRelativePath: "docs/scratch notes.txt"), .untracked)
        XCTAssertEqual(off.badge(forRelativePath: "docs"), .clean)
        XCTAssertEqual(off.badge(forRelativePath: ""), .clean)
    }

    func testUntrackedDirectoryIsInheritedByChildren() {
        let sut = snapshot(tracked: ["README.md"], [entry("Tests/CartTests", .untracked, dir: true)])
        XCTAssertEqual(sut.badge(forRelativePath: "Tests/CartTests"), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: "Tests/CartTests/BadgeLabelTests.swift"), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: "Tests/CartTests/deep/more/x.swift"), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: "Tests"), .untracked)
    }

    func testIgnoredNeverPropagatesButIsInherited() {
        let sut = snapshot(tracked: ["README.md", "app/main.swift"], [entry("app/build", .ignored, dir: true), entry(".env", .ignored)])
        XCTAssertEqual(sut.badge(forRelativePath: "app/build"), .ignored)
        XCTAssertEqual(sut.badge(forRelativePath: "app/build/out.o"), .ignored)
        XCTAssertEqual(sut.badge(forRelativePath: "app"), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: ".env"), .ignored)
    }

    func testUnknownPathsHaveNoBadge() {
        let sut = snapshot(tracked: ["README.md"], [])
        XCTAssertEqual(sut.badge(forRelativePath: "empty-folder"), .none)
        XCTAssertEqual(sut.badge(forRelativePath: ".git/config"), .none)
    }

    func testAbsolutePathLookup() {
        let sut = snapshot(tracked: ["作業 フォルダ/設計メモ.md"], [entry("作業 フォルダ/設計メモ.md", .modified)])
        XCTAssertEqual(sut.badge(forAbsolutePath: "/repo"), .modified)
        XCTAssertEqual(sut.badge(forAbsolutePath: "/repo/作業 フォルダ"), .modified)
        XCTAssertEqual(sut.badge(forAbsolutePath: "/repo/作業 フォルダ/設計メモ.md"), .modified)
        XCTAssertEqual(sut.badge(forAbsolutePath: "/repository/other"), .none)
        XCTAssertEqual(sut.badge(forAbsolutePath: "/elsewhere"), .none)
    }
}

final class RepositoryLocatorTests: XCTestCase {
    func testFindsNearestRoot() {
        let existing: Set<String> = ["/Users/sample/Dev/sample-shop/.git", "/Users/sample/Dev/sample-shop/vendor/lib/.git"]
        let exists: (String) -> Bool = { existing.contains($0) }
        XCTAssertEqual(RepositoryLocator.findRoot(for: "/Users/sample/Dev/sample-shop/Sources/Cart", exists: exists), "/Users/sample/Dev/sample-shop")
        XCTAssertEqual(RepositoryLocator.findRoot(for: "/Users/sample/Dev/sample-shop", exists: exists), "/Users/sample/Dev/sample-shop")
        XCTAssertEqual(RepositoryLocator.findRoot(for: "/Users/sample/Dev/sample-shop/vendor/lib/src", exists: exists), "/Users/sample/Dev/sample-shop/vendor/lib")
        XCTAssertNil(RepositoryLocator.findRoot(for: "/Users/sample/Dev", exists: exists))
        XCTAssertNil(RepositoryLocator.findRoot(for: "/", exists: exists))
    }
}

final class GitRunnerArgumentTests: XCTestCase {
    func testReadOnlyAddsNoOptionalLocksFirst() {
        XCTAssertEqual(GitRunner.fullArguments(["status"], readOnly: true),
                       ["--no-optional-locks", "-c", "core.quotepath=false", "-c", "core.precomposeunicode=true", "status"])
        XCTAssertEqual(GitRunner.fullArguments(["commit"], readOnly: false).first, "-c")
    }

    func testErrorClassification() {
        XCTAssertEqual(GitError.classify("fatal: not a git repository (or any of the parent directories): .git"), .notARepository)
        XCTAssertEqual(GitError.classify("fatal: Authentication failed for 'https://example.invalid/x.git/'"), .authenticationFailed)
        XCTAssertEqual(GitError.classify("fatal: Unable to create '/repo/.git/index.lock': File exists."), .indexLocked)
        XCTAssertEqual(GitError.classify("something else"), .other)
    }
}
