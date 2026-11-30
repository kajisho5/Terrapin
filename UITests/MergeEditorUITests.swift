import XCTest

/// 3 者比較のマージエディタ（競合の画面の「エディタで解決…」から開く）を実際に操作して確かめるテスト。名前はすべて架空。
final class MergeEditorUITests: TerrapinUITestCase {
    /// README.md の 2 行目を main と feature/payment の両方で変え、main で feature/payment をマージして競合させる。
    /// 1 行目と 3 行目は両方で同じなので、競合の塊は 1 つになる。
    private func makeReadmeConflict() throws {
        try write("header\nv1\nfooter\n", to: "README.md")
        try git(["commit", "-am", "Add header and footer"])
        try git(["checkout", "-b", "feature/payment"])
        try write("header\npayment side\nfooter\n", to: "README.md")
        try git(["commit", "-am", "Change readme on payment"])
        try git(["checkout", "main"])
        try write("header\nmain side\nfooter\n", to: "README.md")
        try git(["commit", "-am", "Change readme on main"])

        XCTAssertFalse(gitSucceeds(["merge", "feature/payment"]), "事前準備: マージが競合で止まること")
        XCTAssertTrue(gitSucceeds(["rev-parse", "-q", "--verify", "MERGE_HEAD"]), "事前準備: マージ中になっていない")
        XCTAssertEqual(try unmergedPaths(), ["README.md"], "事前準備: README.md だけが競合していること")
    }

    /// 未マージ（競合したまま）のファイルの一覧。
    private func unmergedPaths() throws -> [String] {
        try git(["diff", "--name-only", "--diff-filter=U"]).split(separator: "\n").map(String.init)
    }

    /// 競合の画面から README.md のマージエディタを開き、読み込みが終わって未解決 1 件と出るまで待つ。
    private func openMergeEditor(_ app: XCUIApplication) -> (conflicts: XCUIElement, editor: XCUIElement) {
        let conflicts = waitForWindow(app, title: "進行中の操作 — sample-shop")
        let openButton = conflicts.buttons["conflicts-merge-editor"]
        XCTAssertTrue(openButton.waitForExistence(timeout: 30), "競合したファイルの行に「エディタで解決…」が出ない")
        waitUntilEnabled(openButton)
        openButton.click()

        let editor = waitForWindow(app, title: "競合の解決 — README.md")
        waitForText(identifier: "merge-editor-unresolved-count", containing: "未解決 1 / 1 件", in: editor)
        let save = editor.buttons["merge-editor-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled, "未解決の競合があるあいだは保存できないこと")
        return (conflicts, editor)
    }

    /// 塊の見出しのボタンで使う側を選び、「保存して解決済みにする」を押して、エディタが閉じるまで待つ。
    private func chooseAndSave(_ choiceIdentifier: String, in editor: XCUIElement) {
        let choice = editor.buttons[choiceIdentifier]
        XCTAssertTrue(choice.waitForExistence(timeout: 15), "塊の見出しに \(choiceIdentifier) のボタンが出ない")
        waitUntilEnabled(choice)
        choice.click()
        waitForText(identifier: "merge-editor-unresolved-count", containing: "すべて選びました（1 件）", in: editor)

        let save = editor.buttons["merge-editor-save"]
        waitUntilEnabled(save)
        save.click()
        // 保存できるとエディタは閉じる。
        waitUntilGone(editor)
    }

    /// 「相手側を使う」を選んで保存すると、ファイルの中身が相手側（feature/payment）になり、解決済み（git add 済み）になる。
    func testChooseTheirsAndSaveResolvesFile() throws {
        try makeReadmeConflict()

        let app = launch(action: "conflicts")
        defer { app.terminate() }
        let (conflicts, editor) = openMergeEditor(app)

        chooseAndSave("merge-editor-choice-theirs-0", in: editor)

        waitUntil("README.md が解決済みになる") { (try? self.unmergedPaths()) == [] }
        XCTAssertEqual(try read("README.md"), "header\npayment side\nfooter\n", "相手側の内容になっていない")
        // 解決済みとして索引に載る（競合の印も残らない）。マージそのものはまだ続行していない。
        XCTAssertEqual(try statusLines(), ["M  README.md"])
        XCTAssertEqual(try git(["show", ":README.md"]), "header\npayment side\nfooter\n", "索引の内容が相手側になっていない")
        XCTAssertTrue(gitSucceeds(["rev-parse", "-q", "--verify", "MERGE_HEAD"]), "続行するまではマージ中のままのはず")

        // 競合の画面は読み直され、解決したファイルの行（エディタで解決…）が消える。
        waitUntilGone(conflicts.buttons["conflicts-merge-editor"])
    }

    /// 競合の画面の「解決済みにする」を、git の書いた印が残ったまま押すと、何行目に残っているかを出して止まる。
    /// キャンセルなら競合したまま。「それでも解決済みにする」を選べば、印の行を残したまま解決済みになる。
    func testMarkResolvedWithMarkersAsksFirst() throws {
        try makeReadmeConflict()
        let app = launch(action: "conflicts")
        defer { app.terminate() }
        let conflicts = waitForWindow(app, title: "進行中の操作 — sample-shop")
        let resolved = conflicts.buttons["conflicts-resolved"]
        XCTAssertTrue(resolved.waitForExistence(timeout: 30), "競合したファイルの行に「解決済みにする」が出ない")

        waitUntilEnabled(resolved)
        resolved.click()
        // 確認が出る（出なければ、このボタンが見つからずに止まる）。
        pressAlertButton(app, title: "キャンセル", excluding: "conflicts-resolved")
        XCTAssertEqual(try unmergedPaths(), ["README.md"], "キャンセルしたのに解決済みになった")

        waitUntilEnabled(resolved)
        resolved.click()
        pressAlertButton(app, title: "それでも解決済みにする", excluding: "conflicts-resolved")
        waitUntil("README.md が解決済みになる") { (try? self.unmergedPaths()) == [] }
        XCTAssertTrue(try read("README.md").contains("<<<<<<<"), "印の行はファイルに残ったまま（中身は変えない）")
    }

    /// 「自分→相手の順で両方」を選んで保存すると、自分側（main）の行のあとに相手側の行が並ぶ。
    func testChooseOursThenTheirsComposesBothSides() throws {
        try makeReadmeConflict()

        let app = launch(action: "conflicts")
        defer { app.terminate() }
        let (_, editor) = openMergeEditor(app)

        chooseAndSave("merge-editor-choice-ours-then-theirs-0", in: editor)

        waitUntil("README.md が解決済みになる") { (try? self.unmergedPaths()) == [] }
        XCTAssertEqual(try read("README.md"), "header\nmain side\npayment side\nfooter\n", "自分→相手の順に並んでいない")
        XCTAssertEqual(try statusLines(), ["M  README.md"])
        XCTAssertFalse(try read("README.md").contains("<<<<<<<"), "競合の印が残っている")
    }
}
