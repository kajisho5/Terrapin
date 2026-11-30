import XCTest

/// 署名つきタグ・既存のタグの Push・参照ブラウザでのブランチの名前変更と上流の設定を、実際に操作して確かめるテスト。名前はすべて架空。
final class RefsFollowUpUITests: TerrapinUITestCase {
    /// ローカルの bare リポジトリ（origin-shop.git）を作り、origin として登録する。
    private func makeOriginRepository() throws -> URL {
        let bare = siblingURL("origin-shop.git")
        try git(["init", "--bare", "-b", "main", bare.path])
        try git(["remote", "add", "origin", bare.path])
        return bare
    }

    private func openRefBrowserWindow() -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "refs")
        let window = waitForWindow(app, title: "Browse All Refs — sample-shop")
        return (app, window)
    }

    // MARK: - 署名つきタグ

    /// 署名できない環境（gpg.program が無い）で「署名する」を入れて Create を押すと、git のエラーが画面に出て、タグは作られない。
    func testSignedTagShowsGitErrorAndCreatesNothing() throws {
        let noSigner = [
            "GIT_CONFIG_COUNT": "1",
            "GIT_CONFIG_KEY_0": "gpg.program",
            "GIT_CONFIG_VALUE_0": siblingURL("no-such-gpg").path,
        ]
        let app = launch(action: "tag", extraEnvironment: noSigner)
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Create Tag — sample-shop")

        let createButton = window.buttons["create-tag-button"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        typeText("v1.0.0", into: window.textFields["create-tag-name"])
        var messageEditor = window.textViews["create-tag-message"]
        if !messageEditor.waitForExistence(timeout: 5) {
            messageEditor = anyElement("create-tag-message", in: window)
        }
        typeText("Release 1.0.0", into: messageEditor)

        let sign = window.checkBoxes["create-tag-sign"]
        XCTAssertTrue(sign.waitForExistence(timeout: 10), "「署名する」が見つからない")
        XCTAssertEqual(sign.value as? Int, 0, "署名は既定で外れていること")
        sign.click()

        waitUntilEnabled(createButton)
        createButton.click()

        // git の出力（署名に失敗した理由）がそのまま出る。
        waitForText(identifier: "error-text", containing: "sign", in: window, timeout: 60)
        XCTAssertTrue(window.exists, "失敗したときは画面を閉じないこと")
        XCTAssertEqual(try gitLine(["tag", "--list"]), "", "タグは作られないこと")
    }

    // MARK: - 既存のタグの Push

    /// 参照ブラウザでタグの「Push...」を選ぶと、そのタグを送る Push 画面が開き、実行するとタグだけが送られる。
    func testRefBrowserPushTagOpensPushWindowForThatTag() throws {
        let bare = try makeOriginRepository()
        try git(["tag", "v1.0"])

        let (app, window) = openRefBrowserWindow()
        defer { app.terminate() }
        let tagsCategory = window.staticTexts["ref-category-tags"]
        XCTAssertTrue(tagsCategory.waitForExistence(timeout: 30), "左の一覧に「タグ」が出ない")
        tagsCategory.click()
        chooseContextMenu(app, on: window.staticTexts["ref-row-v1.0"], item: "Push...")

        let push = waitForWindow(app, title: "Push — sample-shop")
        waitForText(identifier: "push-tag-name", containing: "v1.0", in: push)
        let runButton = push.buttons["operation-run-button"]
        XCTAssertTrue(runButton.waitForExistence(timeout: 15))
        waitUntilEnabled(runButton)
        runButton.click()
        let succeeded = anyElement("operation-succeeded", in: push)
        if !succeeded.waitForExistence(timeout: 60) {
            XCTFail(anyElement("operation-failed", in: push).exists ? "Push が失敗と表示された" : "Push が終わらない")
        }

        XCTAssertEqual(try gitLine(["--git-dir", bare.path, "tag", "--list"]), "v1.0", "タグが届いていない")
        XCTAssertEqual(
            try gitLine(["--git-dir", bare.path, "rev-parse", "v1.0^{commit}"]), try gitLine(["rev-parse", "HEAD"])
        )
        XCTAssertFalse(
            gitSucceeds(["--git-dir", bare.path, "rev-parse", "--verify", "-q", "refs/heads/main"]), "ブランチは送られないこと"
        )
    }

    // MARK: - ブランチの名前変更と上流の設定

    /// 参照ブラウザでブランチの「名前を変更...」に新しい名前を入れると、その名前に変わる。
    func testRefBrowserRenamesBranch() throws {
        try git(["branch", "feature/payment"])

        let (app, window) = openRefBrowserWindow()
        defer { app.terminate() }
        chooseContextMenu(app, on: window.staticTexts["ref-row-feature/payment"], item: "名前を変更...")

        // 入力欄には今の名前が入っている。全部選んで打ち替える。
        let changeButton = app.buttons["変更"].firstMatch
        XCTAssertTrue(changeButton.waitForExistence(timeout: 10), "名前の入力が出ない")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("feature/checkout")
        changeButton.click()

        waitUntil("名前が変わる") { (try? self.localBranches().sorted()) == ["feature/checkout", "main"] }
        XCTAssertTrue(window.staticTexts["ref-row-feature/checkout"].waitForExistence(timeout: 30), "一覧が新しい名前にならない")
        XCTAssertEqual(try currentBranch(), "main")
    }

    /// 上流の無いブランチの「上流を設定...」で、同じ名前のリモートのブランチ（最初から選ばれている）を設定する。
    func testRefBrowserSetsUpstream() throws {
        _ = try makeOriginRepository()
        try git(["branch", "feature/payment"])
        try git(["push", "origin", "main", "feature/payment"])
        XCTAssertFalse(gitSucceeds(["rev-parse", "--abbrev-ref", "feature/payment@{upstream}"]), "事前準備: 上流は未設定")

        let (app, window) = openRefBrowserWindow()
        defer { app.terminate() }
        chooseContextMenu(app, on: window.staticTexts["ref-row-feature/payment"], item: "上流を設定...")
        pressAlertButton(app, title: "設定")

        waitUntil("上流が設定される") {
            (try? self.gitLine(["rev-parse", "--abbrev-ref", "feature/payment@{upstream}"])) == "origin/feature/payment"
        }
        XCTAssertFalse(gitSucceeds(["rev-parse", "--abbrev-ref", "main@{upstream}"]), "選んでいないブランチは変わらないこと")
    }
}
