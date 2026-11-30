import XCTest

/// 画面を実際に操作して確かめるテスト。名前はすべて架空。
final class CommitFlowUITests: XCTestCase {
    private var base: URL!
    private var repo: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-uitest-\(UUID().uuidString)")
        repo = base.appendingPathComponent("sample-shop")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try git(["init", "-b", "main"])
        try "v1\n".write(to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "v1\n".write(to: repo.appendingPathComponent("CartView.swift"), atomically: true, encoding: .utf8)
        try git(["add", "-A"])
        try git(["commit", "-m", "first"])
        // 変更が 2 つ、未追跡が 1 つある状態にする。
        try "v2\n".write(to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "v2\n".write(to: repo.appendingPathComponent("CartView.swift"), atomically: true, encoding: .utf8)
        try "memo\n".write(to: repo.appendingPathComponent("scratch notes.txt"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        if let base { try? FileManager.default.removeItem(at: base) }
    }

    private var gitEnvironment: [String: String] {
        [
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test User", "GIT_AUTHOR_EMAIL": "test@example.invalid",
            "GIT_COMMITTER_NAME": "Test User", "GIT_COMMITTER_EMAIL": "test@example.invalid",
        ]
    }

    @discardableResult
    private func git(_ arguments: [String]) throws -> String {
        let process = Process()
        // Mac 付属の git は Xcode 経由の起動役で、環境によっては使えないため、Homebrew のものがあれば優先する。
        let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        let gitPath = candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/git"
        process.executableURL = URL(fileURLWithPath: gitPath)
        process.arguments = arguments
        process.currentDirectoryURL = repo
        process.environment = ProcessInfo.processInfo.environment.merging(gitEnvironment) { _, new in new }
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git \(arguments.joined(separator: " ")): \(String(decoding: errorData, as: UTF8.self))")
        return String(decoding: data, as: UTF8.self)
    }

    private func launch(action: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test", "--action", action, "--target", repo.path] + UITestLanguage.japanese
        app.launchEnvironment = gitEnvironment
        app.launch()
        return app
    }

    /// Commit 画面でメッセージを入れて Commit を押すと、チェックの付いたファイルだけがコミットされる。
    func testCommitButtonCommitsCheckedFiles() throws {
        let app = launch(action: "commit")
        let window = app.windows["Commit — sample-shop"]
        XCTAssertTrue(window.waitForExistence(timeout: 30), "Commit 画面が開かない")

        let commitButton = window.buttons["commit-button"]
        XCTAssertTrue(commitButton.waitForExistence(timeout: 10))
        XCTAssertFalse(commitButton.isEnabled, "メッセージが空のあいだは押せないこと")

        let message = window.textViews["commit-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.click()
        message.typeText("Update files from the commit window")

        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: commitButton)
        wait(for: [enabled], timeout: 10)
        commitButton.click()

        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: window)
        wait(for: [closed], timeout: 30)

        XCTAssertEqual(try git(["log", "-1", "--format=%s"]).trimmingCharacters(in: .whitespacesAndNewlines),
                       "Update files from the commit window")
        // 追跡中の 2 ファイルはコミットされ、チェックの無い未追跡ファイルは残る。
        XCTAssertEqual(try git(["show", "--name-only", "--format=", "HEAD"]).split(separator: "\n").map(String.init).sorted(),
                       ["CartView.swift", "README.md"])
        XCTAssertEqual(try git(["status", "--porcelain"]), "?? \"scratch notes.txt\"\n")
        app.terminate()
    }

    /// Esc で Commit 画面が閉じ、何もコミットされない。
    func testEscapeClosesWithoutCommitting() throws {
        let app = launch(action: "commit")
        let window = app.windows["Commit — sample-shop"]
        XCTAssertTrue(window.waitForExistence(timeout: 30), "Commit 画面が開かない")
        window.typeKey(.escape, modifierFlags: [])
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: window)
        wait(for: [closed], timeout: 10)
        XCTAssertEqual(try git(["log", "--format=%s"]).trimmingCharacters(in: .whitespacesAndNewlines), "first")
        app.terminate()
    }
}
