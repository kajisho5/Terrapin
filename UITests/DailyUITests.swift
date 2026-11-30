import XCTest

/// 日常操作（Stash・Revert・.gitignore への追加・名前変更・Clone・Cleanup）の画面を実際に操作して確かめるテスト。名前はすべて架空。
final class DailyUITests: XCTestCase {
    private var fixture: DailyFixture!

    override func setUpWithError() throws {
        continueAfterFailure = false
        fixture = try DailyFixture()
    }

    override func tearDownWithError() throws {
        fixture?.cleanUp()
    }

    // MARK: - 共通の道具

    /// `--ui-test --action <名前> --target <フォルダ> [--selected <パス>]...` で起動する。
    private func launch(action: String, target: URL, selected: [URL] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["--ui-test", "--action", action, "--target", target.path]
        for url in selected { arguments += ["--selected", url.path] }
        app.launchArguments = arguments + UITestLanguage.japanese
        app.launchEnvironment = fixture.gitEnvironment
        app.launch()
        return app
    }

    private func openWindow(_ app: XCUIApplication, title: String) -> XCUIElement {
        let window = app.windows[title]
        XCTAssertTrue(window.waitForExistence(timeout: 30), "「\(title)」の画面が開かない")
        return window
    }

    private func waitUntilEnabled(_ element: XCUIElement, timeout: TimeInterval = 15) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "ボタンが見つからない")
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: element)
        wait(for: [enabled], timeout: timeout)
    }

    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 30) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        wait(for: [gone], timeout: timeout)
    }

    /// 入力欄の中身を全部入れ替える（クリックして全選択し、打ち込む）。
    private func replaceText(in field: XCUIElement, with text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 10), "入力欄が見つからない")
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }

    /// 確認の NSAlert のボタンを押す。
    /// 製品側は runModal() で出すのでウィンドウとは別の対話ウィンドウになるが、
    /// シートで出る場合にも備えて、アプリ全体からボタンの文字で探す。
    private func pressAlertButton(_ app: XCUIApplication, title: String) {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "確認のダイアログに「\(title)」が出ない")
        button.click()
    }

    // MARK: - Stash

    /// Stash Save: メッセージを入れて保存すると、stash が 1 件でき、作業ツリーの変更が消える。
    func testStashSaveStoresChangesAndCleansWorkingTree() throws {
        try fixture.commitBaseline()
        try fixture.modifyTrackedFiles()
        let app = launch(action: "stash-save", target: fixture.repo)
        defer { app.terminate() }
        let window = openWindow(app, title: "Stash Save — sample-shop")

        let message = window.textFields["stash-save-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.click()
        message.typeText("wip cart changes")

        let saveButton = window.buttons["stash-save-button"]
        waitUntilEnabled(saveButton)
        saveButton.click()

        XCTAssertTrue(window.staticTexts["stash-save-result"].waitForExistence(timeout: 30), "保存の結果が表示されない")

        let stashes = try fixture.git(["stash", "list", "--format=%gs"]).split(separator: "\n").map(String.init)
        XCTAssertEqual(stashes.count, 1, "stash が 1 件できていること")
        XCTAssertTrue(stashes.first?.contains("wip cart changes") == true, "メッセージが記録されていること: \(stashes)")
        XCTAssertEqual(try fixture.statusLines(), [], "作業ツリーの変更が消えていること")
        XCTAssertEqual(try fixture.read("README.md"), "v1\n")
    }

    /// Stash 一覧: 事前に作った stash を一覧で選んで Pop すると、変更が戻り、一覧が空になる。
    func testStashListPopRestoresChangesAndEmptiesStashList() throws {
        try fixture.commitBaseline()
        try fixture.modifyTrackedFiles()
        try fixture.git(["stash", "push", "-m", "wip cart"])
        XCTAssertEqual(try fixture.statusLines(), [], "事前準備: stash したあとは変更が無いこと")

        let app = launch(action: "stash-pop", target: fixture.repo)
        defer { app.terminate() }
        let window = openWindow(app, title: "Stash — sample-shop")

        // 行は「On main: wip cart」のように表示される。表示されている文字で探して選ぶ。
        let row = window.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "wip cart", "wip cart")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "stash の行が一覧に出ない")
        row.click()

        let popButton = window.buttons["stash-list-pop"]
        waitUntilEnabled(popButton)
        popButton.click()

        XCTAssertTrue(window.staticTexts["stash-list-notice"].waitForExistence(timeout: 30), "Pop の結果が表示されない")

        XCTAssertEqual(try fixture.git(["stash", "list"]), "", "Pop したので stash 一覧が空になること")
        XCTAssertEqual(try fixture.statusLines(), [" M CartView.swift", " M README.md"], "変更が作業ツリーに戻ること")
        XCTAssertEqual(try fixture.read("README.md"), "v2\n")
    }

    // MARK: - Revert

    /// Revert: 変更のあるファイルを選んで開き、実行 → 確認で実行すると、そのファイルだけ元に戻る。
    func testRevertDiscardsChangesOfSelectedFileAfterConfirmation() throws {
        try fixture.commitBaseline()
        try fixture.modifyTrackedFiles()
        let app = launch(action: "revert", target: fixture.repo, selected: [fixture.url("README.md")])
        defer { app.terminate() }
        let window = openWindow(app, title: "Revert — sample-shop")

        let revertButton = window.buttons["revert-button"]
        waitUntilEnabled(revertButton)
        revertButton.click()

        pressAlertButton(app, title: "変更を捨てる")
        waitUntilGone(window)

        XCTAssertEqual(try fixture.read("README.md"), "v1\n", "選んだファイルが元に戻ること")
        XCTAssertEqual(try fixture.read("CartView.swift"), "v2\n", "選んでいないファイルは変わらないこと")
        XCTAssertEqual(try fixture.statusLines(), [" M CartView.swift"])
    }

    // MARK: - Add to .gitignore

    /// Add to .gitignore: 未追跡ファイルの候補から「同じ拡張子すべて」を選んで追加すると、.gitignore に行が入り、無視扱いになる。
    func testIgnoreAddsSelectedPatternToGitignore() throws {
        try fixture.commitBaseline()
        try fixture.write("debug output\n", to: "debug.log")
        let app = launch(action: "ignore", target: fixture.repo, selected: [fixture.url("debug.log")])
        defer { app.terminate() }
        let window = openWindow(app, title: "Add to .gitignore — sample-shop")

        // 候補は「debug.log」（最初から選ばれている）と「*.log」。前者を外して後者を選ぶ。
        let byName = window.descendants(matching: .any)["ignore-option-debug.log"].firstMatch
        let byExtension = window.descendants(matching: .any)["ignore-option-*.log"].firstMatch
        XCTAssertTrue(byName.waitForExistence(timeout: 10), "ファイル名の候補が出ない")
        XCTAssertTrue(byExtension.waitForExistence(timeout: 10), "拡張子の候補が出ない")
        byName.click()
        byExtension.click()

        let addButton = window.buttons["ignore-add-button"]
        waitUntilEnabled(addButton)
        addButton.click()

        XCTAssertTrue(window.staticTexts["ignore-result"].waitForExistence(timeout: 30), "追加の結果が表示されない")

        XCTAssertEqual(try fixture.read(".gitignore"), "*.log\n")
        let status = try fixture.git(["status", "--porcelain", "--ignored"]).split(separator: "\n").map(String.init)
        XCTAssertTrue(status.contains("!! debug.log"), "debug.log が無視扱いになること: \(status)")
    }

    // MARK: - 名前を変更

    /// 名前を変更: 追跡中のファイルの新しい名前を入れて実行すると、git がリネームとして扱う。
    func testRenameMovesTrackedFile() throws {
        try fixture.commitBaseline()
        let app = launch(action: "rename", target: fixture.repo, selected: [fixture.url("CartView.swift")])
        defer { app.terminate() }
        let window = openWindow(app, title: "名前を変更 — sample-shop")

        replaceText(in: window.textFields["rename-name"], with: "BasketView.swift")

        let renameButton = window.buttons["rename-button"]
        waitUntilEnabled(renameButton)
        renameButton.click()
        waitUntilGone(window)

        XCTAssertEqual(try fixture.statusLines(), ["R  CartView.swift -> BasketView.swift"])
        XCTAssertFalse(fixture.exists("CartView.swift"))
        XCTAssertEqual(try fixture.read("BasketView.swift"), "v1\n")
    }

    // MARK: - Clone

    /// Clone: 元のリポジトリの場所（ローカルのパス）を入れて Clone すると、保存先にフォルダができ、中に .git がある。
    func testCloneCreatesRepositoryInDestinationFolder() throws {
        // 元になるリポジトリと、保存先の親になる（リポジトリではない）フォルダ。
        let origin = fixture.base.appendingPathComponent("origin-shop")
        let workspace = fixture.base.appendingPathComponent("workspace")
        try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fixture.git(["init", "-b", "main"], in: origin)
        try fixture.write("v1\n", to: "README.md", in: origin)
        try fixture.git(["add", "-A"], in: origin)
        try fixture.git(["commit", "-m", "first"], in: origin)

        let app = launch(action: "clone", target: workspace)
        defer { app.terminate() }
        let window = openWindow(app, title: "Clone")

        // クリップボードに URL があると最初から入っていることがあるので、中身は入れ替える。
        replaceText(in: window.textFields["clone-url"], with: origin.path)
        replaceText(in: window.textFields["clone-folder-name"], with: "cloned-shop")

        let cloneButton = window.buttons["clone-button"]
        waitUntilEnabled(cloneButton)
        cloneButton.click()

        // 完了すると、Clone ボタンが「Finder で表示」に替わる。
        XCTAssertTrue(window.buttons["clone-reveal-button"].waitForExistence(timeout: 60), "Clone が完了しない")

        let cloned = workspace.appendingPathComponent("cloned-shop")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloned.appendingPathComponent(".git").path), "保存先に .git があること")
        XCTAssertEqual(try fixture.read("README.md", in: cloned), "v1\n")
        XCTAssertEqual(try fixture.git(["log", "-1", "--format=%s"], in: cloned).trimmingCharacters(in: .whitespacesAndNewlines), "first")
    }

    // MARK: - Cleanup

    /// Cleanup: 消える予定のファイル名が一覧に出る。削除のボタンは押さない（押せる状態であることだけ確かめる）。
    func testCleanupListsFilesToBeRemovedWithoutDeleting() throws {
        try fixture.commitBaseline()
        try fixture.write("temporary\n", to: "build-output.tmp")
        let app = launch(action: "cleanup", target: fixture.repo)
        defer { app.terminate() }
        let window = openWindow(app, title: "Cleanup — sample-shop")

        XCTAssertTrue(window.staticTexts["build-output.tmp"].waitForExistence(timeout: 30), "消える予定のファイル名が一覧に出ない")
        waitUntilEnabled(window.buttons["cleanup-trash-button"])
        XCTAssertTrue(window.buttons["cleanup-delete-button"].exists)

        // 何も消えていないこと。
        XCTAssertTrue(fixture.exists("build-output.tmp"))
    }
}
