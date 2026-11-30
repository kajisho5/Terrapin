import XCTest

/// コミットを指定して開く画面（履歴画面のショートカットメニューの Reset・Cherry-pick・Revert Commit）と、
/// Reflog の画面を実際に操作して確かめるテスト。名前はすべて架空。
final class CommitActionUITests: TerrapinUITestCase {
    /// 履歴画面を開き、`hashes` の行がすべて出るまで待つ。
    private func openLog(expecting hashes: [String]) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "log")
        let window = waitForWindow(app, title: "Log — sample-shop")
        for hash in hashes {
            XCTAssertTrue(logRow(hash, in: window).waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) の行が出ない")
        }
        return (app, window)
    }

    /// 履歴の 1 行（識別子 `log-row-<ハッシュ>`）。
    private func logRow(_ hash: String, in window: XCUIElement) -> XCUIElement {
        anyElement("log-row-\(hash)", in: window)
    }

    /// HEAD が `hash` になるまで待つ。
    private func waitForHead(_ hash: String, _ description: String) {
        waitUntil(description) { (try? self.gitLine(["rev-parse", "HEAD"])) == hash }
    }

    /// Reset 画面でモード（soft・mixed・hard）を選び、「Reset（<表示名>）」を押す。押したボタンを返す。
    @discardableResult
    private func chooseResetMode(_ mode: String, title: String, in window: XCUIElement) -> XCUIElement {
        let choice = window.buttons["reset-choice-\(mode)"]
        XCTAssertTrue(choice.waitForExistence(timeout: 15), "モード \(mode) の選択肢が見つからない")
        choice.click()
        let run = window.buttons["reset-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitForText(run, equals: "Reset（\(title)）")
        waitUntilEnabled(run)
        run.click()
        return run
    }

    // MARK: - Reset

    /// first・Add payment・Update readme の 3 つのコミットを main に作る。
    private func makeLinearHistory() throws -> (first: String, payment: String, readme: String) {
        let first = try gitLine(["rev-parse", "HEAD"])
        let payment = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        let readme = try commitFile("v2\n", to: "README.md", message: "Update readme")
        return (first, payment, readme)
    }

    /// Soft で 1 つ前のコミットへ Reset すると、HEAD だけが動き、取り消したコミットの変更は索引に残る。
    func testResetSoftKeepsChangesStaged() throws {
        let history = try makeLinearHistory()
        let (app, window) = openLog(expecting: [history.readme, history.payment, history.first])
        defer { app.terminate() }

        chooseContextMenu(app, on: logRow(history.payment, in: window), item: "このコミットに Reset...")
        let resetWindow = waitForWindow(app, title: "Reset — sample-shop")
        chooseResetMode("soft", title: "Soft", in: resetWindow)

        waitForHead(history.payment, "HEAD が Add payment に動く")
        XCTAssertEqual(try currentBranch(), "main", "ブランチごと動くこと（detached にならない）")
        XCTAssertEqual(try statusLines(), ["M  README.md"], "取り消したコミットの変更が索引に残っていない")
        XCTAssertEqual(try read("README.md"), "v2\n", "作業ツリーは変わらないこと")
        XCTAssertEqual(try subjects(), ["Add payment", "first"])
    }

    /// Hard は確認が出て、「キャンセル」なら何も変わらない。「Hard reset」で、まだコミットしていない変更も含めて作業ツリーまで戻る。
    func testResetHardRequiresConfirmation() throws {
        let history = try makeLinearHistory()
        try write("struct PaymentView { var draft = true }\n", to: "PaymentView.swift")
        XCTAssertEqual(try statusLines(), [" M PaymentView.swift"], "事前準備: コミットしていない変更が 1 つ")

        let (app, window) = openLog(expecting: [history.readme, history.payment, history.first])
        defer { app.terminate() }

        chooseContextMenu(app, on: logRow(history.first, in: window), item: "このコミットに Reset...")
        let resetWindow = waitForWindow(app, title: "Reset — sample-shop")
        let run = chooseResetMode("hard", title: "Hard", in: resetWindow)

        // 確認でキャンセルすると、何も変わらない。
        pressAlertButton(app, title: "キャンセル")
        waitUntilGone(app.buttons["Hard reset"].firstMatch)
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), history.readme, "キャンセルしたのに HEAD が動いた")
        XCTAssertEqual(try read("PaymentView.swift"), "struct PaymentView { var draft = true }\n", "キャンセルしたのに変更が消えた")

        // もう一度押して、確認で「Hard reset」を選ぶ。
        waitUntilEnabled(run)
        run.click()
        pressAlertButton(app, title: "Hard reset")

        waitForHead(history.first, "HEAD が first に戻る")
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try git(["status", "--porcelain"]), "", "作業ツリーと索引が戻っていない")
        XCTAssertEqual(try read("README.md"), "v1\n")
        XCTAssertFalse(fileExists("PaymentView.swift"), "first より後に足したファイルが残っている")
    }

    /// Keep は確認なしで実行される。まだコミットしていない変更が戻す先との差と重なると、何も変えずに止まり、重なったファイルを案内する。
    /// 重なる変更を戻してから押し直すと、先端が動き、未追跡のファイルは残る。
    func testResetKeepStopsOnOverlapAndKeepsOtherChanges() throws {
        let history = try makeLinearHistory()
        try write("v3 draft\n", to: "README.md")          // first と Update readme で中身が違うファイル
        try write("memo\n", to: "notes.txt")              // 未追跡（どのコミットにも無い）
        XCTAssertEqual(try statusLines(), [" M README.md", "?? notes.txt"], "事前準備")

        let (app, window) = openLog(expecting: [history.readme, history.payment, history.first])
        defer { app.terminate() }

        chooseContextMenu(app, on: logRow(history.first, in: window), item: "このコミットに Reset...")
        let resetWindow = waitForWindow(app, title: "Reset — sample-shop")
        let run = chooseResetMode("keep", title: "Keep", in: resetWindow)

        // 重なっているので止まる。案内に重なったファイルが出て、何も変わらない。
        // 案内は選択できる欄（ScrollView の中の Text）なので、rebase-error と同じく中の文字までまとめて見る。
        waitUntil("Keep で止まった案内が出る") {
            let text = self.combinedText(identifier: "reset-error", in: resetWindow)
            return text.contains("README.md") && text.contains("何も変わっていません")
        }
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), history.readme, "止まったのに HEAD が動いた")
        XCTAssertEqual(try read("README.md"), "v3 draft\n", "止まったのに手元の変更が消えた")

        // 重なる変更を戻して、もう一度押す。
        try git(["checkout", "--", "README.md"])
        waitUntilEnabled(run)
        run.click()

        waitForHead(history.first, "HEAD が first に戻る")
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try read("README.md"), "v1\n")
        XCTAssertFalse(fileExists("PaymentView.swift"), "first より後に足したファイルが残っている")
        XCTAssertEqual(try statusLines(), ["?? notes.txt"], "未追跡のファイルが残っていない")
    }

    // MARK: - Cherry-pick

    /// 「すべてのブランチ」で別のブランチのコミットを出し、ショートカットメニューの「Cherry-pick」で -x を付けて取り込むと、
    /// 現在のブランチに同じ変更の新しいコミットができ、メッセージに元のハッシュが書き足される。
    func testCherryPickFromOtherBranchWithRecordOrigin() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        try git(["checkout", "-b", "feature/payment"])
        let paymentHead = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")

        let (app, window) = openLog(expecting: [mainHead, first])
        defer { app.terminate() }
        XCTAssertFalse(logRow(paymentHead, in: window).exists, "事前準備: 現在のブランチの履歴には出ないこと")

        // 表示範囲を「すべてのブランチ」にすると、feature/payment のコミットも出る。
        let scope = anyElement("log-scope", in: window)
        XCTAssertTrue(scope.waitForExistence(timeout: 10), "表示範囲のメニューが見つからない")
        scope.click()
        let allBranches = app.menuItems["すべてのブランチ"].firstMatch
        XCTAssertTrue(allBranches.waitForExistence(timeout: 10))
        allBranches.click()

        chooseContextMenu(app, on: logRow(paymentHead, in: window), item: "Cherry-pick")
        let pickWindow = waitForWindow(app, title: "Cherry-pick — sample-shop")
        let recordOrigin = pickWindow.checkBoxes["pick-revert-record-origin"]
        XCTAssertTrue(recordOrigin.waitForExistence(timeout: 10), "-x の指定が見つからない")
        recordOrigin.click()
        let run = pickWindow.buttons["pick-revert-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()

        waitUntil("main にコミットが 1 つ増える") { (try? self.gitLine(["rev-list", "--count", "HEAD"])) == "3" }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^"]), mainHead, "main の先端の上にできていない")
        XCTAssertNotEqual(try gitLine(["rev-parse", "HEAD"]), paymentHead, "新しいコミットになっていない")
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%s"]), "Add payment")
        let message = try git(["log", "-1", "--format=%B"])
        XCTAssertTrue(message.contains("(cherry picked from commit \(paymentHead))"), "メッセージに元のハッシュが無い: \(message)")
        XCTAssertEqual(try read("PaymentView.swift"), "struct PaymentView {}\n", "取り込んだ変更が無い")
        XCTAssertEqual(try read("README.md"), "v2\n")
        XCTAssertEqual(try gitLine(["rev-parse", "feature/payment"]), paymentHead, "取り込み元のブランチは変わらないこと")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: - Revert Commit

    /// ショートカットメニューの「Revert Commit」で、そのコミットを打ち消すコミットができ、内容が元に戻る（元のコミットは残る）。
    func testRevertCommitCreatesInverseCommit() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        try write("v2\n", to: "README.md")
        let payment = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")

        let (app, window) = openLog(expecting: [payment, first])
        defer { app.terminate() }

        chooseContextMenu(app, on: logRow(payment, in: window), item: "Revert Commit")
        let revertWindow = waitForWindow(app, title: "Revert Commit — sample-shop")
        let run = revertWindow.buttons["pick-revert-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()

        waitUntil("打ち消しのコミットができる") { (try? self.gitLine(["rev-list", "--count", "HEAD"])) == "3" }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^"]), payment, "元のコミットの上にできていない")
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%s"]), "Revert \"Add payment\"")
        XCTAssertTrue(try git(["log", "-1", "--format=%B"]).contains("This reverts commit \(payment)"))
        XCTAssertEqual(try read("README.md"), "v1\n", "変更が打ち消されていない")
        XCTAssertFalse(fileExists("PaymentView.swift"), "足したファイルが打ち消されていない")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: - Reflog

    /// Reflog に直前の操作（reset）が出る。消えたコミットの行の「ここへ Reset...」から Hard で戻すと、
    /// そのコミットに戻り、読み直すと戻した操作が先頭に出る。
    func testReflogShowsLastOperationAndResetsBack() throws {
        let payment = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["reset", "--hard", "HEAD~1"])
        XCTAssertFalse(fileExists("PaymentView.swift"), "事前準備: Add payment が消えた状態になっていない")

        let app = launch(action: "reflog")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Reflog — sample-shop")

        waitForText(identifier: "reflog-description-HEAD@{0}", containing: "reset: moving to HEAD~1", in: window)
        waitForText(identifier: "reflog-description-HEAD@{1}", containing: "commit: Add payment", in: window)

        chooseContextMenu(app, on: anyElement("reflog-row-HEAD@{1}", in: window), item: "ここへ Reset...")
        let resetWindow = waitForWindow(app, title: "Reset — sample-shop")
        chooseResetMode("hard", title: "Hard", in: resetWindow)
        pressAlertButton(app, title: "Hard reset")

        waitForHead(payment, "HEAD が Add payment に戻る")
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try read("PaymentView.swift"), "struct PaymentView {}\n", "消えていたコミットの内容が戻っていない")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")

        // 読み直すと、いまの Reset が先頭に出る。
        let reload = window.buttons["reflog-reload"]
        XCTAssertTrue(reload.waitForExistence(timeout: 10))
        reload.click()
        waitForText(identifier: "reflog-description-HEAD@{0}", containing: "reset: moving to \(payment)", in: window)
    }
}
