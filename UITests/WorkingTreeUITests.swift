import XCTest

// MARK: - 作業ツリーまわりの画面テストで共通に使う道具

extension TerrapinUITestCase {
    /// `--ui-test --action <名前> --target <リポジトリ> --selected <パス>...` で起動する（パスはリポジトリの中の相対パス）。
    func launch(action: String, selecting relativePaths: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["--ui-test", "--action", action, "--target", repo.path]
        for path in relativePaths { arguments += ["--selected", repo.appendingPathComponent(path).path] }
        app.launchArguments = arguments + launchLanguage
        app.launchEnvironment = gitEnvironment
        app.launch()
        return app
    }

    /// フォルダを作りながらファイルを書き、そのファイルだけをコミットする。
    func commitWorkingFile(_ text: String, to relativePath: String, message: String) throws {
        let url = repo.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(text, to: relativePath)
        try git(["add", "--", relativePath])
        try git(["commit", "-m", message])
    }

    /// 入力欄の中身を全部入れ替える（クリックして全選択し、打ち込む）。
    func replaceFieldText(_ text: String, in field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 10), "入力欄が見つからない")
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }

    /// 識別子の付いた部品（複数あれば全部）と、その中の文字を合わせた表示文字。
    /// 並び（HStack など）に付けた識別子が、並び自体に付くか中の部品に付くかは環境で変わるため、どちらでも読めるようにする。
    func combinedText(identifier: String, in window: XCUIElement) -> String {
        let matches = window.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex
        var parts: [String] = []
        for element in matches {
            parts.append(shownText(element))
            parts += element.staticTexts.allElementsBoundByIndex.map { shownText($0) }
        }
        return parts.joined(separator: " ")
    }
}

/// Stash 一覧（Apply・Drop）・Add・Cleanup・Git から削除 の画面を実際に操作して確かめるテスト。名前はすべて架空。
final class WorkingTreeUITests: TerrapinUITestCase {
    // MARK: - Stash 一覧

    /// README.md の変更を stash し、そのあと CartView.swift だけを変えた状態にする（stash に入っていない変更が 1 つある）。
    private func makeStashAndOtherChange() throws {
        try commitWorkingFile("v1\n", to: "CartView.swift", message: "Add cart view")
        try write("v2\n", to: "README.md")
        try git(["stash", "push", "-m", "wip cart"])
        try write("v2\n", to: "CartView.swift")
        XCTAssertEqual(try statusLines(), [" M CartView.swift"], "事前準備: stash に入っていない変更だけが残っていること")
        XCTAssertEqual(try git(["stash", "list"]).split(separator: "\n").count, 1)
    }

    /// Apply: 変更が作業ツリーに戻り、stash は一覧に残る。
    func testStashListApplyKeepsStashAndRestoresChanges() throws {
        try makeStashAndOtherChange()

        let app = launch(action: "stash-pop")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Stash — sample-shop")

        // 読み込みが終わると先頭の stash が選ばれ、ボタンが押せるようになる。
        let applyButton = window.buttons["stash-list-apply"]
        XCTAssertTrue(applyButton.waitForExistence(timeout: 30))
        waitUntilEnabled(applyButton, timeout: 30)
        applyButton.click()

        waitForText(identifier: "stash-list-notice", containing: "一覧には残しています", in: window)

        let stashes = try git(["stash", "list", "--format=%gs"]).split(separator: "\n").map(String.init)
        XCTAssertEqual(stashes.count, 1, "Apply では stash が残ること: \(stashes)")
        XCTAssertTrue(stashes.first?.contains("wip cart") == true, "残っているのは元の stash であること: \(stashes)")
        XCTAssertEqual(try statusLines(), [" M CartView.swift", " M README.md"], "stash の変更が戻り、元からの変更も残ること")
        XCTAssertEqual(try read("README.md"), "v2\n")
        XCTAssertEqual(try read("CartView.swift"), "v2\n")
    }

    /// Drop: 確認で「Drop」を押すと stash が消え、作業ツリーは変わらない。
    func testStashListDropAfterConfirmationKeepsWorkingTree() throws {
        try makeStashAndOtherChange()

        let app = launch(action: "stash-pop")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Stash — sample-shop")

        let dropButton = window.buttons["stash-list-drop"]
        XCTAssertTrue(dropButton.waitForExistence(timeout: 30))
        waitUntilEnabled(dropButton, timeout: 30)
        dropButton.click()
        pressAlertButton(app, title: "Drop")

        waitForText(identifier: "stash-list-notice", containing: "を削除しました", in: window)

        XCTAssertEqual(try git(["stash", "list"]), "", "stash が消えること")
        XCTAssertEqual(try statusLines(), [" M CartView.swift"], "作業ツリーは変わらないこと")
        XCTAssertEqual(try read("README.md"), "v1\n", "stash の中身は戻らないこと")
        XCTAssertEqual(try read("CartView.swift"), "v2\n")
    }

    // MARK: - Stash Save（選んだファイルだけ）

    /// Finder で 1 つのファイルを選んで Stash Save を開くと「選んだ 1 個のファイルだけ」が選ばれていて、
    /// 保存するとそのファイルの変更だけが stash に入り、ほかの変更と未追跡のファイルは手元に残る。
    func testStashSaveOnlySelectedFile() throws {
        try commitWorkingFile("v1\n", to: "CartView.swift", message: "Add cart view")
        try write("v2\n", to: "CartView.swift")
        try write("v2\n", to: "README.md")
        try write("memo\n", to: "notes.txt")
        XCTAssertEqual(try statusLines(), [" M CartView.swift", " M README.md", "?? notes.txt"], "事前準備")

        let app = launch(action: "stash-save", selecting: ["CartView.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Stash Save — sample-shop")

        let scope = anyElement("stash-save-scope", in: window)
        XCTAssertTrue(scope.waitForExistence(timeout: 15), "対象の選択（選んだファイルだけ／すべて）が出ない")
        let onlySelected = window.radioButtons["選んだ 1 個のファイルだけ"].firstMatch
        XCTAssertTrue(onlySelected.waitForExistence(timeout: 10), "「選んだ 1 個のファイルだけ」の選択肢が出ない")
        XCTAssertEqual(onlySelected.value as? Int, 1, "選んだファイルだけが既定で選ばれていない")

        let saveButton = window.buttons["stash-save-button"]
        waitUntilEnabled(saveButton)
        saveButton.click()
        XCTAssertTrue(window.staticTexts["stash-save-result"].waitForExistence(timeout: 30), "保存の結果が表示されない")

        waitUntil("stash が 1 件できる") { (try? self.git(["stash", "list"]))?.isEmpty == false }
        XCTAssertEqual(try gitLine(["stash", "show", "--name-only", "stash@{0}"]), "CartView.swift", "選んだファイルだけが入っていない")
        XCTAssertEqual(try statusLines(), [" M README.md", "?? notes.txt"], "選んでいない変更と未追跡のファイルが残っていない")
        XCTAssertEqual(try read("CartView.swift"), "v1\n")
    }

    // MARK: - Add

    /// Add: 画面は出さずに、選んだ未追跡ファイルを索引に入れる。
    func testAddStagesUntrackedFileWithoutWindow() throws {
        try write("memo\n", to: "notes.txt")
        try write("draft\n", to: "draft.txt")
        XCTAssertEqual(try statusLines(), ["?? draft.txt", "?? notes.txt"], "事前準備: 未追跡が 2 つ")

        let app = launch(action: "add", selecting: ["notes.txt"])
        defer { app.terminate() }

        // 画面が無いので、git の状態が変わるのを待つ。
        waitUntil("notes.txt が索引に入る", timeout: 60) {
            (try? self.statusLines()) == ["?? draft.txt", "A  notes.txt"]
        }
        XCTAssertEqual(try gitLine(["ls-files", "--cached", "--", "notes.txt"]), "notes.txt")
        XCTAssertEqual(try gitLine(["ls-files", "--cached", "--", "draft.txt"]), "", "選んでいないファイルは索引に入らないこと")
    }

    // MARK: - Cleanup

    /// .gitignore（*.log を無視）をコミットし、未追跡の build-output.tmp と無視される debug.log を置く。
    private func makeCleanupFiles() throws {
        try commitWorkingFile("*.log\n", to: ".gitignore", message: "Ignore logs")
        try write("temporary\n", to: "build-output.tmp")
        try write("debug output\n", to: "debug.log")
        let status = try git(["status", "--porcelain", "--ignored"]).split(separator: "\n").map(String.init).sorted()
        XCTAssertEqual(status, ["!! debug.log", "?? build-output.tmp"], "事前準備: 未追跡 1 つと無視 1 つ")
    }

    private func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: repo.appendingPathComponent(relativePath).path)
    }

    /// 既定（未追跡のファイルだけ）で「完全に削除する」を実行すると、未追跡のファイルだけが消える。
    /// 無視されたファイルと追跡中のファイルは残る。
    func testCleanupDeletesUntrackedOnlyByDefault() throws {
        try makeCleanupFiles()

        let app = launch(action: "cleanup")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Cleanup — sample-shop")

        XCTAssertTrue(window.staticTexts["build-output.tmp"].waitForExistence(timeout: 30), "消える予定のファイル名が一覧に出ない")
        let deleteButton = window.buttons["cleanup-delete-button"]
        waitUntilEnabled(deleteButton)
        deleteButton.click()
        pressAlertButton(app, title: "完全に削除する")

        waitForText(identifier: "cleanup-notice", containing: "1 個を完全に削除しました", in: window)
        XCTAssertFalse(exists("build-output.tmp"), "未追跡のファイルが消えること")
        XCTAssertTrue(exists("debug.log"), "既定では無視されたファイルは残ること")
        XCTAssertEqual(try read("README.md"), "v1\n", "追跡中のファイルは残ること")
        XCTAssertTrue(exists(".gitignore"))
        XCTAssertEqual(try statusLines(), [])
    }

    /// 「未追跡と無視されたファイルの両方」に切り替えると、無視されたファイルも一覧に入り、どちらも消える。
    func testCleanupBothAlsoDeletesIgnoredFiles() throws {
        try makeCleanupFiles()

        let app = launch(action: "cleanup")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Cleanup — sample-shop")

        XCTAssertTrue(window.staticTexts["build-output.tmp"].waitForExistence(timeout: 30), "消える予定のファイル名が一覧に出ない")
        chooseSegment("未追跡と無視されたファイルの両方", in: window)
        XCTAssertTrue(window.staticTexts["debug.log"].waitForExistence(timeout: 30), "切り替えても無視されたファイルが一覧に出ない")

        let deleteButton = window.buttons["cleanup-delete-button"]
        waitUntilEnabled(deleteButton)
        deleteButton.click()
        pressAlertButton(app, title: "完全に削除する")

        waitForText(identifier: "cleanup-notice", containing: "2 個を完全に削除しました", in: window)
        XCTAssertFalse(exists("build-output.tmp"), "未追跡のファイルが消えること")
        XCTAssertFalse(exists("debug.log"), "無視されたファイルも消えること")
        XCTAssertEqual(try read("README.md"), "v1\n", "追跡中のファイルは残ること")
        XCTAssertEqual(try read(".gitignore"), "*.log\n")
    }

    /// 「ゴミ箱に入れる」を実行すると、未追跡のファイルが元の場所から無くなる。
    /// （ゴミ箱の中身はテストの実行役から確かめにくいので、元の場所から消えたことまでを確かめる）
    func testCleanupMovesUntrackedFileToTrash() throws {
        try makeCleanupFiles()

        let app = launch(action: "cleanup")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Cleanup — sample-shop")

        XCTAssertTrue(window.staticTexts["build-output.tmp"].waitForExistence(timeout: 30), "消える予定のファイル名が一覧に出ない")
        let trashButton = window.buttons["cleanup-trash-button"]
        waitUntilEnabled(trashButton)
        trashButton.click()
        pressAlertButton(app, title: "ゴミ箱に入れる")

        waitForText(identifier: "cleanup-notice", containing: "1 個をゴミ箱に入れました", in: window)
        XCTAssertFalse(exists("build-output.tmp"), "未追跡のファイルが元の場所から無くなること")
        XCTAssertTrue(exists("debug.log"), "既定では無視されたファイルは残ること")
        XCTAssertEqual(try read("README.md"), "v1\n", "追跡中のファイルは残ること")
    }

    // MARK: - Git から削除

    /// 「手元のファイルは残す」（既定で on）のまま実行すると、ファイルは残り、索引からだけ消える。
    func testRemoveKeepingWorkingCopyUntracksFile() throws {
        try commitWorkingFile("v1\n", to: "CartView.swift", message: "Add cart view")

        let app = launch(action: "remove", selecting: ["CartView.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Git から削除 — sample-shop")

        let keep = window.checkBoxes["remove-keep-working-copy"]
        XCTAssertTrue(keep.waitForExistence(timeout: 10), "「手元のファイルは残す」が見つからない")
        XCTAssertEqual(keep.value as? Int, 1, "「手元のファイルは残す」は既定で on であること")

        let removeButton = window.buttons["remove-button"]
        waitUntilEnabled(removeButton)
        removeButton.click()
        pressAlertButton(app, title: "削除")
        waitUntilGone(window)

        XCTAssertEqual(try statusLines(), ["?? CartView.swift", "D  CartView.swift"], "索引から消え、手元には未追跡として残ること")
        XCTAssertEqual(try read("CartView.swift"), "v1\n", "手元のファイルは中身ごと残ること")
        XCTAssertEqual(try read("README.md"), "v1\n", "選んでいないファイルは変わらないこと")
    }
}
