import XCTest

/// 移動・ファイルの情報 の画面を実際に操作して確かめるテスト。名前はすべて架空。
final class FileToolsUITests: TerrapinUITestCase {
    // MARK: - 移動

    /// 追跡中の CartView.swift と、移動先にする Sources フォルダ（追跡中の OrderView.swift を含む）を用意する。
    private func makeFilesForMove() throws {
        try commitWorkingFile("v1\n", to: "CartView.swift", message: "Add cart view")
        try commitWorkingFile("v1\n", to: "Sources/OrderView.swift", message: "Add order view")
    }

    /// 一覧から移動先のフォルダを選んで「移動」を押すと、git がリネームとして扱う。
    func testMoveToChosenFolderIsRename() throws {
        try makeFilesForMove()

        let app = launch(action: "move", selecting: ["CartView.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "移動 — sample-shop")

        let moveButton = window.buttons["move-button"]
        XCTAssertTrue(moveButton.waitForExistence(timeout: 10))
        XCTAssertFalse(moveButton.isEnabled, "移動先を選ぶまでは押せないこと")

        // フォルダの一覧に絞ってから、Sources の行（「Sources/」と表示される）を選ぶ。
        // （識別子が一覧そのものに付く場合も行に付く場合もあるので、付いた部品すべての中から探す）
        XCTAssertTrue(anyElement("move-folder-list", in: window).waitForExistence(timeout: 30), "移動先のフォルダの一覧が出ない")
        let sourcesRow = window.descendants(matching: .any).matching(identifier: "move-folder-list")
            .staticTexts["Sources/"].firstMatch
        XCTAssertTrue(sourcesRow.waitForExistence(timeout: 15), "一覧に Sources が出ない")
        sourcesRow.click()

        waitUntilEnabled(moveButton)
        moveButton.click()
        waitUntilGone(window)

        XCTAssertEqual(try statusLines(), ["R  CartView.swift -> Sources/CartView.swift"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent("CartView.swift").path))
        XCTAssertEqual(try read("Sources/CartView.swift"), "v1\n")
        XCTAssertEqual(try read("Sources/OrderView.swift"), "v1\n", "移動先にあったファイルは変わらないこと")
    }

    /// 移動先に同じ名前のファイルがあるときは、問題が表示され、「移動」を押せない。何も変わらない。
    func testMoveRefusedWhenSameNameExistsInDestination() throws {
        try makeFilesForMove()
        try commitWorkingFile("other\n", to: "Sources/CartView.swift", message: "Add another cart view")

        let app = launch(action: "move", selecting: ["CartView.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "移動 — sample-shop")

        typeText("Sources", into: window.textFields["move-destination"])

        // 移動先の名前を読み終えると、衝突が表示される。
        XCTAssertTrue(anyElement("move-problems", in: window).waitForExistence(timeout: 30), "同名の衝突が表示されない")
        let moveButton = window.buttons["move-button"]
        XCTAssertTrue(moveButton.waitForExistence(timeout: 10))
        XCTAssertFalse(moveButton.isEnabled, "同名があるときは押せないこと")

        XCTAssertEqual(try statusLines(), [], "何も変わらないこと")
        XCTAssertEqual(try read("CartView.swift"), "v1\n")
        XCTAssertEqual(try read("Sources/CartView.swift"), "other\n")
    }

    // MARK: - ファイルの情報

    /// パス・状態・最後のコミットの件名が出る。
    func testInfoShowsPathStateAndLastCommit() throws {
        try commitWorkingFile("v1\n", to: "CartView.swift", message: "Add cart view")
        try commitWorkingFile("v1\n", to: "Sources/OrderView.swift", message: "Add order view")

        let app = launch(action: "info", selecting: ["CartView.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "情報 — sample-shop/CartView.swift")

        waitForText(identifier: "info-path", containing: "CartView.swift", in: window)
        waitForText(identifier: "info-tracked", containing: "追跡中", in: window)
        // 後からコミットした Sources/OrderView.swift ではなく、このファイルを最後に変えたコミット。
        waitForText(identifier: "info-commit-subject", containing: "Add cart view", in: window)
        let hash = try gitLine(["log", "-1", "--format=%H", "--", "CartView.swift"])
        waitForText(identifier: "info-commit-hash", containing: hash, in: window)
        waitUntil("状態が「変更なし」と出る") { self.combinedText(identifier: "info-state", in: window).contains("変更なし") }
    }

    /// 「変更されていないものとして扱う（assume-unchanged）」を入れると `git ls-files -v` が小文字の h になり、
    /// 変更が一覧に出なくなる。外すと H に戻り、変更が出る。
    func testInfoTogglesAssumeUnchanged() throws {
        try commitWorkingFile("v1\n", to: "CartView.swift", message: "Add cart view")
        XCTAssertEqual(try gitLine(["ls-files", "-v", "--", "CartView.swift"]), "H CartView.swift", "事前準備: 印は無い")

        let app = launch(action: "info", selecting: ["CartView.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "情報 — sample-shop/CartView.swift")

        let assumeUnchanged = window.checkBoxes["info-assume-unchanged"]
        XCTAssertTrue(assumeUnchanged.waitForExistence(timeout: 30), "assume-unchanged の切り替えが出ない")
        XCTAssertEqual(assumeUnchanged.value as? Int, 0, "最初は外れていること")
        waitUntilEnabled(assumeUnchanged)
        assumeUnchanged.click()

        waitUntil("assume-unchanged の印が付く") {
            (try? self.gitLine(["ls-files", "-v", "--", "CartView.swift"])) == "h CartView.swift"
        }
        try write("v2\n", to: "CartView.swift")
        XCTAssertEqual(try statusLines(), [], "印を付けている間は変更が出ないこと")

        // 読み直しが終わると、切り替えは入った状態で、また押せるようになる。
        waitUntilEnabled(assumeUnchanged)
        let checked = expectation(for: NSPredicate(format: "value == 1"), evaluatedWith: assumeUnchanged)
        wait(for: [checked], timeout: 15)
        assumeUnchanged.click()

        waitUntil("assume-unchanged の印が外れる") {
            (try? self.gitLine(["ls-files", "-v", "--", "CartView.swift"])) == "H CartView.swift"
        }
        XCTAssertEqual(try statusLines(), [" M CartView.swift"], "印を外すと変更が出ること")
    }
}
