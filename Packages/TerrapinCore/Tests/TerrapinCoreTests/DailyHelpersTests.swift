import XCTest
@testable import TerrapinCore

final class DailyHelpersTests: XCTestCase {
    func testLooksLikeGitURL() {
        XCTAssertTrue(CloneURL.looksLikeGitURL("https://example.invalid/sample-shop/cart.git"))
        XCTAssertTrue(CloneURL.looksLikeGitURL("  https://example.invalid/sample-shop/cart \n"))
        XCTAssertTrue(CloneURL.looksLikeGitURL("git@example.invalid:sample-shop/cart.git"))
        XCTAssertTrue(CloneURL.looksLikeGitURL("git@example.invalid:cart"))
        XCTAssertTrue(CloneURL.looksLikeGitURL("ssh://git@example.invalid:2222/sample-shop/cart"))
        XCTAssertTrue(CloneURL.looksLikeGitURL("git://example.invalid/cart"))
        XCTAssertTrue(CloneURL.looksLikeGitURL("/srv/repos/cart.git"))
        XCTAssertFalse(CloneURL.looksLikeGitURL(""))
        XCTAssertFalse(CloneURL.looksLikeGitURL("hello world"))
        XCTAssertFalse(CloneURL.looksLikeGitURL("https://"))
        XCTAssertFalse(CloneURL.looksLikeGitURL("https://example.invalid/a b"))
        XCTAssertFalse(CloneURL.looksLikeGitURL("user@example.invalid"))
        XCTAssertFalse(CloneURL.looksLikeGitURL(".git"))
        XCTAssertFalse(CloneURL.looksLikeGitURL("cart.git"))
    }

    func testClipboardCandidate() {
        XCTAssertEqual(CloneURL.candidate(fromClipboard: " https://example.invalid/a/b.git\n"), "https://example.invalid/a/b.git")
        XCTAssertNil(CloneURL.candidate(fromClipboard: "メモ"))
        XCTAssertNil(CloneURL.candidate(fromClipboard: nil))
    }

    func testDefaultFolderName() {
        XCTAssertEqual(CloneURL.defaultFolderName(for: "https://example.invalid/sample-shop/cart.git"), "cart")
        XCTAssertEqual(CloneURL.defaultFolderName(for: "https://example.invalid/sample-shop/cart/"), "cart")
        XCTAssertEqual(CloneURL.defaultFolderName(for: "git@example.invalid:sample-shop/cart.git"), "cart")
        XCTAssertEqual(CloneURL.defaultFolderName(for: "git@example.invalid:cart.git"), "cart")
        XCTAssertEqual(CloneURL.defaultFolderName(for: "ssh://git@example.invalid:2222/sample-shop/my.app.git"), "my.app")
        XCTAssertEqual(CloneURL.defaultFolderName(for: "/srv/repos/ショップ.git"), "ショップ")
        XCTAssertEqual(CloneURL.defaultFolderName(for: "  https://example.invalid/x/y.GIT  "), "y")
        XCTAssertNil(CloneURL.defaultFolderName(for: ""))
        XCTAssertNil(CloneURL.defaultFolderName(for: "https://example.invalid/.."))
        XCTAssertNil(CloneURL.defaultFolderName(for: ".git"))
    }

    func testUsableFolderName() {
        XCTAssertTrue(CloneURL.isUsableFolderName("cart"))
        XCTAssertFalse(CloneURL.isUsableFolderName(""))
        XCTAssertFalse(CloneURL.isUsableFolderName("  "))
        XCTAssertFalse(CloneURL.isUsableFolderName(".."))
        XCTAssertFalse(CloneURL.isUsableFolderName("a/b"))
    }

    func testIgnoreCandidatesForFile() {
        let list = IgnorePatterns.candidates(forRelativePath: "build/output.log", isDirectory: false)
        XCTAssertEqual(list.map(\.pattern), ["output.log", "*.log", "/build/"])
        XCTAssertEqual(list.map(\.kind), [.fileName, .fileExtension, .folder])
    }

    func testIgnoreCandidatesForTopLevelFileWithoutExtension() {
        let list = IgnorePatterns.candidates(forRelativePath: "Makefile", isDirectory: false)
        XCTAssertEqual(list.map(\.pattern), ["Makefile"])
        let dot = IgnorePatterns.candidates(forRelativePath: ".env", isDirectory: false)
        XCTAssertEqual(dot.map(\.pattern), [".env"])
    }

    func testIgnoreCandidatesForDirectory() {
        let list = IgnorePatterns.candidates(forRelativePath: "Sources/DerivedData/", isDirectory: true)
        XCTAssertEqual(list.map(\.pattern), ["/Sources/DerivedData/", "DerivedData/"])
        XCTAssertEqual(IgnorePatterns.candidates(forRelativePath: "build", isDirectory: true).map(\.pattern), ["/build/"])
        XCTAssertTrue(IgnorePatterns.candidates(forRelativePath: "", isDirectory: true).isEmpty)
    }

    func testEscape() {
        XCTAssertEqual(IgnorePatterns.escape("a*b?c[1]"), "a\\*b\\?c\\[1\\]")
        XCTAssertEqual(IgnorePatterns.escape("#memo.txt"), "\\#memo.txt")
        XCTAssertEqual(IgnorePatterns.escape("!keep"), "\\!keep")
        XCTAssertEqual(IgnorePatterns.escape("back\\slash"), "back\\\\slash")
        XCTAssertEqual(IgnorePatterns.escape("end "), "end\\ ")
        XCTAssertEqual(IgnorePatterns.escape("日本語 メモ.txt"), "日本語 メモ.txt")
        let list = IgnorePatterns.candidates(forRelativePath: "out/a[1].tmp", isDirectory: false)
        XCTAssertEqual(list.first?.pattern, "a\\[1\\].tmp")
    }

    func testRevertTargets() {
        let entries = [
            StatusEntry(path: "src/a.swift", state: .modified, xy: ".M"),
            StatusEntry(path: "src/b.swift", state: .added, xy: "A."),
            StatusEntry(path: "src/new.swift", state: .untracked, xy: "??"),
            StatusEntry(path: "src/build", state: .ignored, isDirectory: true, xy: "!!"),
            StatusEntry(path: "srcx/c.swift", state: .modified, xy: ".M"),
            StatusEntry(path: "README.md", state: .conflict, xy: "UU"),
        ]
        XCTAssertEqual(RevertTargets.changedEntries(selected: ["src"], entries: entries).map(\.path), ["src/a.swift", "src/b.swift"])
        XCTAssertEqual(RevertTargets.changedEntries(selected: ["src/"], entries: entries).map(\.path), ["src/a.swift", "src/b.swift"])
        XCTAssertEqual(RevertTargets.changedEntries(selected: ["src/new.swift"], entries: entries).map(\.path), [])
        XCTAssertEqual(
            RevertTargets.changedEntries(selected: [""], entries: entries).map(\.path),
            ["README.md", "src/a.swift", "src/b.swift", "srcx/c.swift"]
        )
        XCTAssertEqual(
            RevertTargets.changedEntries(selected: ["src/a.swift", "src"], entries: entries).map(\.path),
            ["src/a.swift", "src/b.swift"]
        )
    }
}
