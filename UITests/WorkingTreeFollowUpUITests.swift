import XCTest

/// Cleanup のサブモジュール・Stash の競合・Add（フォルダと無視されたファイル）・手元からも消す削除・大文字小文字だけの名前変更を、
/// 実際に操作して確かめるテスト。名前はすべて架空。
final class WorkingTreeFollowUpUITests: TerrapinUITestCase {
    private func fileExists(atRelativePath relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: repo.appendingPathComponent(relativePath).path)
    }

    // MARK: - Cleanup（サブモジュール）

    /// サブモジュール vendor/sample-lib を足してコミットし、親と中の両方に未追跡のファイルを置く。
    private func makeRepositoryWithSubmodule() throws {
        let library = siblingURL("sample-lib")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try git(["-C", library.path, "init", "-b", "main"])
        try "struct Money {}\n".write(to: library.appendingPathComponent("Money.swift"), atomically: true, encoding: .utf8)
        try git(["-C", library.path, "add", "-A"])
        try git(["-C", library.path, "commit", "-m", "Add money"])
        // ローカルパスのサブモジュールを足すための許可（準備だけ。アプリには渡さない）。
        try git(["-c", "protocol.file.allow=always", "submodule", "add", library.path, "vendor/sample-lib"])
        try git(["commit", "-m", "Add submodule"])
        try write("x\n", to: "top-scratch.txt")
        try write("x\n", to: "vendor/sample-lib/inner-scratch.txt")
    }

    /// 既定ではサブモジュールの中は一覧に出ない。「サブモジュールの中も対象にする」を入れると中のものも出て、両方が消える。
    func testCleanupIncludesSubmodulesOnlyWhenChosen() throws {
        try makeRepositoryWithSubmodule()

        let app = launch(action: "cleanup")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Cleanup — sample-shop")

        XCTAssertTrue(window.staticTexts["top-scratch.txt"].waitForExistence(timeout: 30), "親の未追跡のファイルが一覧に出ない")
        XCTAssertFalse(window.staticTexts["vendor/sample-lib/inner-scratch.txt"].exists, "既定ではサブモジュールの中は出ないこと")

        let toggle = window.checkBoxes["cleanup-include-submodules"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "「サブモジュールの中も対象にする」が見つからない")
        XCTAssertEqual(toggle.value as? Int, 0, "既定は含めないこと")
        toggle.click()
        XCTAssertTrue(
            window.staticTexts["vendor/sample-lib/inner-scratch.txt"].waitForExistence(timeout: 30),
            "サブモジュールの中の未追跡のファイルが一覧に出ない"
        )

        let deleteButton = window.buttons["cleanup-delete-button"]
        waitUntilEnabled(deleteButton)
        deleteButton.click()
        pressAlertButton(app, title: "完全に削除する")

        waitForText(identifier: "cleanup-notice", containing: "2 個を完全に削除しました", in: window)
        XCTAssertFalse(fileExists(atRelativePath: "top-scratch.txt"))
        XCTAssertFalse(fileExists(atRelativePath: "vendor/sample-lib/inner-scratch.txt"))
        XCTAssertTrue(fileExists(atRelativePath: "vendor/sample-lib/Money.swift"), "サブモジュールの追跡中のファイルは残ること")
        XCTAssertEqual(try read("README.md"), "v1\n")
    }

    // MARK: - Stash（競合）

    /// README.md の変更を stash してから、別の内容をコミットしておく（Pop すると競合する）。
    private func makeConflictingStash() throws {
        try write("stash side\n", to: "README.md")
        try git(["stash", "push", "-m", "wip readme"])
        try write("committed side\n", to: "README.md")
        try git(["commit", "-am", "Change readme"])
        XCTAssertEqual(try statusLines(), [], "事前準備: 作業ツリーはきれい")
    }

    /// Pop が競合で止まると、stash が残っている案内と競合しているファイルが出る。
    /// 「競合の解決を開く」で競合の解決の画面が開き、そのファイルが並ぶ。
    func testStashPopConflictKeepsStashAndOpensConflicts() throws {
        try makeConflictingStash()

        let app = launch(action: "stash-pop")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Stash — sample-shop")

        let popButton = window.buttons["stash-list-pop"]
        XCTAssertTrue(popButton.waitForExistence(timeout: 30))
        waitUntilEnabled(popButton, timeout: 30)
        popButton.click()

        waitForText(identifier: "stash-conflict-guide", containing: "消えずに一覧に残っています", in: window, timeout: 60)
        waitForText(identifier: "stash-conflict-paths", containing: "README.md", in: window)
        let stashes = try git(["stash", "list", "--format=%gs"]).split(separator: "\n").map(String.init)
        XCTAssertEqual(stashes.count, 1, "競合で止まっても stash は残ること: \(stashes)")
        XCTAssertTrue(stashes.first?.contains("wip readme") == true)
        XCTAssertEqual(try statusLines(), ["UU README.md"], "README.md が競合の状態になること")

        let openButton = window.buttons["stash-conflict-open"]
        XCTAssertTrue(openButton.waitForExistence(timeout: 10), "「競合の解決を開く」が出ない")
        openButton.click()

        // 競合の解決の画面は、読み込みのあとで題名が変わる（途中の操作が無いときは「途中の操作はありません」）。
        let conflicts = app.windows.matching(
            NSPredicate(format: "title ENDSWITH %@ AND NOT (title BEGINSWITH %@)", "— sample-shop", "Stash")
        ).firstMatch
        XCTAssertTrue(conflicts.waitForExistence(timeout: 30), "競合の解決の画面が開かない")
        XCTAssertTrue(conflicts.buttons["conflicts-ours"].waitForExistence(timeout: 30), "競合しているファイルの行が出ない")
    }

    // MARK: - Add

    /// 未追跡のフォルダを選ぶと、配下のファイルがまとめて索引に入る（中の無視されたファイルは入らない）。確認は出ない。
    func testAddUntrackedFolderStagesFilesInside() throws {
        try commitWorkingFile("*.log\n", to: ".gitignore", message: "Ignore logs")
        let folder = repo.appendingPathComponent("Sources/Payment")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write("struct Cart {}\n", to: "Sources/Payment/Cart.swift")
        try write("struct Total {}\n", to: "Sources/Payment/Total.swift")
        try write("trace\n", to: "Sources/Payment/trace.log")
        XCTAssertEqual(try statusLines(), ["?? Sources/"], "事前準備: 未追跡のフォルダが 1 つ")

        let app = launch(action: "add", selecting: ["Sources/Payment"])
        defer { app.terminate() }

        waitUntil("フォルダの中のファイルが索引に入る", timeout: 60) {
            (try? self.statusLines()) == ["A  Sources/Payment/Cart.swift", "A  Sources/Payment/Total.swift"]
        }
        XCTAssertEqual(try gitLine(["ls-files", "--cached", "--", "Sources/Payment/trace.log"]), "", "無視されたファイルは入らないこと")
        XCTAssertFalse(app.buttons["強制的に追加"].exists, "フォルダの追加では強制追加の確認は出ないこと")
    }

    /// 無視されたファイルを選ぶと追加されず理由の確認が出る。一緒に選んだ変更は先に追加される。「強制的に追加」で -f で入る。
    func testAddIgnoredFileAsksBeforeForcing() throws {
        try commitWorkingFile("*.log\n", to: ".gitignore", message: "Ignore logs")
        try write("debug\n", to: "debug.log")
        try write("v2\n", to: "README.md")

        let app = launch(action: "add", selecting: ["README.md", "debug.log"])
        defer { app.terminate() }

        let forceButton = app.buttons["強制的に追加"].firstMatch
        XCTAssertTrue(forceButton.waitForExistence(timeout: 60), "無視されたファイルの確認が出ない")
        XCTAssertTrue(app.staticTexts["無視されているため追加しませんでした"].firstMatch.exists, "追加しなかった理由が出ない")
        XCTAssertEqual(try statusLines(), ["M  README.md"], "確認の前に、無視されていないものだけが追加されていること")
        XCTAssertEqual(try gitLine(["ls-files", "--cached", "--", "debug.log"]), "")

        forceButton.click()
        waitUntil("debug.log が強制的に索引に入る") {
            (try? self.statusLines()) == ["A  debug.log", "M  README.md"]
        }
    }

    /// 確認で「キャンセル」を押すと、無視されたファイルは索引に入らない。
    func testAddIgnoredFileCancelLeavesItOut() throws {
        try commitWorkingFile("*.log\n", to: ".gitignore", message: "Ignore logs")
        try write("debug\n", to: "debug.log")

        let app = launch(action: "add", selecting: ["debug.log"])
        defer { app.terminate() }

        XCTAssertTrue(app.buttons["強制的に追加"].firstMatch.waitForExistence(timeout: 60), "無視されたファイルの確認が出ない")
        pressAlertButton(app, title: "キャンセル")
        waitUntilGone(app.buttons["強制的に追加"].firstMatch)
        XCTAssertEqual(try statusLines(), [])
        XCTAssertEqual(try gitLine(["ls-files", "--cached", "--", "debug.log"]), "", "キャンセルでは追加されないこと")
    }

    // MARK: - Git から削除（手元からも消す）

    /// 「手元のファイルは残す」を外して実行すると、索引からも手元からも消える（git rm）。
    func testRemoveAlsoDeletesWorkingCopyWhenNotKept() throws {
        try commitWorkingFile("v1\n", to: "CartView.swift", message: "Add cart view")

        let app = launch(action: "remove", selecting: ["CartView.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Git から削除 — sample-shop")

        let keep = window.checkBoxes["remove-keep-working-copy"]
        XCTAssertTrue(keep.waitForExistence(timeout: 10))
        keep.click()
        waitUntil("「手元のファイルは残す」が外れる") { (keep.value as? Int) == 0 }

        let removeButton = window.buttons["remove-button"]
        waitUntilEnabled(removeButton)
        removeButton.click()
        pressAlertButton(app, title: "削除")
        waitUntilGone(window)

        XCTAssertEqual(try statusLines(), ["D  CartView.swift"], "索引から消え、未追跡としても残らないこと")
        XCTAssertFalse(fileExists(atRelativePath: "CartView.swift"), "手元のファイルも消えること")
        XCTAssertEqual(try read("README.md"), "v1\n")
    }

    // MARK: - 名前を変更（大文字小文字だけ）

    /// cartview.swift → CartView.swift。macOS の既定（大文字小文字を区別しない）のファイルシステムでも、git のリネームになる。
    func testRenameChangingCaseOnlyIsGitRename() throws {
        try commitWorkingFile("struct CartView {}\n", to: "cartview.swift", message: "Add cart view")

        let app = launch(action: "rename", selecting: ["cartview.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "名前を変更 — sample-shop")

        replaceFieldText("CartView.swift", in: window.textFields["rename-name"])
        let renameButton = window.buttons["rename-button"]
        waitUntilEnabled(renameButton)
        renameButton.click()
        waitUntilGone(window)

        XCTAssertEqual(try statusLines(), ["R  cartview.swift -> CartView.swift"], "git のリネームとして索引に載ること")
        XCTAssertEqual(try git(["ls-files"]).split(separator: "\n").map(String.init).sorted(), ["CartView.swift", "README.md"])
        let names = try FileManager.default.contentsOfDirectory(atPath: repo.path)
        XCTAssertTrue(names.contains("CartView.swift"), "手元の名前も変わること: \(names)")
        XCTAssertFalse(names.contains("cartview.swift"), "元の名前が残っていないこと: \(names)")
        XCTAssertEqual(try read("CartView.swift"), "struct CartView {}\n")
    }
}
