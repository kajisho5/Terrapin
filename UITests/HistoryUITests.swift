import XCTest

/// 履歴を作り替える操作の画面（Merge と、競合の解決）を実際に操作して確かめるテスト。名前はすべて架空。
///
/// Reset の画面はコミット（履歴画面のショートカットメニューや Reflog）から開くもので、`--action` からは直接開けないため対象外。
final class HistoryUITests: TerrapinUITestCase {
    /// main と feature/payment が枝分かれした状態にする。
    /// - Parameters:
    ///   - paymentReadme: feature/payment 側で README.md をこの内容にする（nil なら README.md は変えず、別のファイルを足す）。
    ///   - mainReadme: main 側で README.md をこの内容にする。
    private func makeDivergedBranches(paymentReadme: String?, mainReadme: String) throws {
        try git(["checkout", "-b", "feature/payment"])
        if let paymentReadme {
            try write(paymentReadme, to: "README.md")
        } else {
            try write("struct PaymentView {}\n", to: "PaymentView.swift")
        }
        try git(["add", "-A"])
        try git(["commit", "-m", "Add payment"])
        try git(["checkout", "main"])
        try write(mainReadme, to: "README.md")
        try git(["add", "-A"])
        try git(["commit", "-m", "Update readme on main"])
    }

    /// Merge 画面でマージ元を入れて Merge を押す。
    private func startMerge(_ app: XCUIApplication, source: String) -> XCUIElement {
        let window = waitForWindow(app, title: "Merge — sample-shop")
        let mergeButton = window.buttons["merge-button"]
        XCTAssertTrue(mergeButton.waitForExistence(timeout: 10))
        XCTAssertFalse(mergeButton.isEnabled, "マージ元が空のあいだは押せないこと")

        typeText(source, into: window.textFields["merge-source"])
        waitUntilEnabled(mergeButton)
        mergeButton.click()
        return window
    }

    // MARK: - Merge

    /// 競合しないブランチをマージすると、相手のコミットが現在のブランチの履歴に入る。
    func testMergeWithoutConflict() throws {
        try makeDivergedBranches(paymentReadme: nil, mainReadme: "v2\n")
        let paymentHead = try gitLine(["rev-parse", "feature/payment"])

        let app = launch(action: "merge")
        _ = startMerge(app, source: "feature/payment")

        // 成功しても Merge 画面は開いたまま（完了の表示が出る）なので、git の結果で待つ。
        waitUntil("feature/payment が main に取り込まれる") {
            self.gitSucceeds(["merge-base", "--is-ancestor", paymentHead, "HEAD"])
        }

        XCTAssertEqual(try currentBranch(), "main")
        let subjects = try git(["log", "--format=%s"]).split(separator: "\n").map(String.init)
        XCTAssertTrue(subjects.contains("Add payment"), "相手のコミットが履歴に無い: \(subjects)")
        XCTAssertTrue(subjects.contains("Update readme on main"))
        // 枝分かれしていたので、親が 2 つのマージコミットになる。
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^2"]), paymentHead)
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: repo.appendingPathComponent("PaymentView.swift").path))
        app.terminate()
    }

    /// 同じ行を両方で変えたブランチをマージすると競合の画面が開き、「自分側を採用」→「続行」でマージが完了する。
    func testMergeConflictResolvedWithOurs() throws {
        try makeDivergedBranches(paymentReadme: "payment side\n", mainReadme: "main side\n")
        let paymentHead = try gitLine(["rev-parse", "feature/payment"])

        let app = launch(action: "merge")
        let mergeWindow = startMerge(app, source: "feature/payment")

        // 競合すると Merge 画面は閉じ、進行中の操作の画面が開く。
        let window = waitForWindow(app, title: "進行中の操作 — sample-shop")
        waitUntilGone(mergeWindow)
        XCTAssertTrue(gitSucceeds(["rev-parse", "-q", "--verify", "MERGE_HEAD"]), "マージ中になっていない")

        // 競合したファイルは README.md の 1 つだけなので、行の「自分側を採用」は 1 つ。
        let oursButton = window.buttons["conflicts-ours"]
        XCTAssertTrue(oursButton.waitForExistence(timeout: 15), "競合したファイルの行が出ない")
        waitUntilEnabled(oursButton)
        oursButton.click()

        // 解決すると一覧から消える（その後で続行する。消える前に押すと、処理中のため無視される）。
        waitUntilGone(oursButton)
        let continueButton = window.buttons["conflicts-continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 10))
        waitUntilEnabled(continueButton)
        continueButton.click()

        waitUntil("マージが完了する") {
            !self.gitSucceeds(["rev-parse", "-q", "--verify", "MERGE_HEAD"])
        }
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^2"]), paymentHead, "マージコミットになっていない")
        // 自分側（main）の内容が残る。
        XCTAssertEqual(try String(contentsOf: repo.appendingPathComponent("README.md"), encoding: .utf8), "main side\n")
        app.terminate()
    }
}
