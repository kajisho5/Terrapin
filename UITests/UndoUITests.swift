import XCTest

// MARK: - Undo の窓のテストで使う準備（名前はすべて架空）

extension TerrapinUITestCase {
    /// Undo の窓に出す中身のあるリポジトリを作る。main に「Add cart view」から「Add total calculation」までの 4 つのコミットを足す。
    /// - Returns: 「Add cart view」（Reset で戻る先）と「Add total calculation」（Reset する前の先端）のハッシュ。
    func prepareUndoRepository() throws -> (cartView: String, total: String) {
        try write("struct CartView {}\n", to: "Sources/Cart/CartView.swift")
        try write("memo\n", to: "notes.txt")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add cart view"])
        let cartView = try gitLine(["rev-parse", "HEAD"])
        try write("struct CartView { var quantity = 1 }\n", to: "Sources/Cart/CartView.swift")
        try git(["commit", "-am", "Add quantity"])
        try write("struct Price {}\n", to: "Sources/Cart/Price.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add price"])
        try write("struct Total {}\n", to: "Sources/Cart/Total.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add total calculation"])
        return (cartView, try gitLine(["rev-parse", "HEAD"]))
    }

    /// Terrapin の画面（Log の「このコミットに Reset...」）で Reset を行う。Terrapin が控えを取るのは、Terrapin で行った操作だけ。
    /// 画面の言葉に頼る操作なので、テストの言語にかかわらず日本語で起動する。終わったらアプリを終了する。
    /// - Parameter mode: `soft`・`mixed`・`hard`・`keep`。
    func resetThroughTerrapin(to hash: String, mode: String) {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test", "--action", "log", "--target", repo.path] + UITestLanguage.japanese
        app.launchEnvironment = gitEnvironment
        app.launch()
        let log = waitForWindow(app, title: "Log — sample-shop")
        let row = anyElement("log-row-\(hash)", in: log)
        XCTAssertTrue(row.waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) の行が出ない")
        chooseContextMenu(app, on: row, item: "このコミットに Reset...")
        let window = waitForWindow(app, title: "Reset — sample-shop")
        let choice = window.buttons["reset-choice-\(mode)"]
        XCTAssertTrue(choice.waitForExistence(timeout: 15), "モード \(mode) の選択肢が見つからない")
        choice.click()
        let run = window.buttons["reset-run"]
        waitUntilEnabled(run)
        run.click()
        if mode == "hard" { pressAlertButton(app, title: "Hard reset") }
        // 完了の表示は、控えを書き終えたあとに出る。
        XCTAssertTrue(anyElement("reset-done", in: window).waitForExistence(timeout: 30), "Reset が終わらない")
        XCTAssertEqual(try? gitLine(["rev-parse", "HEAD"]), hash, "Reset したのに HEAD が動いていない")
        app.terminate()
    }

    /// Stash の一覧にあるコミットの数。
    func stashCount() throws -> Int {
        guard gitSucceeds(["rev-parse", "--verify", "-q", "refs/stash"]) else { return 0 }
        return try git(["stash", "list", "--format=%H"]).split(separator: "\n").count
    }
}

/// Undo Last Operation の窓（Issue #89）を実際に操作して確かめるテスト。結果は git の状態で確かめる。
final class UndoUITests: TerrapinUITestCase {
    private let windowTitle = "Undo Last Operation — sample-shop"

    /// Reset（Hard）のあとに取り消すと、先端と、コミットしていなかった変更が戻る。続けてもう一度は取り消せない。
    func testUndoResetHardRestoresTipAndUncommittedChanges() throws {
        let commits = try prepareUndoRepository()
        try write("v1\nlocal edit\n", to: "README.md")
        try write("struct CartView { var quantity = 2 }\n", to: "Sources/Cart/CartView.swift")
        resetThroughTerrapin(to: commits.cartView, mode: "hard")
        XCTAssertEqual(try statusLines(), [], "事前準備: Hard で変更が消えている")

        var app = launch(action: "undo-last")
        var window = waitForWindow(app, title: windowTitle)
        waitForText(identifier: "undo-operation", containing: "Reset (Hard)", in: window)
        waitForText(identifier: "undo-operation-summary", containing: "Add cart view", in: window)
        let change = "undo-change-refs/heads/main"
        waitForText(identifier: change, containing: String(commits.cartView.prefix(7)), in: window)
        waitForText(identifier: change, containing: String(commits.total.prefix(7)), in: window)
        waitForText(identifier: change, containing: "3 個のコミットが戻ります", in: window)
        waitForText(identifier: "undo-worktree", containing: String(commits.total.prefix(7)), in: window)
        waitForText(identifier: "undo-snapshot", containing: "操作の前に控えた 2 ファイルを戻します", in: window)
        waitForText(identifier: "undo-snapshot-files", containing: "Sources/Cart/CartView.swift", in: window)
        waitForText(identifier: "undo-not-restored", containing: "未追跡のファイル", in: window)
        XCTAssertFalse(anyElement("undo-dirty-notice", in: window).exists, "変更が無いのに、退避の知らせが出ている")
        // 窓を開いただけでは、何も変わらない。
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), commits.cartView)

        let confirm = window.buttons["undo-confirm"]
        waitUntilEnabled(confirm)
        confirm.click()
        waitUntil("先端が Reset の前に戻る") { (try? self.gitLine(["rev-parse", "HEAD"])) == commits.total }
        waitForText(identifier: "undo-done", containing: "Reset (Hard) を取り消しました", in: window)
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try read("README.md"), "v1\nlocal edit\n", "コミットしていなかった変更が戻っていない")
        XCTAssertEqual(try read("Sources/Cart/CartView.swift"), "struct CartView { var quantity = 2 }\n")
        XCTAssertEqual(try statusLines(), [" M README.md", " M Sources/Cart/CartView.swift"])
        XCTAssertEqual(try stashCount(), 0)
        XCTAssertEqual(try undoRefNames(), [], "取り消したあとに、控えの参照が残っている")
        XCTAssertFalse(confirm.isEnabled, "取り消したあとも「取り消す」を押せる")
        window.buttons["undo-close"].click()
        waitUntilGone(window)
        app.terminate()

        // 取り消しの取り消しはできない。
        app = launch(action: "undo-last")
        window = waitForWindow(app, title: windowTitle)
        waitForText(identifier: "undo-blocked-reason", containing: "もう取り消してあります", in: window)
        XCTAssertFalse(window.buttons["undo-confirm"].isEnabled)
        app.terminate()
    }

    /// いまコミットしていない変更があるときは、退避のチェックを外すと取り消せない。入れたまま取り消すと、変更は Stash に残る。
    func testUncommittedChangesAreStashedBeforeUndo() throws {
        let commits = try prepareUndoRepository()
        resetThroughTerrapin(to: commits.cartView, mode: "hard")
        try write("memo\nwritten after the reset\n", to: "notes.txt")

        let app = launch(action: "undo-last")
        let window = waitForWindow(app, title: windowTitle)
        waitForText(identifier: "undo-dirty-notice", containing: "コミットしていない変更が 1 ファイルあります", in: window)
        waitForText(identifier: "undo-dirty-files", containing: "notes.txt", in: window)
        let stashFirst = window.checkBoxes["undo-stash-first"]
        XCTAssertTrue(stashFirst.waitForExistence(timeout: 10))
        XCTAssertEqual(stashFirst.value as? Int, 1, "退避のチェックは、初めから入っていること")
        let confirm = window.buttons["undo-confirm"]
        waitUntilEnabled(confirm)

        // チェックを外すと、取り消せない。
        stashFirst.click()
        XCTAssertTrue(anyElement("undo-stash-required", in: window).waitForExistence(timeout: 10))
        XCTAssertFalse(confirm.isEnabled, "退避しないのに「取り消す」を押せる")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), commits.cartView)
        XCTAssertEqual(try read("notes.txt"), "memo\nwritten after the reset\n")

        stashFirst.click()
        waitUntilEnabled(confirm)
        confirm.click()
        waitUntil("先端が Reset の前に戻る") { (try? self.gitLine(["rev-parse", "HEAD"])) == commits.total }
        XCTAssertTrue(anyElement("undo-stashed-notice", in: window).waitForExistence(timeout: 15))
        XCTAssertEqual(try statusLines(), [])
        XCTAssertEqual(try read("notes.txt"), "memo\n")
        XCTAssertEqual(try stashCount(), 1, "退避した変更が Stash に残っていない")
        XCTAssertEqual(try git(["show", "stash@{0}:notes.txt"]), "memo\nwritten after the reset\n")
        app.terminate()
    }

    /// 操作のあとに Terrapin の外でコミットしていたら、取り消さない。理由を出し、Reflog を開ける。
    func testBlockedWhenTheBranchMovedOutsideTerrapin() throws {
        let commits = try prepareUndoRepository()
        resetThroughTerrapin(to: commits.cartView, mode: "soft")
        try git(["commit", "-m", "Made in the terminal"])
        let outside = try gitLine(["rev-parse", "HEAD"])

        let app = launch(action: "undo-last")
        let window = waitForWindow(app, title: windowTitle)
        waitForText(identifier: "undo-operation", containing: "Reset (Soft)", in: window)
        waitForText(identifier: "undo-blocked-reason", containing: "この操作のあとに別の変更がありました", in: window)
        XCTAssertFalse(window.buttons["undo-confirm"].isEnabled, "取り消せないのに「取り消す」を押せる")
        XCTAssertFalse(anyElement("undo-worktree", in: window).exists, "取り消せないのに「戻るもの」が出ている")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), outside)

        window.buttons["undo-open-reflog"].click()
        _ = waitForWindow(app, title: "Reflog — sample-shop")
        app.terminate()
    }

    /// Terrapin で何もしていないリポジトリでは、控えが無いと出す。
    func testNoRecordShowsReason() throws {
        let head = try gitLine(["rev-parse", "HEAD"])
        let app = launch(action: "undo-last")
        let window = waitForWindow(app, title: windowTitle)
        waitForText(identifier: "undo-blocked-reason", containing: "操作の控えがありません", in: window)
        XCTAssertFalse(window.buttons["undo-confirm"].isEnabled)
        XCTAssertFalse(anyElement("undo-operation", in: window).exists)
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), head)
        app.terminate()
    }

    /// 控えの参照が残っているところへ mirror のリモートを足した場合は、この窓から片づけられる。
    func testLeftoverUndoRefsCanBeRemovedWhenAMirrorRemoteExists() throws {
        let commits = try prepareUndoRepository()
        try write("v1\nlocal edit\n", to: "README.md")
        resetThroughTerrapin(to: commits.cartView, mode: "hard")
        XCTAssertEqual(try undoRefNames().count, 1, "事前準備: 控えの参照が 1 つ")
        let mirror = siblingURL("mirror-shop.git")
        try git(["init", "--bare", "-b", "main", mirror.path])
        try git(["remote", "add", "--mirror=push", "backup", mirror.path])

        let app = launch(action: "undo-last")
        let window = waitForWindow(app, title: windowTitle)
        waitForText(identifier: "undo-leftover-refs", containing: "backup", in: window)
        let remove = window.buttons["undo-remove-refs"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        remove.click()
        // 確認を出す前には消さない。
        XCTAssertTrue(app.buttons["消す"].firstMatch.waitForExistence(timeout: 10), "確認のダイアログが出ない")
        XCTAssertEqual(try undoRefNames().count, 1)
        pressAlertButton(app, title: "消す")
        waitUntil("控えの参照が片付く") { (try? self.undoRefNames()) == [] }
        waitForText(identifier: "undo-refs-removed", containing: "控えの参照を 1 個消しました", in: window)
        XCTAssertFalse(anyElement("undo-leftover-refs", in: window).exists)
        // 先端は動かしていない。
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), commits.cartView)
        app.terminate()
    }
}

/// 英語の画面で、主な文言が英語で出ること。
final class UndoEnglishUITests: TerrapinUITestCase {
    override var launchLanguage: [String] { UITestLanguage.english }

    func testWindowIsShownInEnglish() throws {
        let commits = try prepareUndoRepository()
        try write("v1\nlocal edit\n", to: "README.md")
        resetThroughTerrapin(to: commits.cartView, mode: "hard")
        let app = launch(action: "undo-last")
        let window = waitForWindow(app, title: "Undo Last Operation — sample-shop")
        waitForText(identifier: "undo-operation", containing: "Reset (Hard)", in: window)
        waitForText(identifier: "undo-operation-summary", containing: "Moved the tip of main to", in: window)
        waitForText(identifier: "undo-change-refs/heads/main", containing: "3 commits come back", in: window)
        waitForText(identifier: "undo-worktree", containing: "Set to the contents of", in: window)
        waitForText(identifier: "undo-snapshot", containing: "Restores the 1 file saved before the operation", in: window)
        waitForText(identifier: "undo-not-restored", containing: "Untracked files and remote branches", in: window)
        let confirm = window.buttons["undo-confirm"]
        XCTAssertTrue(shownText(confirm).contains("Undo"), shownText(confirm))
        let reflog = window.buttons["undo-open-reflog"]
        XCTAssertTrue(shownText(reflog).contains("Open Reflog"), shownText(reflog))
        app.terminate()
    }
}
