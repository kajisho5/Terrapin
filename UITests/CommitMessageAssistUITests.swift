import XCTest

/// Commit 画面のメッセージの入力補助（ひな形・課題番号・件名の長さの注意）を実際に操作して確かめるテスト。名前はすべて架空。
final class CommitMessageAssistUITests: TerrapinUITestCase {
    /// コミットする変更を 1 つ用意して Commit 画面を開く。
    private func openCommitWindow() -> (app: XCUIApplication, window: XCUIElement, message: XCUIElement) {
        let app = launch(action: "commit")
        let window = waitForWindow(app, title: "Commit — sample-shop")
        let message = window.textViews["commit-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 30), "メッセージの入力欄が見つからない")
        return (app, window, message)
    }

    /// 直前のコミットのメッセージ全文（前後の空白と改行を除く）。
    private func lastMessage() throws -> String {
        try gitLine(["log", "-1", "--format=%B"])
    }

    /// Commit を押して、コミットができる（HEAD が進む）まで待つ。
    private func commitAndWait(_ window: XCUIElement, previousHead: String) {
        let commitButton = window.buttons["commit-button"]
        waitUntilEnabled(commitButton)
        commitButton.click()
        waitUntil("コミットができる") {
            guard let head = try? self.gitLine(["rev-parse", "HEAD"]) else { return false }
            return head != previousHead
        }
    }

    // MARK: - ひな形（commit.template）

    /// `commit.template` があると入力欄にひな形が入り、そのままではコミットできない。
    /// 本文を書くと、コメント行（#）を除いた文面でコミットされる。
    func testCommitTemplateIsInsertedAndCommentLinesAreRemoved() throws {
        // ひな形はリポジトリの外に置く（中に置くと未追跡のファイルとしてコミットの一覧に出てしまうため）。
        let template = siblingURL("commit-template.txt")
        try "\n# 件名を 1 行で書いてください\n# 例: Add payment view\n".write(to: template, atomically: true, encoding: .utf8)
        try git(["config", "commit.template", template.path])
        try write("v2\n", to: "README.md")
        let previousHead = try gitLine(["rev-parse", "HEAD"])

        let (app, window, message) = openCommitWindow()
        defer { app.terminate() }

        // ひな形が入り、書き換えていないあいだは理由が出てコミットできない。
        waitForText(identifier: "commit-message-note", containing: "ひな形から書き換えていません。", in: window)
        XCTAssertTrue(shownText(message).contains("# 件名を 1 行で書いてください"), "入力欄にひな形が入っていない: \(shownText(message))")
        let commitButton = window.buttons["commit-button"]
        XCTAssertTrue(commitButton.waitForExistence(timeout: 10))
        XCTAssertFalse(commitButton.isEnabled, "ひな形のままではコミットできないこと")

        // 先頭（ひな形の 1 行目の空行）へ移って件名を書く。
        message.click()
        message.typeKey(.upArrow, modifierFlags: .command)
        message.typeText("Add payment view")
        waitUntilGone(anyElement("commit-message-note", in: window))

        commitAndWait(window, previousHead: previousHead)
        XCTAssertEqual(try lastMessage(), "Add payment view", "コメント行を除いた文面になっていない")
        XCTAssertFalse(try git(["log", "-1", "--format=%B"]).contains("#"), "コメント行がコミットに残っている")
        XCTAssertEqual(try git(["show", "HEAD:README.md"]), "v2\n")
    }

    // MARK: - 課題番号（bugtraq）

    /// `bugtraq.message = "Issue: %BUGID%"`・`bugtraq.number = true` のとき課題番号の欄が出る。
    /// 数字でない番号では理由が出てコミットできず、123 を入れてコミットするとメッセージの末尾に `Issue: 123` が付く。
    func testBugtraqIssueNumberIsAppendedToMessage() throws {
        try git(["config", "bugtraq.message", "Issue: %BUGID%"])
        try git(["config", "bugtraq.number", "true"])
        try write("v2\n", to: "README.md")
        let previousHead = try gitLine(["rev-parse", "HEAD"])

        let (app, window, message) = openCommitWindow()
        defer { app.terminate() }

        let issueField = window.textFields["commit-issue-field"]
        XCTAssertTrue(issueField.waitForExistence(timeout: 30), "課題番号の欄が出ない")

        message.click()
        message.typeText("Fix payment rounding")
        let commitButton = window.buttons["commit-button"]
        waitUntilEnabled(commitButton)

        // 数字でない番号は受け付けない（bugtraq.number = true）。
        typeText("abc", into: issueField)
        XCTAssertTrue(anyElement("commit-issue-problem", in: window).waitForExistence(timeout: 10), "番号の形の注意が出ない")
        let disabled = expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: commitButton)
        wait(for: [disabled], timeout: 10)

        // 入れ直す。
        issueField.typeKey("a", modifierFlags: .command)
        issueField.typeText("123")
        waitUntilGone(anyElement("commit-issue-problem", in: window))

        commitAndWait(window, previousHead: previousHead)
        XCTAssertEqual(try lastMessage(), "Fix payment rounding\nIssue: 123", "課題番号の行が末尾に付いていない")
    }

    // MARK: - 件名の長さの注意

    /// 1 行目が 72 文字を超えると注意（commit-message-lint）が出るが、コミットは止めない。
    func testLongSubjectShowsLintButStillCommits() throws {
        try write("v2\n", to: "README.md")
        let previousHead = try gitLine(["rev-parse", "HEAD"])
        let shortPart = "Update the payment view"
        let subject = shortPart + " so that the sample-shop checkout shows rounded totals"
        XCTAssertEqual(subject.count, 77, "事前準備: 件名は 72 文字を超える長さにする")

        let (app, window, message) = openCommitWindow()
        defer { app.terminate() }

        // 短いあいだは注意が出ない。
        message.click()
        message.typeText(shortPart)
        let commitButton = window.buttons["commit-button"]
        waitUntilEnabled(commitButton)
        XCTAssertFalse(anyElement("commit-message-lint", in: window).exists, "72 文字以下で注意が出てはいけない")

        // 72 文字を超えると注意が出る。
        message.typeText(String(subject.dropFirst(shortPart.count)))
        waitForText(identifier: "commit-message-lint", containing: "1 行目（件名）が 77 文字です。72 文字までが目安です。", in: window)
        XCTAssertTrue(commitButton.isEnabled, "注意が出てもコミットはできること")

        commitAndWait(window, previousHead: previousHead)
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%s"]), subject)
    }
}
