import XCTest
@testable import TerrapinCore

/// 一時リポジトリで確かめる、最近のメッセージと、ひな形のコメント行の扱い。名前はすべて架空。
final class CommitMessageAssistIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var ops: RepositoryOperations!

    override func setUp() async throws {
        sandbox = try GitSandbox()
        ops = try await sandbox.makeRepository()
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private func commit(_ message: String, file: String, email: String) async throws {
        try ops.write(file, message)
        let runner = sandbox.runner(adding: ["GIT_AUTHOR_EMAIL": email])
        let author = RepositoryOperations(runner: runner, root: ops.root)
        try await author.commit(message: message, paths: [file])
    }

    func testRecentMessagesOwnFirst() async throws {
        let history = CommitMessageHistory(runner: sandbox.runner, root: ops.root)
        let empty = try await history.recentMessages()
        XCTAssertEqual(empty, [], "最初のコミットの前は空")

        try await commit("自分の古い\n", file: "a.txt", email: "test@example.invalid")
        try await commit("他の人\n\n本文\n", file: "b.txt", email: "other@example.invalid")
        try await commit("自分の古い\n", file: "c.txt", email: "other@example.invalid")
        try await commit("自分の新しい\n", file: "d.txt", email: "test@example.invalid")

        // GitSandbox の GIT_AUTHOR_EMAIL（test@example.invalid）が自分。
        let messages = try await history.recentMessages()
        XCTAssertEqual(messages, ["自分の新しい", "自分の古い", "他の人\n\n本文"])
        let limited = try await history.recentMessages(limit: 1)
        XCTAssertEqual(limited, ["自分の新しい"])
    }

    /// `-F` で渡すと git はコメント行を残す（後始末の既定が whitespace になる）ことと、
    /// ひな形から書いたメッセージは prepareForFileCommit で消してから渡せば、ターミナルの git と同じ結果になること。
    func testTemplateCommentsWithFileCommit() async throws {
        let template = "件名\n\n# 本文を書く\n"
        try ops.write("a.txt", "1")
        try await ops.commit(message: template, paths: ["a.txt"])
        let kept = try await ops.output(["log", "-1", "--format=%B"])
        XCTAssertEqual(kept, "件名\n\n# 本文を書く", "-F では git がコメント行を残す")

        let settings = CommitMessageCleanup.Settings(entries: try await GitConfigService(runner: sandbox.runner).listAll(in: ops.root))
        XCTAssertTrue(settings.appStripsComments)
        try ops.write("b.txt", "2")
        try await ops.commit(message: try CommitMessageCleanup.prepareForFileCommit(template, fromTemplate: true, settings: settings), paths: ["b.txt"])
        let stripped = try await ops.output(["log", "-1", "--format=%B"])
        XCTAssertEqual(stripped, "件名")

        // commit.cleanup=strip を指定していれば、git 自身が消す（アプリは手を出さない）。
        try await ops.output(["config", "commit.cleanup", "strip"])
        let configured = CommitMessageCleanup.Settings(entries: try await GitConfigService(runner: sandbox.runner).listAll(in: ops.root))
        XCTAssertFalse(configured.appStripsComments)
        try ops.write("c.txt", "3")
        let untouched = try CommitMessageCleanup.prepareForFileCommit(template, fromTemplate: true, settings: configured)
        XCTAssertEqual(untouched, template)
        try await ops.commit(message: untouched, paths: ["c.txt"])
        let byGit = try await ops.output(["log", "-1", "--format=%B"])
        XCTAssertEqual(byGit, "件名")
    }
}
