import XCTest

/// Issue #67 バッチ 1 の 5〜8 章（`docs/design/batch-67/DESIGN.md`）を実際に操作して確かめるテスト。
/// Reflog の行からの切り替え（#43）、履歴からの Rebase・ひとつ前とまとめる・子への移動（#52）、
/// Revision Graph の節に付いたブランチへの切り替え（#44）。あわせて、main にすでにあった
/// 履歴の Reword・範囲の Squash と、Revision Graph の「ここへ Switch...」も確かめる。名前はすべて架空。
final class HistoryRewriteSwitchUITests: TerrapinUITestCase {
    // MARK: - 共通

    /// 履歴画面の 1 行（識別子 `log-row-<ハッシュ>`）。
    private func rewriteLogRow(_ hash: String, in window: XCUIElement) -> XCUIElement {
        anyElement("log-row-\(hash)", in: window)
    }

    /// feature/payment を作って `commits`（ファイル・中身・件名）を順にコミットする。feature/payment にいたまま返す。
    /// - Returns: feature/payment のコミット（古い順）。
    private func makePaymentCommits(_ commits: [(path: String, text: String, subject: String)]) throws -> [String] {
        try git(["checkout", "-q", "-b", "feature/payment"])
        var hashes: [String] = []
        for commit in commits {
            hashes.append(try commitFile(commit.text, to: commit.path, message: commit.subject))
        }
        return hashes
    }

    /// 履歴画面を開き、`hash` の行が出るまで待つ。
    private func openLog(waitingFor hash: String) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "log")
        let window = waitForWindow(app, title: "Log — sample-shop")
        XCTAssertTrue(rewriteLogRow(hash, in: window).waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) の行が出ない")
        return (app, window)
    }

    /// 履歴画面の表示範囲を「すべてのブランチ」にする（`OngoingOperationUITests` と同じ選び方）。
    private func showAllLogBranches(_ app: XCUIApplication, in window: XCUIElement) {
        let scope = anyElement("log-scope", in: window)
        XCTAssertTrue(scope.waitForExistence(timeout: 10), "表示範囲のメニューが見つからない")
        scope.click()
        let allBranches = app.menuItems["すべてのブランチ"].firstMatch
        XCTAssertTrue(allBranches.waitForExistence(timeout: 10))
        allBranches.click()
    }

    /// 履歴画面から開いた Rebase の画面。`hashes` の行がすべて出るまで待つ。
    private func waitForRebaseWindow(_ app: XCUIApplication, rows hashes: [String]) -> XCUIElement {
        let window = waitForWindow(app, title: "Rebase — sample-shop")
        for hash in hashes {
            XCTAssertTrue(anyElement("rebase-row-\(hash)", in: window).waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) の行が出ない")
        }
        return window
    }

    /// Rebase の画面の行の扱い（ポップアップの表示）が `title` になるまで待つ。
    private func waitForRebaseChoice(_ title: String, row hash: String, in window: XCUIElement) {
        let popUp = anyElement("rebase-choice-\(hash)", in: window)
        XCTAssertTrue(popUp.waitForExistence(timeout: 10), "行 \(hash.prefix(7)) の扱いのメニューが見つからない")
        waitUntil("行 \(hash.prefix(7)) が \(title) になっている") { self.shownText(popUp).contains(title) }
    }

    /// 「Rebase」を押し、確認で「Rebase」を押す。
    private func confirmRebase(_ app: XCUIApplication, in window: XCUIElement) {
        let run = window.buttons["rebase-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()
        pressAlertButton(app, title: "Rebase", excluding: "rebase-run")
    }

    /// Switch / Checkout の画面で「Switch」を押す（押せるようになるまで待つ）。成功すると画面は閉じる。
    private func pressSwitch(in window: XCUIElement) {
        let button = window.buttons["switch-button"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "「Switch」が見つからない")
        waitUntilEnabled(button)
        button.click()
        waitUntilGone(window)
    }

    /// main と feature/payment が枝分かれした状態にする（main にいる）。
    /// - Returns: 節点の識別子に使う短いハッシュ（git の %h）と、完全なハッシュ。
    private func makeDivergedBranches() throws -> (base: String, paymentShort: String, payment: String, main: String) {
        let base = try gitLine(["rev-parse", "HEAD"])
        try git(["checkout", "-q", "-b", "feature/payment"])
        let payment = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["checkout", "-q", "main"])
        let main = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Add cart")
        return (base, try gitLine(["log", "-1", "--format=%h", payment]), payment, main)
    }

    // MARK: - Reflog（#43）

    /// 消したブランチの先端（Reflog にだけ残るコミット）の行で「ここへ Switch...」を押すと、Switch / Checkout の画面に
    /// そのハッシュが入って開く。切り替えると、ブランチから離れた状態でそのコミットにいる。
    func testReflogSwitchesToCommitOfDeletedBranch() throws {
        let payment = try makePaymentCommits([("PaymentView.swift", "struct PaymentView {}\n", "Add payment")])[0]
        try git(["checkout", "-q", "main"])
        try git(["branch", "-q", "-D", "feature/payment"])

        let app = launch(action: "reflog")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Reflog — sample-shop")
        waitForText(identifier: "reflog-description-HEAD@{1}", containing: "commit: Add payment", in: window)

        chooseContextMenu(app, on: anyElement("reflog-row-HEAD@{1}", in: window), item: "ここへ Switch...")
        let switchWindow = waitForWindow(app, title: "Switch / Checkout — sample-shop")
        let commitField = switchWindow.textFields["switch-commit"]
        XCTAssertTrue(commitField.waitForExistence(timeout: 10), "コミットの入力欄が出ない")
        XCTAssertEqual(commitField.value as? String, payment, "Reflog の行のハッシュが入っていない")
        pressSwitch(in: switchWindow)

        waitUntil("消したブランチの先端へ切り替わる") { (try? self.gitLine(["rev-parse", "HEAD"])) == payment }
        XCTAssertEqual(try currentBranch(), "HEAD", "ブランチから離れた状態になっていない")
        XCTAssertTrue(fileExists("PaymentView.swift"))
    }

    /// Reflog の行のコミットを手元のブランチが指していれば「ブランチ “…” へ Switch...」が出て、
    /// 押すと Switch / Checkout の画面でそのブランチが選ばれる。切り替えると、そのブランチにいる。
    func testReflogSwitchesToBranchPointingAtTheEntry() throws {
        let payment = try makePaymentCommits([("PaymentView.swift", "struct PaymentView {}\n", "Add payment")])[0]
        try git(["checkout", "-q", "main"])

        let app = launch(action: "reflog")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Reflog — sample-shop")
        waitForText(identifier: "reflog-description-HEAD@{1}", containing: "commit: Add payment", in: window)

        chooseContextMenu(app, on: anyElement("reflog-row-HEAD@{1}", in: window), item: "ブランチ “feature/payment” へ Switch...")
        let switchWindow = waitForWindow(app, title: "Switch / Checkout — sample-shop")
        let commitField = switchWindow.textFields["switch-commit"]
        XCTAssertTrue(commitField.waitForExistence(timeout: 10), "コミットの入力欄が出ない")
        XCTAssertFalse(anyElement("switch-hint", in: switchWindow).exists, "選ぶブランチが見つからなかった")
        pressSwitch(in: switchWindow)

        waitUntil("feature/payment へ切り替わる") { (try? self.currentBranch()) == "feature/payment" }
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), payment)
    }

    // MARK: - 履歴からの Rebase（#52）

    /// 3 つのコミットの真ん中の行で「ひとつ前のコミットとまとめる（Squash）...」を押すと、Rebase の画面がその行を Squash、
    /// ひとつ前を Pick にして開く。Rebase すると、コミットが 1 つ減り、まとめた変更とメッセージが残る。
    func testSquashIntoPreviousCommitFromHistory() throws {
        let mainHead = try gitLine(["rev-parse", "HEAD"])
        let payment = try makePaymentCommits([
            ("Payment.swift", "struct Payment { let amont: Int }\n", "Add payment model"),
            ("Payment.swift", "struct Payment { let amount: Int }\n", "Fix payment typo"),
            ("Receipt.swift", "struct Receipt {}\n", "Add receipt"),
        ])
        let (app, logWindow) = openLog(waitingFor: payment[2])
        defer { app.terminate() }

        chooseContextMenu(app, on: rewriteLogRow(payment[1], in: logWindow), item: "ひとつ前のコミットとまとめる（Squash）...")
        let window = waitForRebaseWindow(app, rows: payment)
        XCTAssertEqual(window.textFields["rebase-upstream"].value as? String, mainHead, "載せ替え先がひとつ前のコミットの親になっていない")
        waitForRebaseChoice("Squash", row: payment[1], in: window)
        waitForRebaseChoice("Pick", row: payment[0], in: window)
        waitForRebaseChoice("Pick", row: payment[2], in: window)
        confirmRebase(app, in: window)

        waitUntil("コミットが 1 つ減る") { (try? self.gitLine(["rev-list", "--count", "main..HEAD"])) == "2" }
        XCTAssertEqual(try currentBranch(), "feature/payment")
        XCTAssertEqual(try subjects("main..HEAD"), ["Add receipt", "Add payment model"])
        let message = try git(["log", "-1", "--format=%B", "HEAD~1"])
        XCTAssertTrue(message.contains("Fix payment typo"), "まとめたコミットのメッセージが残っていない: \(message)")
        XCTAssertEqual(try read("Payment.swift"), "struct Payment { let amount: Int }\n", "まとめた変更が入っていない")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    /// 別のブランチ（main）のコミットの行で「このコミットを載せ替え先にして Rebase...」を押すと、載せ替え先の欄に
    /// そのハッシュが入った Rebase の画面が開く。Rebase すると、現在のブランチがそのコミットの上に載る。
    func testRebaseOntoCommitOfAnotherBranchFromHistory() throws {
        let graph = try makeDivergedBranches()
        try git(["checkout", "-q", "feature/payment"])
        let (app, logWindow) = openLog(waitingFor: graph.payment)
        defer { app.terminate() }
        showAllLogBranches(app, in: logWindow)
        XCTAssertTrue(rewriteLogRow(graph.main, in: logWindow).waitForExistence(timeout: 30), "main のコミットの行が出ない")

        chooseContextMenu(app, on: rewriteLogRow(graph.main, in: logWindow), item: "このコミットを載せ替え先にして Rebase...")
        let window = waitForRebaseWindow(app, rows: [graph.payment])
        XCTAssertEqual(window.textFields["rebase-upstream"].value as? String, graph.main, "載せ替え先にそのコミットが入っていない")
        waitForRebaseChoice("Pick", row: graph.payment, in: window)
        confirmRebase(app, in: window)

        waitUntil("main のコミットの上に載る") { self.gitSucceeds(["merge-base", "--is-ancestor", graph.main, "HEAD"]) }
        XCTAssertEqual(try currentBranch(), "feature/payment")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^"]), graph.main)
        XCTAssertEqual(try subjects("main..HEAD"), ["Add payment"])
        XCTAssertTrue(fileExists("CartView.swift"), "main の変更が入っていない")
    }

    /// （main にあった機能）行の「このコミットのメッセージを修正（Reword）...」で、Rebase の画面がその行を Reword にして開く。
    /// メッセージを直して Rebase すると、件名だけが変わり、中身は変わらない。
    func testRewordFromHistory() throws {
        let mainHead = try gitLine(["rev-parse", "HEAD"])
        let payment = try makePaymentCommits([
            ("Payment.swift", "struct Payment {}\n", "Add payment modle"),
            ("Receipt.swift", "struct Receipt {}\n", "Add receipt"),
        ])
        let tree = try gitLine(["rev-parse", "HEAD^{tree}"])
        let (app, logWindow) = openLog(waitingFor: payment[1])
        defer { app.terminate() }

        chooseContextMenu(app, on: rewriteLogRow(payment[0], in: logWindow), item: "このコミットのメッセージを修正（Reword）...")
        let window = waitForRebaseWindow(app, rows: payment)
        XCTAssertEqual(window.textFields["rebase-upstream"].value as? String, mainHead, "載せ替え先がそのコミットの親になっていない")
        waitForRebaseChoice("Reword", row: payment[0], in: window)
        waitForRebaseChoice("Pick", row: payment[1], in: window)
        let editor = anyElement("rebase-row-\(payment[0])", in: window).textViews.firstMatch
        replaceText("Add payment model", in: editor)
        confirmRebase(app, in: window)

        waitUntil("メッセージが直る") { ((try? self.subjects("main..HEAD")) ?? []) == ["Add receipt", "Add payment model"] }
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^{tree}"]), tree, "中身が変わった")
        XCTAssertEqual(try currentBranch(), "feature/payment")
    }

    /// （main にあった機能）1 つの行を選び、別の行の「このコミットからここまでを 1 つにまとめる（Squash）...」を押すと、
    /// Rebase の画面が、いちばん古い行を Pick、残りを Squash にして開く。Rebase すると 1 つのコミットになる。
    func testSquashRangeFromHistory() throws {
        let mainHead = try gitLine(["rev-parse", "HEAD"])
        let payment = try makePaymentCommits([
            ("Payment.swift", "struct Payment {}\n", "Add payment model"),
            ("Receipt.swift", "struct Receipt {}\n", "Add receipt"),
            ("Coupon.swift", "struct Coupon {}\n", "Add coupon"),
        ])
        let tree = try gitLine(["rev-parse", "HEAD^{tree}"])
        let (app, logWindow) = openLog(waitingFor: payment[2])
        defer { app.terminate() }

        // 選択中の行（いちばん古い行）と、ショートカットメニューを開いた行（いちばん新しい行）の間をまとめる。
        rewriteLogRow(payment[0], in: logWindow).click()
        chooseContextMenu(app, on: rewriteLogRow(payment[2], in: logWindow), item: "このコミットからここまでを 1 つにまとめる（Squash）...")
        let window = waitForRebaseWindow(app, rows: payment)
        XCTAssertEqual(window.textFields["rebase-upstream"].value as? String, mainHead)
        waitForRebaseChoice("Pick", row: payment[0], in: window)
        waitForRebaseChoice("Squash", row: payment[1], in: window)
        waitForRebaseChoice("Squash", row: payment[2], in: window)
        confirmRebase(app, in: window)

        waitUntil("1 つのコミットになる") { (try? self.gitLine(["rev-list", "--count", "main..HEAD"])) == "1" }
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^{tree}"]), tree, "まとめた結果の中身が違う")
        XCTAssertEqual(try subjects("main..HEAD"), ["Add payment model"])
        XCTAssertEqual(try currentBranch(), "feature/payment")
    }

    // MARK: - 子への移動（#52）

    /// 「すべてのブランチ」で分かれ目のコミットを選ぶと、詳細の欄の「子」に 2 つのコミットが出る。
    /// 1 つを押すとそのコミットが選ばれ、そのコミット（枝の先端）には子が無いと出る。
    func testChildCommitsInDetailPane() throws {
        let graph = try makeDivergedBranches()
        let (app, window) = openLog(waitingFor: graph.main)
        defer { app.terminate() }
        showAllLogBranches(app, in: window)
        XCTAssertTrue(rewriteLogRow(graph.payment, in: window).waitForExistence(timeout: 30), "feature/payment のコミットの行が出ない")

        rewriteLogRow(graph.base, in: window).click()
        waitForText(identifier: "log-detail-message", containing: "first", in: window)
        let toPayment = anyElement("log-detail-child-\(graph.payment)", in: window)
        XCTAssertTrue(toPayment.waitForExistence(timeout: 10), "子に feature/payment のコミットが出ない")
        XCTAssertTrue(anyElement("log-detail-child-\(graph.main)", in: window).exists, "子に main のコミットが出ない")
        XCTAssertFalse(anyElement("log-detail-no-child", in: window).exists)

        toPayment.click()
        waitForText(identifier: "log-detail-message", containing: "Add payment", in: window)
        XCTAssertTrue(anyElement("log-detail-no-child", in: window).waitForExistence(timeout: 10), "枝の先端で「子は無い」と出ない")
        XCTAssertEqual(try currentBranch(), "main", "移動するだけで切り替えない")
    }

    // MARK: - Revision Graph（#44）

    /// 節に付いたブランチの「ブランチ “feature/payment” へ Switch...」で、Switch / Checkout の画面がそのブランチを選んで開く。
    /// 切り替えると、そのブランチにいる（ブランチから離れない）。
    func testRevisionGraphSwitchesToBranchOfNode() throws {
        let graph = try makeDivergedBranches()
        let app = launch(action: "revision-graph")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Revision Graph — sample-shop")
        let paymentNode = anyElement("revision-graph-node-\(graph.paymentShort)", in: window)
        XCTAssertTrue(paymentNode.waitForExistence(timeout: 30), "feature/payment の節点が出ない")

        chooseContextMenu(app, on: paymentNode, item: "ブランチ “feature/payment” へ Switch...")
        let switchWindow = waitForWindow(app, title: "Switch / Checkout — sample-shop")
        XCTAssertTrue(switchWindow.textFields["switch-commit"].waitForExistence(timeout: 10))
        XCTAssertFalse(anyElement("switch-hint", in: switchWindow).exists, "選ぶブランチが見つからなかった")
        pressSwitch(in: switchWindow)

        waitUntil("feature/payment へ切り替わる") { (try? self.gitLine(["symbolic-ref", "--short", "HEAD"])) == "feature/payment" }
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), graph.payment)
    }

    /// （main にあった機能）節の「ここへ Switch...」で、Switch / Checkout の画面にその節のハッシュが入って開く。
    /// 切り替えると、ブランチから離れた状態でそのコミットにいる。
    func testRevisionGraphSwitchesToNodeCommit() throws {
        let graph = try makeDivergedBranches()
        let app = launch(action: "revision-graph")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Revision Graph — sample-shop")
        let paymentNode = anyElement("revision-graph-node-\(graph.paymentShort)", in: window)
        XCTAssertTrue(paymentNode.waitForExistence(timeout: 30), "feature/payment の節点が出ない")

        chooseContextMenu(app, on: paymentNode, item: "ここへ Switch...")
        let switchWindow = waitForWindow(app, title: "Switch / Checkout — sample-shop")
        let commitField = switchWindow.textFields["switch-commit"]
        XCTAssertTrue(commitField.waitForExistence(timeout: 10), "コミットの入力欄が出ない")
        XCTAssertEqual(commitField.value as? String, graph.payment, "節のハッシュが入っていない")
        pressSwitch(in: switchWindow)

        waitUntil("節のコミットへ切り替わる") { (try? self.gitLine(["rev-parse", "HEAD"])) == graph.payment }
        XCTAssertEqual(try currentBranch(), "HEAD", "ブランチから離れた状態になっていない")
    }
}
