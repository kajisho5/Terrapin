import XCTest
@testable import TerrapinCore

final class RefNamesTests: XCTestCase {
    private func problem(_ name: String, _ kind: RefNameKind = .branch, existing: [String] = []) -> RefNameProblem? {
        RefNameValidator.problem(name, kind: kind, existing: existing)
    }

    func testAcceptsOrdinaryNames() {
        XCTAssertNil(problem("feature/cart-badge"))
        XCTAssertNil(problem("fix_123"))
        XCTAssertNil(problem("日本語/ブランチ"))
        XCTAssertNil(problem("v1.2.0", .tag))
        XCTAssertNil(problem("upstream", .remote))
        XCTAssertNil(problem("a.b/c.d"))
    }

    func testRejectsEmptyAndWhitespace() {
        XCTAssertEqual(problem(""), .empty)
        XCTAssertEqual(problem("feature cart"), .whitespace)
        XCTAssertEqual(problem("feature\tcart"), .whitespace)
        XCTAssertEqual(problem("feature\ncart"), .whitespace)
        XCTAssertEqual(problem("feature\u{3000}cart"), .whitespace)
    }

    func testRejectsControlCharacters() {
        XCTAssertEqual(problem("feature\u{1}cart"), .controlCharacter)
        XCTAssertEqual(problem("feature\u{7F}"), .controlCharacter)
    }

    func testRejectsForbiddenCharacters() {
        for character in ["~", "^", ":", "?", "*", "[", "\\"] {
            XCTAssertEqual(problem("a" + character + "b"), .forbiddenCharacter(Character(character)), character)
        }
    }

    func testRejectsGitFormatRules() {
        XCTAssertEqual(problem("-feature"), .startsWithDash)
        XCTAssertEqual(problem("-v1", .tag), .startsWithDash)
        XCTAssertEqual(problem("@"), .onlyAt)
        XCTAssertEqual(problem("a@{1}"), .atBrace)
        XCTAssertEqual(problem("a..b"), .doubleDot)
        XCTAssertEqual(problem("/feature"), .slashAtEdge)
        XCTAssertEqual(problem("feature/"), .slashAtEdge)
        XCTAssertEqual(problem("feature//cart"), .doubleSlash)
        XCTAssertEqual(problem(".hidden"), .componentStartsWithDot)
        XCTAssertEqual(problem("feature/.cart"), .componentStartsWithDot)
        XCTAssertEqual(problem("feature.lock"), .endsWithLock)
        XCTAssertEqual(problem("feature.lock/cart"), .endsWithLock)
        XCTAssertEqual(problem("feature."), .endsWithDot)
    }

    func testHeadIsReservedOnlyForBranches() {
        XCTAssertEqual(problem("HEAD"), .reserved("HEAD"))
        XCTAssertNil(problem("HEAD", .tag))
    }

    func testDetectsExistingNames() {
        let existing = ["main", "feature/cart-badge", "release"]
        XCTAssertEqual(problem("main", existing: existing), .alreadyExists("main"))
        XCTAssertEqual(problem("Main", existing: existing), .differsOnlyInCase("main"))
        XCTAssertEqual(problem("feature", existing: existing), .conflictsWith("feature/cart-badge"))
        XCTAssertEqual(problem("release/1.0", existing: existing), .conflictsWith("release"))
        XCTAssertNil(problem("feature-x", existing: existing))
        XCTAssertNil(problem("feature/cart", existing: existing))
    }

    func testRemoteNamesSkipFolderConflict() {
        XCTAssertNil(problem("origin/mirror", .remote, existing: ["origin"]))
        XCTAssertEqual(problem("origin", .remote, existing: ["origin"]), .alreadyExists("origin"))
    }

    func testEveryProblemHasMessage() {
        let problems: [RefNameProblem] = [
            .empty, .whitespace, .controlCharacter, .forbiddenCharacter("~"), .startsWithDash, .onlyAt, .atBrace,
            .doubleDot, .slashAtEdge, .doubleSlash, .componentStartsWithDot, .endsWithLock, .endsWithDot,
            .reserved("HEAD"), .alreadyExists("main"), .differsOnlyInCase("main"), .conflictsWith("main"),
        ]
        for item in problems { XCTAssertFalse(item.message.isEmpty) }
    }

    func testSplitRemoteBranchUsesLongestRemote() {
        let remotes = ["origin", "team/mirror"]
        XCTAssertEqual(
            RefNames.splitRemoteBranch("origin/feature/cart-badge", remotes: remotes),
            RemoteBranchName(remote: "origin", branch: "feature/cart-badge")
        )
        XCTAssertEqual(
            RefNames.splitRemoteBranch("team/mirror/main", remotes: remotes + ["team"]),
            RemoteBranchName(remote: "team/mirror", branch: "main")
        )
        XCTAssertNil(RefNames.splitRemoteBranch("upstream/main", remotes: remotes))
        XCTAssertNil(RefNames.splitRemoteBranch("origin/", remotes: remotes))
    }

    func testFilterMatchesAllWordsIgnoringCase() {
        let names = ["main", "feature/cart-badge", "feature/Cart-total", "fix/login"]
        XCTAssertEqual(RefNames.filtered(names, by: "", name: { $0 }), names)
        XCTAssertEqual(RefNames.filtered(names, by: "  ", name: { $0 }), names)
        XCTAssertEqual(RefNames.filtered(names, by: "CART", name: { $0 }), ["feature/cart-badge", "feature/Cart-total"])
        XCTAssertEqual(RefNames.filtered(names, by: "cart badge", name: { $0 }), ["feature/cart-badge"])
        XCTAssertEqual(RefNames.filtered(names, by: "nothing", name: { $0 }), [])
    }

    func testShortHashAndAheadBehindText() {
        XCTAssertEqual(RefNames.shortHash("0123456789abcdef"), "01234567")
        XCTAssertEqual(RefNames.shortHash("abc"), "abc")
        XCTAssertEqual(RefNames.aheadBehindText(ahead: 0, behind: 0), "最新")
        XCTAssertEqual(RefNames.aheadBehindText(ahead: 2, behind: 0), "↑2")
        XCTAssertEqual(RefNames.aheadBehindText(ahead: 0, behind: 3), "↓3")
        XCTAssertEqual(RefNames.aheadBehindText(ahead: 2, behind: 3), "↑2 ↓3")
    }

    // MARK: - detached への切り替え（実際のリポジトリ）

    func testSwitchDetachedToTagAndCommit() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let repo = try await sandbox.makeRepository()
        try repo.write("a.txt", "one\n")
        _ = try await repo.commit(message: "first", paths: ["a.txt"])
        let first = try await repo.output(["rev-parse", "HEAD"])
        try await repo.output(["tag", "-a", "-m", "release", "v1.0"])
        try repo.write("a.txt", "two\n")
        _ = try await repo.commit(message: "second", paths: ["a.txt"])

        try await repo.switchDetached(to: "refs/tags/v1.0")
        let afterTag = try await repo.output(["rev-parse", "HEAD"])
        XCTAssertEqual(afterTag, first)
        let current = try await LogService(runner: sandbox.runner).currentBranch(root: repo.root)
        XCTAssertNil(current)
        XCTAssertEqual(try repo.read("a.txt"), "one\n")

        try await repo.switchBranch(name: "main")
        try await repo.switchDetached(to: String(first.prefix(10)))
        let afterCommit = try await repo.output(["rev-parse", "HEAD"])
        XCTAssertEqual(afterCommit, first)
    }

    func testSwitchDetachedKeepsConflictingChanges() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let repo = try await sandbox.makeRepository()
        try repo.write("a.txt", "one\n")
        _ = try await repo.commit(message: "first", paths: ["a.txt"])
        try await repo.output(["tag", "v1.0"])
        try repo.write("a.txt", "two\n")
        _ = try await repo.commit(message: "second", paths: ["a.txt"])
        try repo.write("a.txt", "local edit\n")

        let error = await expectError { try await repo.switchDetached(to: "refs/tags/v1.0") }
        XCTAssertTrue(error is GitError)
        XCTAssertEqual(try repo.read("a.txt"), "local edit\n")
    }

    func testSwitchDetachedRejectsOptionLikeTarget() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let repo = try await sandbox.makeRepository()
        for target in ["", "-f", "a\nb"] {
            let error = await expectError { try await repo.switchDetached(to: target) }
            XCTAssertEqual(error as? RepositoryOperationError, .invalidArgument(target))
        }
    }

    /// 検証が通す名前を git も受け付けること（git の規則とずれていないかの確認）。
    func testValidatorAgreesWithGitForSamples() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let repo = try await sandbox.makeRepository()
        let samples = [
            "feature/cart-badge", "a..b", "a b", "a~b", "a^b", "a:b", "a?b", "a*b", "a[b", "a\\b", "/a", "a/", "a//b",
            ".a", "a/.b", "a.lock", "a.lock/b", "a.", "a@{b", "日本語",
        ]
        for name in samples {
            let ours = RefNameValidator.problem(name, kind: .tag) == nil
            var gitAccepts = true
            do {
                try await sandbox.runner.run(["check-ref-format", "refs/heads/" + name], in: repo.root, readOnly: true)
            } catch {
                gitAccepts = false
            }
            XCTAssertEqual(ours, gitAccepts, name)
        }
    }
}
