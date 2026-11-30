import XCTest

/// Commit 画面の書き出しの種類・書きかけの保存・コミット後の扱い・「コミットの対象から外す」を、実際に操作して確かめるテスト。
/// 名前はすべて架空。保存先は、画面テストでは対象のリポジトリごとの一時フォルダ（ほかのテストには漏れない）。
final class CommitWindowFollowUpUITests: TerrapinUITestCase {
    private func openCommitScreen() -> (app: XCUIApplication, window: XCUIElement, message: XCUIElement) {
        let app = launch(action: "commit")
        let window = waitForWindow(app, title: "Commit — sample-shop")
        let message = window.textViews["commit-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 30), "メッセージの入力欄が見つからない")
        return (app, window, message)
    }

    private func clickCommitAndWaitForNewHead(_ window: XCUIElement, previousHead: String) {
        let commitButton = window.buttons["commit-button"]
        waitUntilEnabled(commitButton)
        commitButton.click()
        waitUntil("コミットができる") {
            guard let head = try? self.gitLine(["rev-parse", "HEAD"]) else { return false }
            return head != previousHead
        }
    }

    /// 「種類」のメニューから選ぶ。
    private func chooseCommitType(_ title: String, in window: XCUIElement, app: XCUIApplication) {
        var menu = window.menuButtons["commit-type-menu"].firstMatch
        if !menu.waitForExistence(timeout: 10) {
            menu = anyElement("commit-type-menu", in: window)
        }
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "「種類」のメニューが見つからない")
        menu.click()
        let item = app.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "「種類」のメニューに「\(title)」が出ない")
        item.click()
    }

    // MARK: - 書き出しの種類

    /// 「feat:」を選ぶと 1 行目の先頭に入り、続けて「fix:」を選ぶと置き換わる。その文面でコミットされる。
    func testCommitTypeMenuInsertsAndReplacesPrefix() throws {
        try write("v2\n", to: "README.md")
        let previousHead = try gitLine(["rev-parse", "HEAD"])
        let (app, window, message) = openCommitScreen()
        defer { app.terminate() }

        message.click()
        message.typeText("Update readme")
        chooseCommitType("feat: 新しい機能", in: window, app: app)
        waitUntil("1 行目の先頭に feat: が入る") { self.shownText(message).contains("feat: Update readme") }
        chooseCommitType("fix: 不具合の修正", in: window, app: app)
        waitUntil("feat: が fix: に置き換わる") { self.shownText(message).contains("fix: Update readme") }
        XCTAssertFalse(shownText(message).contains("feat:"), "前の種類が残っていないこと: \(shownText(message))")

        clickCommitAndWaitForNewHead(window, previousHead: previousHead)
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%s"]), "fix: Update readme")
    }

    // MARK: - 書きかけのメッセージ

    /// 書きかけのまま画面を閉じても、次に開いたときに戻る。コミットしたら消える。
    func testDraftMessageIsRestoredAndClearedAfterCommit() throws {
        try write("v2\n", to: "README.md")
        let previousHead = try gitLine(["rev-parse", "HEAD"])

        var (app, window, message) = openCommitScreen()
        message.click()
        message.typeText("Draft for payment")
        // 入力の反映（保存）が済むよう、別の部品をクリックしてから終える。
        window.textFields.firstMatch.click()
        app.terminate()

        (app, window, message) = openCommitScreen()
        waitUntil("書きかけが戻る") { self.shownText(message).contains("Draft for payment") }
        waitForText(identifier: "commit-notice", containing: "書きかけていたメッセージを戻しました", in: window)
        clickCommitAndWaitForNewHead(window, previousHead: previousHead)
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%s"]), "Draft for payment")
        waitUntilGone(window)
        app.terminate()

        (app, window, message) = openCommitScreen()
        defer { app.terminate() }
        XCTAssertTrue(window.buttons["commit-button"].waitForExistence(timeout: 10))
        XCTAssertFalse(shownText(message).contains("Draft for payment"), "コミットしたあとは書きかけが戻らないこと")
        XCTAssertFalse(anyElement("commit-notice", in: window).exists)
    }

    // MARK: - コミット後の扱い

    /// 「画面を開いたままにする」を選ぶと、コミットしても画面が閉じず、入力欄が空になり、続けて次のコミットができる。
    func testKeepOpenAfterCommitAllowsNextCommit() throws {
        try commitWorkingFile("v1\n", to: "CartView.swift", message: "Add cart view")
        try write("v2\n", to: "README.md")
        try write("v2\n", to: "CartView.swift")
        let firstHead = try gitLine(["rev-parse", "HEAD"])
        let (app, window, message) = openCommitScreen()
        defer { app.terminate() }

        var picker = window.popUpButtons["commit-after-action"].firstMatch
        if !picker.waitForExistence(timeout: 10) {
            picker = anyElement("commit-after-action", in: window)
        }
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "コミット後の扱いの選択が見つからない")
        picker.click()
        let keepOpen = app.menuItems["画面を開いたままにする"].firstMatch
        XCTAssertTrue(keepOpen.waitForExistence(timeout: 10))
        keepOpen.click()

        // CartView.swift のチェックを外して、README.md だけをコミットする。
        let cartRow = window.staticTexts["commit-path-CartView.swift"]
        XCTAssertTrue(cartRow.waitForExistence(timeout: 30))
        chooseContextMenu(app, on: cartRow, item: "コミットの対象から外す（変更は残す）")
        message.click()
        message.typeText("Update readme")
        clickCommitAndWaitForNewHead(window, previousHead: firstHead)

        waitForText(identifier: "commit-notice", containing: "コミットしました", in: window)
        XCTAssertTrue(window.exists, "画面が開いたままであること")
        waitUntil("入力欄が空になる") { !self.shownText(message).contains("Update readme") }
        XCTAssertEqual(try statusLines(), [" M CartView.swift"])

        // 続けて、残った CartView.swift をコミットする。
        let secondHead = try gitLine(["rev-parse", "HEAD"])
        chooseContextMenu(app, on: window.staticTexts["commit-path-CartView.swift"], item: "コミットの対象に戻す")
        message.click()
        message.typeText("Update cart view")
        clickCommitAndWaitForNewHead(window, previousHead: secondHead)
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%s"]), "Update cart view")
        XCTAssertEqual(try statusLines(), [])
        XCTAssertTrue(window.exists, "2 回目のコミットのあとも開いたままであること")
    }

    // MARK: - コミットの対象から外す

    /// 「コミットの対象から外す」の印を付けたファイルは、一覧に印が出て、チェックが外れる。
    /// 印は覚えておかれ、次に開いたときも既定でチェックが付かない（変更はそのまま残る）。
    func testExcludedFileStaysUncheckedNextTime() throws {
        try commitWorkingFile("v1\n", to: "CartView.swift", message: "Add cart view")
        try write("v2\n", to: "README.md")
        try write("local only\n", to: "CartView.swift")
        let previousHead = try gitLine(["rev-parse", "HEAD"])

        var (app, window, message) = openCommitScreen()
        let cartRow = window.staticTexts["commit-path-CartView.swift"]
        XCTAssertTrue(cartRow.waitForExistence(timeout: 30))
        chooseContextMenu(app, on: cartRow, item: "コミットの対象から外す（変更は残す）")
        XCTAssertTrue(anyElement("commit-excluded-mark-CartView.swift", in: window).waitForExistence(timeout: 10), "印が出ない")

        message.click()
        message.typeText("Update readme only")
        clickCommitAndWaitForNewHead(window, previousHead: previousHead)
        waitUntilGone(window)
        app.terminate()
        XCTAssertEqual(try git(["show", "--name-only", "--format=", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines), "README.md")
        XCTAssertEqual(try statusLines(), [" M CartView.swift"], "外したファイルの変更は残ること")
        XCTAssertEqual(try gitLine(["ls-files", "-v", "--", "CartView.swift"]), "H CartView.swift", "git の印（skip-worktree など）は付けないこと")

        (app, window, message) = openCommitScreen()
        defer { app.terminate() }
        XCTAssertTrue(anyElement("commit-excluded-mark-CartView.swift", in: window).waitForExistence(timeout: 30), "次に開いたときも印が出ること")
        message.click()
        message.typeText("Should not commit")
        let commitButton = window.buttons["commit-button"]
        XCTAssertTrue(commitButton.waitForExistence(timeout: 10))
        XCTAssertFalse(commitButton.isEnabled, "印の付いたファイルだけのときは、既定でチェックが無いのでコミットできないこと")
    }
}
