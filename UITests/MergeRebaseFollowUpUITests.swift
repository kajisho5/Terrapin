import XCTest

/// Merge・Rebase・Cherry-pick・Bisect で、まだ画面操作のテストが無かった操作（Issue #68）を実際に操作して確かめるテスト。
/// Merge の「コミットしない」（#41）、Rebase の Edit で止まったときの続行（#29・#42）、Cherry-pick の競合のスキップと中止（#43）、
/// Bisect の残りの回数の表示（#46）。名前はすべて架空。
final class MergeRebaseFollowUpUITests: TerrapinUITestCase {
    // MARK: - 共通

    /// `.git` の中の目印（`MERGE_HEAD`・`rebase-merge` など）があるか。場所は git に尋ねる。
    private func gitPathExists(_ name: String) throws -> Bool {
        let path = try gitLine(["rev-parse", "--path-format=absolute", "--git-path", name])
        return FileManager.default.fileExists(atPath: path)
    }

    /// 進行中の操作の画面のボタンを押す（押せるようになるまで待つ）。
    private func pressOngoingButton(_ identifier: String, in window: XCUIElement) {
        let button = window.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "\(identifier) が見つからない")
        waitUntilEnabled(button)
        button.click()
    }

    // MARK: - Merge の「コミットしない」（#41）

    /// 「コミットしない」を入れて Merge すると、マージ中のまま止まって進行中の操作の画面が開く。HEAD は動かず、
    /// 相手の変更は索引に載っている。「続行」でマージコミットができる。
    func testMergeNoCommitStopsBeforeCommittingThenContinue() throws {
        try git(["checkout", "-b", "feature/payment"])
        let paymentHead = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")

        let app = launch(action: "merge")
        defer { app.terminate() }
        let mergeWindow = waitForWindow(app, title: "Merge — sample-shop")
        typeText("feature/payment", into: mergeWindow.textFields["merge-source"])
        let noCommit = mergeWindow.checkBoxes["merge-no-commit"]
        XCTAssertTrue(noCommit.waitForExistence(timeout: 10), "「コミットしない」が見つからない")
        XCTAssertEqual(noCommit.value as? Int, 0, "「コミットしない」は既定で外れていること")
        noCommit.click()
        let mergeButton = mergeWindow.buttons["merge-button"]
        XCTAssertTrue(mergeButton.waitForExistence(timeout: 10))
        waitUntilEnabled(mergeButton)
        mergeButton.click()

        // 止まると Merge 画面は閉じ、進行中の操作の画面が開く。
        let window = waitForWindow(app, title: "進行中の操作 — sample-shop")
        waitUntilGone(mergeWindow)
        XCTAssertTrue(try gitPathExists("MERGE_HEAD"), "マージ中で止まっていない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), mainHead, "コミットしてはいけない")
        XCTAssertEqual(try gitLine(["rev-parse", "MERGE_HEAD"]), paymentHead)
        XCTAssertEqual(try statusLines(), ["A  PaymentView.swift"], "相手の変更が索引に載っていない")
        XCTAssertFalse(window.buttons["conflicts-ours"].exists, "競合は無いので、ファイルの行は出ない")

        pressOngoingButton("conflicts-continue", in: window)

        waitUntil("マージコミットができる") { (try? self.gitPathExists("MERGE_HEAD")) == false }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^1"]), mainHead, "1 番目の親が main の先端でない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^2"]), paymentHead, "2 番目の親が feature/payment でない")
        XCTAssertEqual(try read("PaymentView.swift"), "struct PaymentView {}\n")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
        waitUntilGone(window.buttons["conflicts-continue"])
    }

    // MARK: - Rebase の Edit（#29・#42）

    /// 対話式 Rebase で 1 つ目のコミットを Edit にすると、そのコミットを当てたところで止まり、進行中の操作の画面が開く。
    /// 止まっているあいだにコミットを直し（amend）、「続行」を押すと、直したコミットのまま最後まで載せ替わる。
    func testRebaseStoppedAtEditContinuesWithAmendedCommit() throws {
        try git(["checkout", "-b", "feature/payment"])
        let model = try commitFile("struct Payment { let amont: Int }\n", to: "Payment.swift", message: "Add payment model")
        let receipt = try commitFile("struct Receipt {}\n", to: "Receipt.swift", message: "Add receipt")
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")
        try git(["checkout", "feature/payment"])

        let app = launch(action: "rebase")
        defer { app.terminate() }
        let rebaseWindow = waitForWindow(app, title: "Rebase — sample-shop")
        typeText("main", into: rebaseWindow.textFields["rebase-upstream"])
        let load = rebaseWindow.buttons["rebase-load"]
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        waitUntilEnabled(load)
        load.click()
        for hash in [model, receipt] {
            XCTAssertTrue(anyElement("rebase-row-\(hash)", in: rebaseWindow).waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) の行が出ない")
        }

        let choice = anyElement("rebase-choice-\(model)", in: rebaseWindow)
        XCTAssertTrue(choice.waitForExistence(timeout: 10), "行の扱いのメニューが見つからない")
        choice.click()
        let edit = app.menuItems["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "扱いのメニューに「Edit」が出ない")
        edit.click()
        waitUntil("行が Edit になる") { self.shownText(choice).contains("Edit") }

        let run = rebaseWindow.buttons["rebase-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()
        pressAlertButton(app, title: "Rebase", excluding: "rebase-run")

        // Edit で止まると Rebase 画面は閉じ、進行中の操作の画面が開く。競合は無いのでファイルの行は出ない。
        let window = waitForWindow(app, title: "進行中の操作 — sample-shop")
        waitUntilGone(rebaseWindow)
        XCTAssertTrue(try gitPathExists("rebase-merge"), "リベースの途中で止まっていない")
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%s"]), "Add payment model", "Edit にしたコミットで止まっていない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^"]), mainHead, "main の先端の上に載っていない")
        XCTAssertTrue(window.buttons["conflicts-continue"].waitForExistence(timeout: 15), "「続行」が出ない")
        XCTAssertFalse(window.buttons["conflicts-ours"].exists, "競合は無いので、ファイルの行は出ない")

        // 止まっているあいだに、利用者がコミットを直す。
        try write("struct Payment { let amount: Int }\n", to: "Payment.swift")
        try git(["add", "Payment.swift"])
        try git(["commit", "--amend", "--no-edit"])

        pressOngoingButton("conflicts-continue", in: window)

        waitUntil("リベースが終わる") { (try? self.gitPathExists("rebase-merge")) == false }
        XCTAssertEqual(try currentBranch(), "feature/payment")
        XCTAssertEqual(try subjects("main..HEAD"), ["Add receipt", "Add payment model"])
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD~2"]), mainHead)
        XCTAssertEqual(try read("Payment.swift"), "struct Payment { let amount: Int }\n", "直したコミットの内容になっていない")
        XCTAssertEqual(
            try gitLine(["show", "HEAD^:Payment.swift"]), "struct Payment { let amount: Int }", "直した内容が Edit のコミットに入っていない"
        )
        XCTAssertTrue(fileExists("Receipt.swift"))
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: - Cherry-pick の競合のスキップと中止（#43）

    /// main と feature/payment の両方で README.md を変え、履歴画面のショートカットメニューから feature/payment のコミットを
    /// Cherry-pick して競合で止め、進行中の操作の画面が開くまで進める。
    private func startCherryPickThatConflicts() throws
        -> (app: XCUIApplication, window: XCUIElement, main: String, payment: String) {
        try git(["checkout", "-b", "feature/payment"])
        let paymentHead = try commitFile("payment side\n", to: "README.md", message: "Change readme on payment")
        try git(["checkout", "main"])
        let mainHead = try commitFile("main side\n", to: "README.md", message: "Change readme on main")

        let app = launch(action: "log")
        let logWindow = waitForWindow(app, title: "Log — sample-shop")
        XCTAssertTrue(anyElement("log-row-\(mainHead)", in: logWindow).waitForExistence(timeout: 30), "main のコミットの行が出ない")
        let scope = anyElement("log-scope", in: logWindow)
        XCTAssertTrue(scope.waitForExistence(timeout: 10), "表示範囲のメニューが見つからない")
        scope.click()
        let allBranches = app.menuItems["すべてのブランチ"].firstMatch
        XCTAssertTrue(allBranches.waitForExistence(timeout: 10))
        allBranches.click()
        chooseContextMenu(app, on: anyElement("log-row-\(paymentHead)", in: logWindow), item: "Cherry-pick")

        let pickWindow = waitForWindow(app, title: "Cherry-pick — sample-shop")
        let run = pickWindow.buttons["pick-revert-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()

        let window = waitForWindow(app, title: "進行中の操作 — sample-shop")
        waitUntilGone(pickWindow)
        XCTAssertTrue(try gitPathExists("CHERRY_PICK_HEAD"), "Cherry-pick の途中になっていない")
        XCTAssertTrue(window.buttons["conflicts-resolved"].waitForExistence(timeout: 15), "競合したファイルの行が出ない")
        return (app, window, mainHead, paymentHead)
    }

    /// Cherry-pick が競合で止まり、「スキップ」で止まったコミットを取り込まずに終わる。main は始める前のまま。
    func testCherryPickConflictSkip() throws {
        let (app, window, mainHead, paymentHead) = try startCherryPickThatConflicts()
        defer { app.terminate() }

        pressOngoingButton("conflicts-skip", in: window)

        waitUntil("Cherry-pick が終わる") { (try? self.gitPathExists("CHERRY_PICK_HEAD")) == false }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), mainHead, "スキップしたのにコミットが増えている")
        XCTAssertEqual(try read("README.md"), "main side\n", "スキップしたのに README.md が変わっている")
        XCTAssertEqual(try gitLine(["rev-parse", "feature/payment"]), paymentHead, "取り込み元は変わらないこと")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
        waitUntilGone(window.buttons["conflicts-continue"])
    }

    /// Cherry-pick が競合で止まり、「中止」→ 確認で「中止する」で、始める前の状態に戻る。
    func testCherryPickConflictAbortRestoresBranch() throws {
        let (app, window, mainHead, paymentHead) = try startCherryPickThatConflicts()
        defer { app.terminate() }

        pressOngoingButton("conflicts-abort", in: window)
        pressAlertButton(app, title: "中止する")

        waitUntil("Cherry-pick が取りやめになる") { (try? self.gitPathExists("CHERRY_PICK_HEAD")) == false }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), mainHead, "始める前の先端に戻っていない")
        XCTAssertEqual(try read("README.md"), "main side\n", "競合の印が残っている")
        XCTAssertEqual(try gitLine(["rev-parse", "feature/payment"]), paymentHead, "取り込み元は変わらないこと")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
        waitUntilGone(window.buttons["conflicts-continue"])
    }

    // MARK: - Bisect の残りの回数（#46）

    /// いまの bisect の範囲（`refs/bisect/bad` から辿れて good から辿れないコミット）について git が見積もる残りを、
    /// 画面と同じ文で返す。git の `rev-list --bisect-vars` の機械向けの出力（`bisect_nr=…`・`bisect_steps=…`）を読む。
    private func expectedBisectProgressText() throws -> String {
        let goodRefs = try git(["for-each-ref", "--format=%(refname)", "refs/bisect/good-*"])
            .split(separator: "\n").map(String.init)
        XCTAssertFalse(goodRefs.isEmpty, "good の印が無い")
        var values: [String: Int] = [:]
        for line in try git(["rev-list", "--bisect-vars", "refs/bisect/bad", "--not"] + goodRefs).split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2, let number = Int(parts[1]) { values[parts[0]] = number }
        }
        let left = try XCTUnwrap(values["bisect_nr"], "bisect_nr が読めない")
        let steps = try XCTUnwrap(values["bisect_steps"], "bisect_steps が読めない")
        return "あと約 \(steps) 回で見つかります（候補はあと \(left) 件）"
    }

    /// Bisect を始めると、残りの回数と候補の数が出る。Bad を付けると範囲が狭まり、表示も減った数に変わる。
    func testBisectShowsRemainingCountAndUpdatesAfterMark() throws {
        let good = try gitLine(["rev-parse", "HEAD"])
        for number in 1...8 {
            try commitFile("total=\(number)\n", to: "total.txt", message: "Change total \(number)")
        }
        let tip = try gitLine(["rev-parse", "HEAD"])

        let app = launch(action: "bisect")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Bisect — sample-shop")
        let badField = window.textFields["bisect-bad-field"]
        XCTAssertTrue(badField.waitForExistence(timeout: 15))
        waitForText(badField, equals: "HEAD")
        typeText(good, into: window.textFields["bisect-good-field"])
        let start = window.buttons["bisect-start"]
        waitUntilEnabled(start)
        start.click()

        let progress = anyElement("bisect-progress", in: window)
        XCTAssertTrue(progress.waitForExistence(timeout: 30), "残りの回数が出ない")
        let firstText = try expectedBisectProgressText()
        waitForText(progress, equals: firstText)

        let bad = window.buttons["bisect-bad"]
        XCTAssertTrue(bad.waitForExistence(timeout: 10))
        waitUntilEnabled(bad)
        let tested = try gitLine(["rev-parse", "HEAD"])
        XCTAssertNotEqual(tested, tip, "good と bad のあいだのコミットを調べていない")
        bad.click()

        waitUntil("Bad の印が調べたコミットに動く") {
            self.gitLineIfSucceeds(["rev-parse", "--verify", "-q", "refs/bisect/bad"]) == tested
                && self.gitLineIfSucceeds(["rev-parse", "HEAD"]) != tested
        }
        let secondText = try expectedBisectProgressText()
        XCTAssertNotEqual(secondText, firstText, "事前準備: 範囲が狭まって残りが変わること")
        waitForText(progress, equals: secondText)

        let finish = window.buttons["bisect-finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 10))
        waitUntilEnabled(finish)
        finish.click()
        pressAlertButton(app, title: "終了して元に戻る", excluding: "bisect-finish")
        waitUntil("Bisect が終わる") { !self.gitSucceeds(["bisect", "log"]) }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), tip)
    }
}
