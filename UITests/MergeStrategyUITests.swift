import XCTest

// MARK: - マージ戦略の指定（Issue #41）と、Rebase でマージを保つ指定（Issue #42）

/// Merge 画面の「詳しいオプション（マージのやり方）」と、Rebase 画面の「マージを保つ」を実際に操作して確かめるテスト。
/// 設計は docs/design/batch-67/DESIGN.md の 3.7・4.7。名前はすべて架空。
final class MergeStrategyUITests: TerrapinUITestCase {
    /// main と feature/coupon の両方で coupon.txt の同じ行を変える（feature/coupon では Coupon.swift も足す）。main に戻る。
    /// - Returns: main の先端。
    private func makeConflictingCouponBranch() throws -> String {
        try commitFile("base\n", to: "coupon.txt", message: "Add coupon text")
        try git(["checkout", "-b", "feature/coupon"])
        try commitFile("coupon side\n", to: "coupon.txt", message: "Change coupon on branch")
        try commitFile("struct Coupon {}\n", to: "Coupon.swift", message: "Add coupon model")
        try git(["checkout", "main"])
        return try commitFile("main side\n", to: "coupon.txt", message: "Change coupon on main")
    }

    /// Merge 画面を開き、マージ元を入れて「詳しいオプション」を開く。
    private func openMergeWithAdvancedOptions(source: String) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "merge")
        let window = waitForWindow(app, title: "Merge — sample-shop")
        typeText(source, into: window.textFields["merge-source"])
        let triangle = window.disclosureTriangles.firstMatch
        XCTAssertTrue(triangle.waitForExistence(timeout: 10), "「詳しいオプション」の開閉の三角が見つからない")
        let strategy = anyElement("merge-strategy", in: window)
        // 三角の部品の枠は、見出しの文字の上まで横に広がっている。真ん中（見出しの文字の上）を押しても開かなかった
        // （PR #115 の実行 48538669915・48549667054。値は 0 のまま、枠は x=184〜413.5 で、矢印は左端から約 25pt）。
        // 矢印そのものを押す。
        triangle.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: 25, dy: 0))
            .click()
        waitUntil("「詳しいオプション」が開く") { (triangle.value as? Int) == 1 }
        XCTAssertTrue(
            strategy.waitForExistence(timeout: 10),
            "「詳しいオプション」を開いても戦略の選択肢が出ない（三角の値: \(String(describing: triangle.value))、枠: \(triangle.frame)）\n\(window.debugDescription)"
        )
        return (app, window)
    }

    /// 戦略・戦略のオプションのポップアップで項目を選ぶ。
    private func chooseMergeStrategyItem(_ title: String, in identifier: String, app: XCUIApplication, window: XCUIElement) {
        let popUp = anyElement(identifier, in: window)
        XCTAssertTrue(popUp.waitForExistence(timeout: 10), "\(identifier) が見つからない")
        waitUntilEnabled(popUp)
        popUp.click()
        let item = app.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "\(identifier) のメニューに「\(title)」が出ない")
        item.click()
        waitUntil("\(identifier) が \(title) になる") { self.shownText(popUp).contains(title) }
    }

    /// 「Merge」を押し、何が起きるかの確認で「Merge」を押す。
    private func pressMergeAndConfirm(_ app: XCUIApplication, window: XCUIElement) {
        let mergeButton = window.buttons["merge-button"]
        XCTAssertTrue(mergeButton.waitForExistence(timeout: 10))
        waitUntilEnabled(mergeButton)
        mergeButton.click()
        pressAlertButton(app, title: "Merge", excluding: "merge-button")
    }

    /// `-X theirs` を選ぶと橙の注意が出て、Merge は競合で止まらずに終わる。競合した行は相手の内容になり、
    /// 競合しない変更（Coupon.swift）も取り込まれる。
    func testMergeWithTheirsOptionTakesTheirSideForConflicts() throws {
        let mainHead = try makeConflictingCouponBranch()
        let branchHead = try gitLine(["rev-parse", "feature/coupon"])
        let (app, window) = openMergeWithAdvancedOptions(source: "feature/coupon")
        defer { app.terminate() }

        chooseMergeStrategyItem("theirs", in: "merge-strategy-option", app: app, window: window)
        waitForText(identifier: "merge-strategy-warning", containing: "feature/coupon の側の内容になります", in: window)
        pressMergeAndConfirm(app, window: window)

        waitUntil("マージコミットができる") { self.gitSucceeds(["rev-parse", "-q", "--verify", "HEAD^2"]) }
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^1"]), mainHead)
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^2"]), branchHead)
        XCTAssertEqual(try read("coupon.txt"), "coupon side\n", "競合した行が相手の内容になっていない")
        XCTAssertTrue(fileExists("Coupon.swift"), "競合しない変更が取り込まれていない")
        XCTAssertFalse(gitSucceeds(["rev-parse", "-q", "--verify", "MERGE_HEAD"]), "マージ中のまま止まっている")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
        XCTAssertEqual(try currentBranch(), "main")
    }

    /// `-s ours` を選ぶと Squash は押せなくなり、オプション（-X）も選べなくなる。見込みの代わりに「競合は起きません」と出る。
    /// Merge すると親が 2 つのマージコミットができ、ファイルの中身は現在のブランチのまま。
    func testMergeWithOursStrategyKeepsCurrentContent() throws {
        let mainHead = try makeConflictingCouponBranch()
        let branchHead = try gitLine(["rev-parse", "feature/coupon"])
        let (app, window) = openMergeWithAdvancedOptions(source: "feature/coupon")
        defer { app.terminate() }

        let squash = window.checkBoxes["merge-squash"]
        XCTAssertTrue(squash.waitForExistence(timeout: 10))
        XCTAssertTrue(squash.isEnabled, "既定では Squash を選べること")
        chooseMergeStrategyItem("ours", in: "merge-strategy", app: app, window: window)
        waitUntil("Squash が押せなくなる") { !squash.isEnabled }
        waitUntil("戦略のオプションが選べなくなる") { !self.anyElement("merge-strategy-option", in: window).isEnabled }
        waitForText(identifier: "merge-strategy-warning", containing: "feature/coupon の変更は 1 つも取り込みません", in: window)
        XCTAssertTrue(anyElement("merge-strategy-no-conflict", in: window).waitForExistence(timeout: 10), "「競合は起きません」が出ない")
        pressMergeAndConfirm(app, window: window)

        waitUntil("マージコミットができる") { self.gitSucceeds(["rev-parse", "-q", "--verify", "HEAD^2"]) }
        let parents = try gitLine(["rev-list", "--parents", "-1", "HEAD"]).split(separator: " ")
        XCTAssertEqual(parents.count, 3, "親が 2 つのマージコミットでない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^1"]), mainHead)
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^2"]), branchHead)
        XCTAssertEqual(try read("coupon.txt"), "main side\n", "ours なのに中身が変わった")
        XCTAssertFalse(fileExists("Coupon.swift"), "ours なのに相手の変更が入った")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: Rebase でマージを保つ

    /// feature/receipt に feature/receipt-number を取り込んだマージを作り、main にも 1 つ足す。feature/receipt に戻る。
    /// - Returns: main の先端、マージでない 3 つのコミット、マージコミット。
    private func makeReceiptBranchWithMerge() throws -> (main: String, commits: [String], merge: String) {
        try git(["checkout", "-b", "feature/receipt"])
        let receipt = try commitFile("struct Receipt {}\n", to: "Receipt.swift", message: "Add receipt")
        try git(["checkout", "-b", "feature/receipt-number"])
        let number = try commitFile("struct ReceiptNumber {}\n", to: "ReceiptNumber.swift", message: "Add receipt number")
        try git(["checkout", "feature/receipt"])
        let view = try commitFile("struct ReceiptView {}\n", to: "ReceiptView.swift", message: "Show receipt")
        try git(["merge", "--no-ff", "--no-edit", "feature/receipt-number"])
        let merge = try gitLine(["rev-parse", "HEAD"])
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")
        try git(["checkout", "feature/receipt"])
        return (mainHead, [receipt, number, view], merge)
    }

    /// 「マージを保つ」を入れると、行の扱いのポップアップが無くなり、マージの行が出て、autosquash が押せなくなる。
    /// Rebase すると、マージが 1 件のまま main の上に載る。
    func testRebaseKeepingMergesRecreatesTheMerge() throws {
        let (mainHead, commits, merge) = try makeReceiptBranchWithMerge()
        let app = launch(action: "rebase")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Rebase — sample-shop")
        typeText("main", into: window.textFields["rebase-upstream"])
        let load = window.buttons["rebase-load"]
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        waitUntilEnabled(load)
        load.click()
        for hash in commits {
            XCTAssertTrue(anyElement("rebase-row-\(hash)", in: window).waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) の行が出ない")
        }
        XCTAssertTrue(anyElement("rebase-choice-\(commits[0])", in: window).exists, "入れる前は行の扱いを選べること")

        let keepMerges = window.checkBoxes["rebase-rebase-merges"]
        XCTAssertTrue(keepMerges.waitForExistence(timeout: 10), "「マージを保つ」が見つからない")
        waitUntilEnabled(keepMerges)
        XCTAssertEqual(keepMerges.value as? Int, 0, "既定では切")
        keepMerges.click()
        waitUntil("「マージを保つ」が入る") { (keepMerges.value as? Int) == 1 }

        XCTAssertTrue(anyElement("rebase-row-merge-\(merge)", in: window).waitForExistence(timeout: 10), "マージの行が出ない")
        waitUntil("行の扱いのポップアップが無くなる") { !self.anyElement("rebase-choice-\(commits[0])", in: window).exists }
        XCTAssertFalse(anyElement("rebase-move-up-\(commits[2])", in: window).exists, "並べ替えのボタンが残っている")
        let autosquash = window.checkBoxes["rebase-autosquash"]
        XCTAssertTrue(autosquash.waitForExistence(timeout: 10))
        waitUntil("autosquash が押せなくなる") { !autosquash.isEnabled }
        waitForText(identifier: "rebase-rebase-merges-notice", containing: "マージ 1 件を作り直します", in: window)

        let run = window.buttons["rebase-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()
        pressAlertButton(app, title: "Rebase", excluding: "rebase-run")

        waitUntil("main の上にマージを保ったまま載る") {
            self.gitSucceeds(["merge-base", "--is-ancestor", mainHead, "HEAD"])
                && (try? self.gitLine(["rev-list", "--count", "--merges", "main..HEAD"])) == "1"
        }
        XCTAssertEqual(try gitLine(["rev-list", "--count", "main..HEAD"]), "4", "マージでない 3 つとマージ 1 つ")
        XCTAssertNotEqual(try gitLine(["rev-parse", "HEAD"]), merge, "載せ替わっていない")
        XCTAssertEqual(try currentBranch(), "feature/receipt")
        for path in ["Receipt.swift", "ReceiptNumber.swift", "ReceiptView.swift"] {
            XCTAssertTrue(fileExists(path), "\(path) が無い")
        }
        XCTAssertEqual(try read("README.md"), "v2\n", "main の変更が入っていない")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }
}
