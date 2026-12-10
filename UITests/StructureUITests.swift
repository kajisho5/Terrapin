import XCTest

// MARK: - 画面テストで共通に使う道具（このファイルより後に足したテストでも使う）

extension TerrapinUITestCase {
    /// 一時フォルダの中の、リポジトリとは別の場所（ローカルの別リポジトリや bare リポジトリの置き場）。
    func siblingURL(_ name: String) -> URL {
        base.appendingPathComponent(name)
    }

    /// 環境変数を足して起動する（引数は `launch(action:)` と同じ）。
    func launch(action: String, extraEnvironment: [String: String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test", "--action", action, "--target", repo.path] + launchLanguage
        app.launchEnvironment = gitEnvironment.merging(extraEnvironment) { _, new in new }
        app.launch()
        return app
    }

    /// 識別子で部品を探す（種類を問わない。一覧の行や Label のように、種類が環境で変わりうるもの向け）。
    func anyElement(_ identifier: String, in window: XCUIElement) -> XCUIElement {
        identified(identifier, in: window.descendants(matching: .any))
    }

    /// `query` の中で識別子が `identifier` の部品。
    /// 文字列での照会（`query["…"]`）は 128 文字を超える文字列を受け付けず、照会のたびに例外になる（XCUITest の制限。
    /// 例外の文面が、identifier の述語で照会するよう案内している）。監視フォルダの行のように絶対パスを含む識別子は
    /// 一時フォルダの深さだけで 128 文字を超えるので、そのときは identifier の述語で絞る。短い識別子はこれまでどおり。
    func identified(_ identifier: String, in query: XCUIElementQuery) -> XCUIElement {
        guard identifier.utf16.count > 128 else { return query[identifier].firstMatch }
        return query.matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
    }

    /// 表示されている文字（label か value）に `text` を含む部品。
    func elementContaining(_ text: String, in window: XCUIElement) -> XCUIElement {
        window.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text))
            .firstMatch
    }

    /// 部品の label か value（文字のとき）。
    func shownText(_ element: XCUIElement) -> String {
        let value = element.value as? String ?? ""
        return element.label.isEmpty ? value : element.label + " " + value
    }

    /// 識別子の付いた部品の表示文字に `text` が含まれるまで待つ。
    /// 画面全体から文字で探すと、部品の多い画面では問い合わせが時間切れになるため、識別子で 1 つに絞ってから中身を見る。
    func waitForText(identifier: String, containing text: String, in window: XCUIElement, timeout: TimeInterval = 30) {
        let element = anyElement(identifier, in: window)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "部品 \(identifier) が見つからない（「\(text)」を待っていた）")
        waitUntil("\(identifier) に「\(text)」が出る") { self.shownText(element).contains(text) }
    }

    /// 部品の表示文字が `text` になるまで待つ。
    func waitForText(_ element: XCUIElement, equals text: String, timeout: TimeInterval = 30) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "部品が見つからない（「\(text)」を待っていた）")
        let matched = expectation(
            for: NSPredicate(format: "label == %@ OR value == %@", text, text), evaluatedWith: element
        )
        wait(for: [matched], timeout: timeout)
    }

    /// 確認の NSAlert のボタンを押す（DailyUITests と同じ押し方。アプリ全体からボタンの文字で探す）。
    func pressAlertButton(_ app: XCUIApplication, title: String) {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "確認のダイアログに「\(title)」が出ない")
        button.click()
    }

    /// 入力欄に入力の候補（AutoFill）の小窓が出ていれば、Esc で閉じる。
    /// 窓が開いた直後に絞り込みの欄が入力を受け付ける状態になると、macOS がこの小窓を出すことがあり、
    /// 下の行を覆ってクリックが届かなかった（PR #115 の実行 48558444297。小窓は「SafariPlatformSupportAutoCompleteWindow」）。
    func dismissAutoFillPopup(_ app: XCUIApplication) {
        let popup = app.windows["SafariPlatformSupportAutoCompleteWindow"]
        guard popup.exists else { return }
        app.typeKey(.escape, modifierFlags: [])
        waitUntilGone(popup)
    }

    /// ショートカットメニューから項目を選ぶ。
    func chooseContextMenu(_ app: XCUIApplication, on element: XCUIElement, item: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "ショートカットメニューを開く行が見つからない")
        dismissAutoFillPopup(app)
        element.rightClick()
        let menuItem = app.menuItems[item].firstMatch
        XCTAssertTrue(menuItem.waitForExistence(timeout: 10), "ショートカットメニューに「\(item)」が出ない")
        menuItem.click()
    }

    /// 横並びの切り替え（segmented の Picker）で項目を選ぶ。macOS では radioButton として見えることが多い。
    func chooseSegment(_ title: String, in window: XCUIElement) {
        let radio = window.radioButtons[title].firstMatch
        if radio.waitForExistence(timeout: 5) {
            radio.click()
            return
        }
        let button = window.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "切り替えの「\(title)」が見つからない")
        button.click()
    }

    /// 設定画面のタブを選ぶ。macOS 26 の実行機では、設定画面のタブは Tab として見えた（radioButton では見つからなかった）。
    func chooseSettingsTab(_ title: String, in window: XCUIElement) {
        let tab = window.tabs[title].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "設定画面のタブ「\(title)」が見つからない")
        tab.click()
    }

    /// リポジトリの中のファイルを読む。
    func read(_ relativePath: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 行ごとに分けて並べ替えた `git status --porcelain` の結果。
    func statusLines() throws -> [String] {
        try git(["status", "--porcelain"]).split(separator: "\n").map(String.init).sorted()
    }
}

// MARK: - 状態の一覧・Worktree・Submodule

/// 状態の一覧（Check for Modifications）・Worktree・Submodule の画面を実際に操作して確かめるテスト。名前はすべて架空。
final class StructureUITests: TerrapinUITestCase {
    // MARK: 状態の一覧

    /// 変更したファイルと未追跡のファイルが一覧に出て、「未追跡を表示」を外すと未追跡だけが消える。
    func testStatusListsChangesAndHidesUntracked() throws {
        try write("v2\n", to: "README.md")
        try write("memo\n", to: "notes.txt")
        XCTAssertEqual(try statusLines(), [" M README.md", "?? notes.txt"], "事前準備: 変更 1 つと未追跡 1 つ")

        let app = launch(action: "status")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Check for Modifications — sample-shop")

        let readme = window.staticTexts["status-path-README.md"]
        let notes = window.staticTexts["status-path-notes.txt"]
        XCTAssertTrue(readme.waitForExistence(timeout: 30), "変更した README.md が一覧に出ない")
        XCTAssertTrue(notes.waitForExistence(timeout: 10), "未追跡の notes.txt が一覧に出ない")
        waitForText(window.staticTexts["status-file-count"], equals: "2 / 2 ファイル")

        // 「未追跡を表示」は既定で on。外すと読み直され、未追跡の行だけが消える。
        let showUntracked = window.checkBoxes["status-show-untracked"]
        XCTAssertTrue(showUntracked.waitForExistence(timeout: 10))
        showUntracked.click()
        waitUntilGone(notes)
        XCTAssertTrue(readme.exists, "変更したファイルは残ること")
        waitForText(window.staticTexts["status-file-count"], equals: "1 / 1 ファイル")

        // もう一度入れると戻る。
        showUntracked.click()
        XCTAssertTrue(notes.waitForExistence(timeout: 30), "未追跡を表示に戻しても notes.txt が出ない")

        // 表示を切り替えただけなので、git の状態は変わらない。
        XCTAssertEqual(try statusLines(), [" M README.md", "?? notes.txt"])
    }

    /// 絞り込みの欄に文字を入れると、名前に含むファイルだけが一覧に残る。
    func testStatusFilterNarrowsList() throws {
        try write("v2\n", to: "README.md")
        try write("memo\n", to: "notes.txt")

        let app = launch(action: "status")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Check for Modifications — sample-shop")

        let readme = window.staticTexts["status-path-README.md"]
        XCTAssertTrue(readme.waitForExistence(timeout: 30), "README.md が一覧に出ない")
        XCTAssertTrue(window.staticTexts["status-path-notes.txt"].waitForExistence(timeout: 10))

        typeText("notes", into: window.textFields["status-filter"])
        waitUntilGone(readme)
        XCTAssertTrue(window.staticTexts["status-path-notes.txt"].exists)
        waitForText(window.staticTexts["status-file-count"], equals: "1 / 2 ファイル")
    }

    /// 行のショートカットメニューの「Revert...」→ 確認で「変更を捨てる」を押すと、そのファイルだけ元に戻る。
    func testStatusRevertFromContextMenu() throws {
        try write("v1\n", to: "CartView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add cart view"])
        try write("v2\n", to: "README.md")
        try write("v2\n", to: "CartView.swift")

        let app = launch(action: "status")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Check for Modifications — sample-shop")

        chooseContextMenu(app, on: window.staticTexts["status-path-README.md"], item: "Revert...")
        pressAlertButton(app, title: "変更を捨てる")

        waitUntil("README.md が元に戻る") { (try? self.read("README.md")) == "v1\n" }
        XCTAssertEqual(try read("CartView.swift"), "v2\n", "選んでいないファイルは変わらないこと")
        XCTAssertEqual(try statusLines(), [" M CartView.swift"])
        // 一覧も読み直され、戻したファイルは消える。
        waitUntilGone(window.staticTexts["status-path-README.md"])
    }

    // MARK: Worktree

    /// 「新しいブランチ」でワークツリーを作ると `git worktree list` に現れ、ショートカットメニューの「削除...」で消える。
    func testWorktreeCreateWithNewBranchAndRemove() throws {
        let folderName = "sample-shop-feature-payment"
        func registered() -> Bool {
            guard let list = try? self.git(["worktree", "list", "--porcelain"]) else { return false }
            return list.split(separator: "\n").contains { $0.hasPrefix("worktree ") && $0.hasSuffix("/" + folderName) }
        }

        let app = launch(action: "worktrees")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Worktrees — sample-shop")

        let toggle = window.buttons["worktree-create-toggle"]
        waitUntilEnabled(toggle)
        toggle.click()

        chooseSegment("新しいブランチ", in: window)
        typeText("feature/payment", into: window.textFields["worktree-new-branch"])
        // フォルダ名は空のまま（リポジトリ名-ブランチ名 が使われる）。置き場所は親リポジトリと同じフォルダが既定。
        let createButton = window.buttons["worktree-create-button"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        waitUntilEnabled(createButton)
        createButton.click()

        waitUntil("ワークツリーが登録される") { registered() }
        XCTAssertTrue(try localBranches().contains("feature/payment"), "新しいブランチが作られていない")
        let created = siblingURL(folderName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: created.appendingPathComponent("README.md").path), "フォルダに中身が展開されていない")
        XCTAssertEqual(try gitLine(["-C", created.path, "rev-parse", "--abbrev-ref", "HEAD"]), "feature/payment")
        XCTAssertEqual(try currentBranch(), "main", "元のワークツリーのブランチは変わらないこと")

        // 一覧に行が増える。ショートカットメニューから削除し、確認で「削除」を押す。
        let row = window.staticTexts["worktree-row-\(folderName)"]
        XCTAssertTrue(row.waitForExistence(timeout: 30), "作ったワークツリーが一覧に出ない")
        chooseContextMenu(app, on: row, item: "削除...")
        pressAlertButton(app, title: "削除")

        waitUntil("ワークツリーの登録が消える") { !registered() }
        XCTAssertFalse(FileManager.default.fileExists(atPath: created.path), "フォルダが残っている")
        XCTAssertTrue(try localBranches().contains("feature/payment"), "ブランチは残ること")
        waitUntilGone(row)
    }

    // MARK: Submodule

    /// サブモジュールにするローカルの別リポジトリ（sample-lib）を作る。
    private func makeLibraryRepository() throws -> URL {
        let library = siblingURL("sample-lib")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try git(["-C", library.path, "init", "-b", "main"])
        try "struct Money {}\n".write(to: library.appendingPathComponent("Money.swift"), atomically: true, encoding: .utf8)
        try git(["-C", library.path, "add", "-A"])
        try git(["-C", library.path, "commit", "-m", "Add money"])
        return library
    }

    /// URL と置き場所を入れて「追加」を押す。
    private func addSubmodule(in window: XCUIElement, url: String, path: String) {
        let toggle = window.buttons["submodule-add-toggle"]
        waitUntilEnabled(toggle)
        toggle.click()
        typeText(url, into: window.textFields["submodule-url"])
        typeText(path, into: window.textFields["submodule-path"])
        let addButton = window.buttons["submodule-add-button"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 10))
        waitUntilEnabled(addButton)
        addButton.click()
    }

    /// ローカルのリポジトリを追加すると、.gitmodules と索引に載り、一覧に行が出る。
    ///
    /// git 2.38.1 以降、`git submodule add` の中の clone ではローカルパス（file 転送）が既定で禁止される
    /// （`protocol.file.allow` が既定で `user`）。ここでは利用者が設定で許可した場合を、
    /// 環境変数の設定（GIT_CONFIG_COUNT など。`git -c` と同じ扱いで、clone の子プロセスにも引き継がれる）で再現する。
    func testSubmoduleAddLocalRepositoryWhenFileProtocolAllowed() throws {
        let library = try makeLibraryRepository()
        let allowFile = [
            "GIT_CONFIG_COUNT": "1",
            "GIT_CONFIG_KEY_0": "protocol.file.allow",
            "GIT_CONFIG_VALUE_0": "always",
        ]
        let app = launch(action: "submodules", extraEnvironment: allowFile)
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Submodules — sample-shop")

        addSubmodule(in: window, url: library.path, path: "vendor/sample-lib")

        XCTAssertTrue(anyElement("structure-hint", in: window).waitForExistence(timeout: 60), "追加の案内が出ない")
        XCTAssertTrue(window.staticTexts["submodule-row-vendor/sample-lib"].waitForExistence(timeout: 30), "一覧に行が出ない")

        XCTAssertEqual(try gitLine(["config", "-f", ".gitmodules", "submodule.vendor/sample-lib.path"]), "vendor/sample-lib")
        XCTAssertEqual(try gitLine(["config", "-f", ".gitmodules", "submodule.vendor/sample-lib.url"]), library.path)
        // 索引にはサブモジュール（mode 160000）として、相手の HEAD のコミットが記録される。
        let staged = try gitLine(["ls-files", "-s", "--", "vendor/sample-lib"])
        let libraryHead = try gitLine(["-C", library.path, "rev-parse", "HEAD"])
        XCTAssertTrue(staged.hasPrefix("160000 \(libraryHead) "), "索引の記録が違う: \(staged)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: repo.appendingPathComponent("vendor/sample-lib/Money.swift").path))
        // コミットはしない（画面の案内どおり、Commit 画面でコミットする）。
        XCTAssertEqual(try gitLine(["log", "--format=%s"]), "first")
    }

    /// 許可の設定が無いとき、ローカルのリポジトリの追加は git に断られ、その理由（git の出力）が画面に出る。
    /// .gitmodules も索引も変わらない。
    func testSubmoduleAddLocalRepositoryShowsGitRefusal() throws {
        let library = try makeLibraryRepository()
        let app = launch(action: "submodules")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Submodules — sample-shop")

        addSubmodule(in: window, url: library.path, path: "vendor/sample-lib")

        // git が断った理由が画面に出る。
        waitForText(identifier: "error-text", containing: "transport 'file' not allowed", in: window, timeout: 60)
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent(".gitmodules").path), ".gitmodules ができてはいけない")
        XCTAssertEqual(try gitLine(["ls-files", "-s", "--", "vendor/sample-lib"]), "", "索引に載ってはいけない")
        XCTAssertFalse(window.staticTexts["submodule-row-vendor/sample-lib"].exists)
    }
}
