import XCTest

/// ブランチ・タグの画面（Create Branch・Switch・Create Tag）を実際に操作して確かめるテスト。名前はすべて架空。
final class RefsUITests: TerrapinUITestCase {
    // MARK: - Create Branch

    /// 名前を入れて Create を押すとブランチができ、「作成後に切り替える」が既定で on なので HEAD もそのブランチになる。
    func testCreateBranchCreatesAndSwitches() throws {
        let app = launch(action: "branch")
        let window = waitForWindow(app, title: "Create Branch — sample-shop")

        let createButton = window.buttons["create-branch-button"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        XCTAssertFalse(createButton.isEnabled, "名前が空のあいだは押せないこと")

        typeText("feature/payment", into: window.textFields["create-branch-name"])
        waitUntilEnabled(createButton)
        createButton.click()
        waitUntilGone(window)

        XCTAssertTrue(try localBranches().contains("feature/payment"), "作ったブランチが一覧に無い")
        XCTAssertEqual(try currentBranch(), "feature/payment", "作成後に切り替わっていない")
        app.terminate()
    }

    /// 空白の入った名前では Create を押せず、ブランチも作られない。
    func testCreateBranchRejectsNameWithSpace() throws {
        let app = launch(action: "branch")
        let window = waitForWindow(app, title: "Create Branch — sample-shop")

        let createButton = window.buttons["create-branch-button"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        let nameField = window.textFields["create-branch-name"]

        // まず正しい名前で押せる状態になるのを待つ（読み込み中で押せないだけ、という取り違えを防ぐ）。
        typeText("feature", into: nameField)
        waitUntilEnabled(createButton)

        // 続けて空白と文字を足し、「feature payment」にすると押せなくなる。
        nameField.typeText(" payment")
        let disabled = expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: createButton)
        wait(for: [disabled], timeout: 10)

        XCTAssertEqual(try localBranches(), ["main"], "ブランチが作られてはいけない")
        XCTAssertEqual(try currentBranch(), "main")
        app.terminate()
    }

    // MARK: - Switch

    /// 一覧から別のブランチを選んで Switch を押すと、HEAD がそのブランチに切り替わる。
    func testSwitchToOtherBranch() throws {
        try git(["branch", "feature/payment"])
        XCTAssertEqual(try currentBranch(), "main")

        let app = launch(action: "switch")
        let window = waitForWindow(app, title: "Switch / Checkout — sample-shop")

        let switchButton = window.buttons["switch-button"]
        XCTAssertTrue(switchButton.waitForExistence(timeout: 10))
        XCTAssertFalse(switchButton.isEnabled, "何も選んでいないあいだは押せないこと")

        // List の行は識別子より表示文字のほうが確実なので、ブランチ名で探す。
        let row = window.staticTexts["feature/payment"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "一覧に feature/payment が出ない")
        row.click()

        waitUntilEnabled(switchButton)
        switchButton.click()
        waitUntilGone(window)

        XCTAssertEqual(try currentBranch(), "feature/payment", "HEAD が切り替わっていない")
        app.terminate()
    }

    // MARK: - Create Tag

    /// 「注釈つき」のチェックを外して Create を押すと、軽量タグができる。
    func testCreateLightweightTag() throws {
        let app = launch(action: "tag")
        let window = waitForWindow(app, title: "Create Tag — sample-shop")

        let createButton = window.buttons["create-tag-button"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))

        typeText("v1.0.0", into: window.textFields["create-tag-name"])

        // 既定は注釈つき（メッセージが空なので押せない）。チェックを外すと押せるようになる。
        let annotated = window.checkBoxes["create-tag-annotated"]
        XCTAssertTrue(annotated.waitForExistence(timeout: 10))
        annotated.click()

        waitUntilEnabled(createButton)
        createButton.click()
        waitUntilGone(window)

        XCTAssertEqual(try gitLine(["tag", "--list"]), "v1.0.0")
        // 軽量タグはコミットを直接指す（注釈つきなら tag になる）。
        XCTAssertEqual(try gitLine(["cat-file", "-t", "refs/tags/v1.0.0"]), "commit")
        XCTAssertEqual(try gitLine(["rev-parse", "refs/tags/v1.0.0"]), try gitLine(["rev-parse", "HEAD"]))
        app.terminate()
    }
}
