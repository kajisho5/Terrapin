import XCTest

/// 状態の一覧（Check for Modifications）からの Diff・Add、無視・競合の行、上流との差（↑↓）の表示と、
/// Cleanup の「無視されたファイルだけ」「フォルダも対象にする」を、実際に操作して確かめるテスト。名前はすべて架空。
final class FileOperationsFollowUpUITests: TerrapinUITestCase {
    private let statusTitle = "Check for Modifications — sample-shop"

    private func fileExists(atRelativePath relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: repo.appendingPathComponent(relativePath).path)
    }

    // MARK: - 状態の一覧

    /// 行のショートカットメニューの「Diff」で、そのファイルの差分画面が開き、作業ツリーの変更が出る。
    func testStatusDiffOpensDiffWindow() throws {
        try write("v2\n", to: "README.md")

        let app = launch(action: "status")
        defer { app.terminate() }
        let window = waitForWindow(app, title: statusTitle)

        chooseContextMenu(app, on: window.staticTexts["status-path-README.md"], item: "Diff")
        let diff = waitForWindow(app, title: "Diff — sample-shop")
        waitForText(identifier: "diff-line-new-1", containing: "v2", in: diff)
        XCTAssertEqual(try statusLines(), [" M README.md"], "差分を見るだけで、git の状態は変わらないこと")
    }

    /// 未追跡の行のショートカットメニューの「Add」で索引に入り、一覧の行が Added に変わる。
    func testStatusAddStagesUntrackedFile() throws {
        try write("memo\n", to: "notes.txt")
        try write("draft\n", to: "draft.txt")

        let app = launch(action: "status")
        defer { app.terminate() }
        let window = waitForWindow(app, title: statusTitle)

        waitForText(identifier: "status-kind-notes.txt", containing: "Untracked", in: window)
        chooseContextMenu(app, on: window.staticTexts["status-path-notes.txt"], item: "Add")

        waitUntil("notes.txt が索引に入る") { (try? self.statusLines()) == ["?? draft.txt", "A  notes.txt"] }
        waitForText(identifier: "status-kind-notes.txt", containing: "Added", in: window)
        XCTAssertTrue(shownText(anyElement("status-kind-draft.txt", in: window)).contains("Untracked"), "選んでいないファイルは未追跡のままであること")
    }

    /// 無視されたファイルは既定では出ず、「無視ファイルも表示」を入れると Ignored の行として出る。
    func testStatusShowsIgnoredFileOnlyWhenChosen() throws {
        try commitWorkingFile("*.log\n", to: ".gitignore", message: "Ignore logs")
        try write("debug output\n", to: "debug.log")
        try write("v2\n", to: "README.md")

        let app = launch(action: "status")
        defer { app.terminate() }
        let window = waitForWindow(app, title: statusTitle)

        XCTAssertTrue(window.staticTexts["status-path-README.md"].waitForExistence(timeout: 30), "変更したファイルが一覧に出ない")
        waitForText(window.staticTexts["status-file-count"], equals: "1 / 1 ファイル")
        XCTAssertFalse(window.staticTexts["status-path-debug.log"].exists, "既定では無視されたファイルは出ないこと")

        let showIgnored = window.checkBoxes["status-show-ignored"]
        XCTAssertTrue(showIgnored.waitForExistence(timeout: 10))
        showIgnored.click()
        XCTAssertTrue(window.staticTexts["status-path-debug.log"].waitForExistence(timeout: 30), "「無視ファイルも表示」で無視されたファイルが出ない")
        waitForText(identifier: "status-kind-debug.log", containing: "Ignored", in: window)
        waitForText(window.staticTexts["status-file-count"], equals: "2 / 2 ファイル")

        showIgnored.click()
        waitUntilGone(window.staticTexts["status-path-debug.log"])
        XCTAssertTrue(fileExists(atRelativePath: "debug.log"), "表示を切り替えるだけで、ファイルは消えないこと")
    }

    /// マージの競合で止まっているファイルは Conflicted の行として出る。
    func testStatusShowsConflictedFile() throws {
        try git(["switch", "-c", "feature/cart"])
        try write("cart side\n", to: "README.md")
        try git(["commit", "-am", "Change readme on cart"])
        try git(["switch", "main"])
        try write("main side\n", to: "README.md")
        try git(["commit", "-am", "Change readme on main"])
        XCTAssertFalse(gitSucceeds(["merge", "feature/cart"]), "事前準備: マージが競合で止まること")
        XCTAssertEqual(try statusLines(), ["UU README.md"])

        let app = launch(action: "status")
        defer { app.terminate() }
        let window = waitForWindow(app, title: statusTitle)

        XCTAssertTrue(window.staticTexts["status-path-README.md"].waitForExistence(timeout: 30), "競合しているファイルが一覧に出ない")
        waitForText(identifier: "status-kind-README.md", containing: "Conflicted", in: window)
        XCTAssertEqual(try statusLines(), ["UU README.md"], "一覧を開くだけで、git の状態は変わらないこと")
    }

    /// 上流より進んでいるコミットと遅れているコミット（最後に取得した時点）の数が、上流の名前と一緒に出る。
    func testStatusShowsAheadAndBehindUpstream() throws {
        let bare = siblingURL("origin-shop.git")
        try git(["init", "--bare", "-b", "main", bare.path])
        try git(["remote", "add", "origin", bare.path])
        try git(["push", "-u", "origin", "main"])
        let teammate = siblingURL("teammate")
        try git(["clone", bare.path, teammate.path])
        try "struct CartView {}\n".write(to: teammate.appendingPathComponent("CartView.swift"), atomically: true, encoding: .utf8)
        try git(["-C", teammate.path, "add", "-A"])
        try git(["-C", teammate.path, "commit", "-m", "Add cart"])
        try git(["-C", teammate.path, "push", "origin", "main"])
        try git(["fetch", "origin"])
        try commitWorkingFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try commitWorkingFile("struct Coupon {}\n", to: "Coupon.swift", message: "Add coupon")

        let app = launch(action: "status")
        defer { app.terminate() }
        let window = waitForWindow(app, title: statusTitle)

        waitForText(anyElement("status-ahead", in: window), equals: "↑2")
        waitForText(anyElement("status-behind", in: window), equals: "↓1")
        waitForText(identifier: "status-upstream", containing: "origin/main", in: window)
    }

    // MARK: - Cleanup

    /// 「無視されたファイルだけ」を選ぶと、一覧が無視されたファイルだけになり、それだけが消える。未追跡のファイルは残る。
    func testCleanupIgnoredOnlyDeletesOnlyIgnoredFiles() throws {
        try commitWorkingFile("*.log\n", to: ".gitignore", message: "Ignore logs")
        try write("temporary\n", to: "build-output.tmp")
        try write("debug output\n", to: "debug.log")

        let app = launch(action: "cleanup")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Cleanup — sample-shop")

        let untrackedRow = window.staticTexts["build-output.tmp"]
        XCTAssertTrue(untrackedRow.waitForExistence(timeout: 30), "消える予定のファイル名が一覧に出ない")
        chooseSegment("無視されたファイルだけ（ビルドの生成物など）", in: window)
        XCTAssertTrue(window.staticTexts["debug.log"].waitForExistence(timeout: 30), "切り替えても無視されたファイルが一覧に出ない")
        waitUntilGone(untrackedRow)

        let deleteButton = window.buttons["cleanup-delete-button"]
        waitUntilEnabled(deleteButton)
        deleteButton.click()
        pressAlertButton(app, title: "完全に削除する")

        waitForText(identifier: "cleanup-notice", containing: "1 個を完全に削除しました", in: window)
        XCTAssertFalse(fileExists(atRelativePath: "debug.log"), "無視されたファイルが消えること")
        XCTAssertTrue(fileExists(atRelativePath: "build-output.tmp"), "未追跡のファイルは残ること")
        XCTAssertEqual(try read(".gitignore"), "*.log\n")
        XCTAssertEqual(try statusLines(), ["?? build-output.tmp"])
    }

    /// 既定では未追跡のフォルダは対象にならない。「フォルダも対象にする」を入れると一覧に出て、中身ごと消える。
    func testCleanupDirectoriesOptionIncludesUntrackedFolder() throws {
        try write("temporary\n", to: "build-output.tmp")
        try write("memo\n", to: "scratch/notes.txt")

        let app = launch(action: "cleanup")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Cleanup — sample-shop")

        XCTAssertTrue(window.staticTexts["build-output.tmp"].waitForExistence(timeout: 30), "消える予定のファイル名が一覧に出ない")
        XCTAssertFalse(window.staticTexts["scratch/"].exists, "既定では未追跡のフォルダは一覧に出ないこと")

        let directories = window.checkBoxes["cleanup-include-directories"]
        XCTAssertTrue(directories.waitForExistence(timeout: 10), "「フォルダも対象にする」が見つからない")
        XCTAssertEqual(directories.value as? Int, 0, "既定は含めないこと")
        directories.click()
        XCTAssertTrue(window.staticTexts["scratch/"].waitForExistence(timeout: 30), "未追跡のフォルダが一覧に出ない")

        let deleteButton = window.buttons["cleanup-delete-button"]
        waitUntilEnabled(deleteButton)
        deleteButton.click()
        pressAlertButton(app, title: "完全に削除する")

        waitForText(identifier: "cleanup-notice", containing: "2 個を完全に削除しました", in: window)
        XCTAssertFalse(fileExists(atRelativePath: "scratch"), "未追跡のフォルダが中身ごと消えること")
        XCTAssertFalse(fileExists(atRelativePath: "build-output.tmp"))
        XCTAssertEqual(try read("README.md"), "v1\n", "追跡中のファイルは残ること")
        XCTAssertEqual(try statusLines(), [])
    }
}
