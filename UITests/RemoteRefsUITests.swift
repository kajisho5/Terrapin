import XCTest

/// Remote の管理・参照ブラウザ（Browse All Refs）での削除・注釈つきタグの作成を実際に操作して確かめるテスト。名前はすべて架空。
final class RemoteRefsUITests: TerrapinUITestCase {
    // MARK: - Remote

    /// ローカルの bare リポジトリを作る（リモートの相手にする。中身は空でよい）。
    private func makeBareRepository(_ name: String) throws -> URL {
        let bare = siblingURL(name)
        try git(["init", "--bare", "-b", "main", bare.path])
        return bare
    }

    /// 並べ替えた `git remote -v` の行。
    private func remoteLines() throws -> [String] {
        try git(["remote", "-v"]).split(separator: "\n").map(String.init).sorted()
    }

    private func openRemotes() -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "remotes")
        let window = waitForWindow(app, title: "Remote — sample-shop")
        return (app, window)
    }

    /// 一覧の行を選び、下の欄にそのリモートの名前が入るまで待つ。
    private func selectRemote(_ name: String, in window: XCUIElement) {
        let row = window.staticTexts["remote-row-\(name)"]
        XCTAssertTrue(row.waitForExistence(timeout: 30), "一覧に \(name) が出ない")
        row.click()
        waitForText(window.textFields["remote-name"], equals: name)
    }

    private func save(in window: XCUIElement) {
        let saveButton = window.buttons["remote-save-button"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 10))
        waitUntilEnabled(saveButton)
        saveButton.click()
    }

    /// 名前 backup と、ローカルの bare リポジトリのパスを入れて「追加」を押すと、リモートが登録される。
    func testRemoteAddLocalBareRepository() throws {
        let bare = try makeBareRepository("backup-shop.git")
        XCTAssertEqual(try remoteLines(), [], "事前準備: リモートは無い")

        let (app, window) = openRemotes()
        defer { app.terminate() }

        typeText("backup", into: window.textFields["remote-name"])
        typeText(bare.path, into: window.textFields["remote-fetch-url"])
        save(in: window)

        waitUntil("backup が登録される") { (try? self.remoteLines())?.isEmpty == false }
        XCTAssertEqual(try remoteLines(), ["backup\t\(bare.path) (fetch)", "backup\t\(bare.path) (push)"])
        XCTAssertTrue(window.staticTexts["remote-row-backup"].waitForExistence(timeout: 30), "追加したリモートが一覧に出ない")
    }

    /// 選んだリモートの Fetch URL を入れ替えて「保存」を押すと、URL が変わる（Push URL を空にしているので送信先も同じになる）。
    func testRemoteChangeURL() throws {
        let first = try makeBareRepository("backup-shop.git")
        let second = try makeBareRepository("backup-shop-2.git")
        try git(["remote", "add", "backup", first.path])

        let (app, window) = openRemotes()
        defer { app.terminate() }

        selectRemote("backup", in: window)
        replaceFieldText(second.path, in: window.textFields["remote-fetch-url"])
        save(in: window)

        waitUntil("URL が変わる") { (try? self.gitLine(["remote", "get-url", "backup"])) == second.path }
        XCTAssertEqual(try remoteLines(), ["backup\t\(second.path) (fetch)", "backup\t\(second.path) (push)"])
    }

    /// 選んだリモートの名前を変えて「保存」を押すと、名前が変わり URL はそのまま。
    func testRemoteRename() throws {
        let bare = try makeBareRepository("backup-shop.git")
        try git(["remote", "add", "backup", bare.path])

        let (app, window) = openRemotes()
        defer { app.terminate() }

        selectRemote("backup", in: window)
        replaceFieldText("mirror", in: window.textFields["remote-name"])
        save(in: window)

        waitUntil("名前が変わる") { (try? self.gitLine(["remote"])) == "mirror" }
        XCTAssertEqual(try remoteLines(), ["mirror\t\(bare.path) (fetch)", "mirror\t\(bare.path) (push)"])
        XCTAssertTrue(window.staticTexts["remote-row-mirror"].waitForExistence(timeout: 30), "新しい名前が一覧に出ない")
    }

    /// 選んだリモートを「削除...」→ 確認で「削除」を押すと、登録が消える。
    func testRemoteRemoveAfterConfirmation() throws {
        let bare = try makeBareRepository("backup-shop.git")
        try git(["remote", "add", "backup", bare.path])

        let (app, window) = openRemotes()
        defer { app.terminate() }

        selectRemote("backup", in: window)
        let removeButton = window.buttons["remote-remove-button"]
        waitUntilEnabled(removeButton)
        removeButton.click()
        pressAlertButton(app, title: "削除")

        waitUntil("backup の登録が消える") { (try? self.remoteLines()) == [] }
        waitUntilGone(window.staticTexts["remote-row-backup"])
    }

    // MARK: - 参照ブラウザ

    private func openRefBrowser() -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "refs")
        let window = waitForWindow(app, title: "Browse All Refs — sample-shop")
        return (app, window)
    }

    /// main にマージ済み（同じコミットを指す）のブランチは、確認で「削除」を押すだけで消える。
    func testRefBrowserDeletesMergedBranch() throws {
        try git(["branch", "feature/payment"])

        let (app, window) = openRefBrowser()
        defer { app.terminate() }

        let row = window.staticTexts["ref-row-feature/payment"]
        chooseContextMenu(app, on: row, item: "削除...")
        pressAlertButton(app, title: "削除")

        waitUntil("feature/payment が消える") { (try? self.localBranches()) == ["main"] }
        waitUntilGone(row)
        XCTAssertEqual(try currentBranch(), "main")
    }

    /// まだマージしていないコミットがあるブランチは、1 回目の削除を git が断り、強制削除の確認が出る。
    /// 「強制的に削除」を押すと消える。
    func testRefBrowserAsksBeforeForceDeletingUnmergedBranch() throws {
        try git(["switch", "-c", "feature/payment"])
        try commitWorkingFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment view")
        try git(["switch", "main"])

        let (app, window) = openRefBrowser()
        defer { app.terminate() }

        let row = window.staticTexts["ref-row-feature/payment"]
        chooseContextMenu(app, on: row, item: "削除...")
        pressAlertButton(app, title: "削除")

        // 2 つ目の確認が出た時点では、まだ消えていない。
        let forceButton = app.buttons["強制的に削除"].firstMatch
        XCTAssertTrue(forceButton.waitForExistence(timeout: 30), "強制削除の確認が出ない")
        XCTAssertEqual(try localBranches().sorted(), ["feature/payment", "main"], "強制削除の確認の前に消えてはいけない")
        forceButton.click()

        waitUntil("feature/payment が消える") { (try? self.localBranches()) == ["main"] }
        waitUntilGone(row)
    }

    /// 上流があるブランチは、HEAD に取り込み済みでも、上流に取り込まれていなければ git が断る（git と同じ基準）。
    /// そのときも git のエラーをそのまま出さず、強制削除の確認が出る（Issue #107）。
    func testRefBrowserAsksBeforeForceDeletingBranchNotMergedToUpstream() throws {
        let bare = try makeBareRepository("origin-shop.git")
        try git(["remote", "add", "origin", bare.path])
        try git(["switch", "-c", "feature/payment"])
        try commitWorkingFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment view")
        try git(["push", "-u", "origin", "feature/payment"])
        try commitWorkingFile("struct PaymentView { let total = 0 }\n", to: "PaymentView.swift", message: "Add payment total")
        try git(["switch", "main"])
        try git(["merge", "--ff-only", "feature/payment"])
        XCTAssertTrue(gitSucceeds(["merge-base", "--is-ancestor", "feature/payment", "HEAD"]), "事前準備: HEAD には取り込み済み")
        XCTAssertFalse(
            gitSucceeds(["merge-base", "--is-ancestor", "feature/payment", "refs/remotes/origin/feature/payment"]),
            "事前準備: 上流には取り込まれていない"
        )

        let (app, window) = openRefBrowser()
        defer { app.terminate() }

        let row = window.staticTexts["ref-row-feature/payment"]
        chooseContextMenu(app, on: row, item: "削除...")
        pressAlertButton(app, title: "削除")

        let forceButton = app.buttons["強制的に削除"].firstMatch
        XCTAssertTrue(forceButton.waitForExistence(timeout: 30), "強制削除の確認が出ない")
        XCTAssertEqual(try localBranches().sorted(), ["feature/payment", "main"], "強制削除の確認の前に消えてはいけない")
        forceButton.click()

        waitUntil("feature/payment が消える") { (try? self.localBranches()) == ["main"] }
        waitUntilGone(row)
    }

    /// 左の一覧で「タグ」を選び、タグの行の「削除...」→ 確認で「削除」を押すと、そのタグだけが消える。
    func testRefBrowserDeletesTag() throws {
        try git(["tag", "v1.0.0"])
        try git(["tag", "-a", "v1.1.0", "-m", "Release 1.1.0"])

        let (app, window) = openRefBrowser()
        defer { app.terminate() }

        let tagsCategory = window.staticTexts["ref-category-tags"]
        XCTAssertTrue(tagsCategory.waitForExistence(timeout: 30), "左の一覧に「タグ」が出ない")
        tagsCategory.click()

        let row = window.staticTexts["ref-row-v1.0.0"]
        chooseContextMenu(app, on: row, item: "削除...")
        pressAlertButton(app, title: "削除")

        waitUntil("v1.0.0 が消える") { (try? self.gitLine(["tag", "--list"])) == "v1.1.0" }
        waitUntilGone(row)
        XCTAssertTrue(window.staticTexts["ref-row-v1.1.0"].exists, "選んでいないタグは一覧に残ること")
    }

    // MARK: - Create Tag

    /// 「注釈つき」（既定で on）のままメッセージを入れて Create を押すと、注釈つきタグができ、メッセージが記録される。
    func testCreateAnnotatedTagWithMessage() throws {
        let app = launch(action: "tag")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Create Tag — sample-shop")

        let createButton = window.buttons["create-tag-button"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        let annotated = window.checkBoxes["create-tag-annotated"]
        XCTAssertTrue(annotated.waitForExistence(timeout: 10))
        XCTAssertEqual(annotated.value as? Int, 1, "注釈つきが既定であること")

        typeText("v1.0.0", into: window.textFields["create-tag-name"])

        // メッセージの欄（TextEditor）は textView として見えることが多い。見えなければ識別子で種類を問わず探す。
        var messageEditor = window.textViews["create-tag-message"]
        if !messageEditor.waitForExistence(timeout: 5) {
            messageEditor = anyElement("create-tag-message", in: window)
        }
        typeText("Release 1.0.0", into: messageEditor)

        waitUntilEnabled(createButton)
        createButton.click()
        waitUntilGone(window)

        XCTAssertEqual(try gitLine(["tag", "--list"]), "v1.0.0")
        XCTAssertEqual(try gitLine(["cat-file", "-t", "refs/tags/v1.0.0"]), "tag", "注釈つきタグはタグのオブジェクトになること")
        XCTAssertEqual(try gitLine(["for-each-ref", "--format=%(contents)", "refs/tags/v1.0.0"]), "Release 1.0.0")
        XCTAssertEqual(try gitLine(["rev-parse", "refs/tags/v1.0.0^{commit}"]), try gitLine(["rev-parse", "HEAD"]))
    }
}
