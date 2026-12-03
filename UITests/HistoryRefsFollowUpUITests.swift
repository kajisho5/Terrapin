import XCTest

/// 履歴・参照の画面で、まだ画面操作のテストが無かった操作（Issue #68）を実際に操作して確かめるテスト。
/// 履歴からのブランチ作成とパッチの書き出し（#52・#31）、参照ブラウザからのリモート側の削除（#40）、
/// リビジョングラフの節点からの比較とログ（#44）、Reflog からのブランチ作成（#43）。名前はすべて架空。
final class HistoryRefsFollowUpUITests: TerrapinUITestCase {
    // MARK: - 共通

    /// 履歴画面の 1 行（識別子 `log-row-<ハッシュ>`）。
    private func historyLogRow(_ hash: String, in window: XCUIElement) -> XCUIElement {
        anyElement("log-row-\(hash)", in: window)
    }

    /// ブランチ名を聞く確認（`RefPrompts.askText` の NSAlert）に名前を入れて「Create」を押す。
    /// アプリに向けて打つと、Mac の実行機では文字が確認の入力欄に入らず、空の名前で「Create」を押して
    /// 聞き直しが続いた（PR #112 の実行 47085378876）。履歴画面にも入力欄があるので、確認の小窓（dialog）の中の
    /// 入力欄に絞って打つ（`StructureOperationsUITests` のワークツリーのロックの理由と同じ探し方）。
    private func answerBranchNamePrompt(_ name: String, app: XCUIApplication) {
        let dialog = app.dialogs.firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 15), "ブランチ名を聞く画面が出ない")
        let field = dialog.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "ブランチ名の入力欄が出ない")
        field.click()
        field.typeText(name)
        XCTAssertEqual(field.value as? String, name, "ブランチ名が入力欄に入らない")
        let create = dialog.buttons["Create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10), "「Create」が出ない")
        create.click()
        waitUntilGone(dialog)
    }

    /// main と feature/payment が枝分かれした状態にする。
    /// - Returns: 節点の識別子に使う短いハッシュ（git の %h）と、完全なハッシュ。
    private func makeDivergedGraph() throws
        -> (paymentShort: String, paymentFull: String, mainShort: String, mainFull: String) {
        try git(["checkout", "-b", "feature/payment"])
        let payment = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["checkout", "main"])
        let main = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Add cart")
        return (
            try gitLine(["log", "-1", "--format=%h", payment]), payment,
            try gitLine(["log", "-1", "--format=%h", main]), main
        )
    }

    // MARK: - 履歴（#52・#31）

    /// 履歴のショートカットメニューの「このコミットからブランチを作成...」で名前を入れると、
    /// そのコミットを指すブランチができる。作ったブランチには切り替えない。
    func testCreateBranchFromHistoryRow() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        let readme = try commitFile("v2\n", to: "README.md", message: "Update readme")

        let app = launch(action: "log")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Log — sample-shop")
        XCTAssertTrue(historyLogRow(readme, in: window).waitForExistence(timeout: 30), "新しいコミットの行が出ない")

        chooseContextMenu(app, on: historyLogRow(first, in: window), item: "このコミットからブランチを作成...")
        answerBranchNamePrompt("feature/from-history", app: app)

        waitUntil("ブランチができる") { ((try? self.localBranches()) ?? []).contains("feature/from-history") }
        XCTAssertEqual(try gitLine(["rev-parse", "feature/from-history"]), first, "ショートカットメニューを開いた行のコミットを指していない")
        XCTAssertEqual(try currentBranch(), "main", "作ったブランチには切り替えない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), readme)
    }

    /// 履歴のショートカットメニューの「パッチとして書き出す...」で、Create Patch の画面が「このコミットから HEAD まで」と
    /// そのコミットを入れて開く。フォルダを選んで作ると、そのコミットから HEAD までのパッチができ、
    /// 2 つ前のコミットに順に当てると HEAD と同じ中身になる。
    func testSavePatchFromHistoryRow() throws {
        let base = try gitLine(["rev-parse", "HEAD"])
        let cart = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Add cart view")
        let payment = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment view")
        let headTree = try gitLine(["rev-parse", "HEAD^{tree}"])
        let patches = try makeSiblingFolder("patches")

        let app = launchAnsweringPanels(action: "log", panelAnswers: [patches.path])
        defer { app.terminate() }
        let logWindow = waitForWindow(app, title: "Log — sample-shop")
        XCTAssertTrue(historyLogRow(payment, in: logWindow).waitForExistence(timeout: 30), "新しいコミットの行が出ない")

        chooseContextMenu(app, on: historyLogRow(cart, in: logWindow), item: "パッチとして書き出す...")
        let window = waitForWindow(app, title: "Create Patch — sample-shop")
        let commitField = window.textFields["create-patch-commit"]
        XCTAssertTrue(commitField.waitForExistence(timeout: 10), "「このコミットから HEAD まで」の入力欄が出ない")
        XCTAssertEqual(commitField.value as? String, cart, "選んだコミットが入っていない")

        let choose = window.buttons["create-patch-choose-directory"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.click()
        waitForText(identifier: "create-patch-output-directory", containing: patches.path, in: window)

        let run = window.buttons["create-patch-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()
        waitForText(identifier: "create-patch-result-count", containing: "2 件", in: window, timeout: 60)
        XCTAssertFalse(anyElement("create-patch-error", in: window).exists, "エラーが出ている")

        let files = try FileManager.default.contentsOfDirectory(atPath: patches.path)
            .filter { $0.hasSuffix(".patch") }.sorted()
        XCTAssertEqual(files.count, 2, "選んだコミットから HEAD までの 2 つのパッチになっていない: \(files)")

        // 選んだコミットの親に戻して順に当てると、HEAD と同じ中身になる（選んだコミットも含まれている）。
        try git(["checkout", "-q", "--detach", base])
        try git(["am", "--quiet"] + files.map { patches.appendingPathComponent($0).path })
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^{tree}"]), headTree, "パッチを当てた結果が HEAD の中身と違う")
        XCTAssertEqual(try subjects("\(base)..HEAD"), ["Add payment view", "Add cart view"])
    }

    // MARK: - 参照ブラウザ（#40）

    /// 参照ブラウザでリモートのブランチの「リモート側を削除...」→ 確認で「リモート側を削除」を押すと、
    /// リモートのリポジトリからそのブランチが消える。手元のブランチとほかのリモートのブランチは残る。
    func testRefBrowserDeletesRemoteBranch() throws {
        let bare = siblingURL("origin-shop.git")
        try git(["init", "--bare", "-b", "main", bare.path])
        try git(["remote", "add", "origin", bare.path])
        try git(["branch", "feature/payment"])
        try git(["push", "origin", "main", "feature/payment"])
        XCTAssertTrue(
            gitSucceeds(["--git-dir", bare.path, "rev-parse", "--verify", "-q", "refs/heads/feature/payment"]),
            "事前準備: リモートにブランチがある"
        )

        let app = launch(action: "refs")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Browse All Refs — sample-shop")
        let originCategory = window.staticTexts["ref-category-remote:origin"]
        XCTAssertTrue(originCategory.waitForExistence(timeout: 30), "左の一覧に「origin」が出ない")
        originCategory.click()

        let row = window.staticTexts["ref-row-origin/feature/payment"]
        chooseContextMenu(app, on: row, item: "リモート側を削除...")
        pressAlertButton(app, title: "リモート側を削除")

        waitUntil("リモートからブランチが消える") {
            !self.gitSucceeds(["--git-dir", bare.path, "rev-parse", "--verify", "-q", "refs/heads/feature/payment"])
        }
        waitUntilGone(row)
        XCTAssertTrue(
            gitSucceeds(["--git-dir", bare.path, "rev-parse", "--verify", "-q", "refs/heads/main"]), "選んでいないブランチは消えないこと"
        )
        XCTAssertEqual(try localBranches().sorted(), ["feature/payment", "main"], "手元のブランチは残ること")
        XCTAssertTrue(window.staticTexts["ref-row-origin/main"].exists, "選んでいないリモートのブランチは一覧に残ること")
    }

    // MARK: - リビジョングラフ（#44）

    /// 節点を 1 つ選び、⌘ を押しながらもう 1 つ選ぶと「2 つの差分を見る」が出る。押すと、図の下にある方（古い側）から
    /// 上にある方への差分の画面が開き、両方の枝で足したファイルが出る。
    func testRevisionGraphComparesTwoSelectedNodes() throws {
        let graph = try makeDivergedGraph()
        let app = launch(action: "revision-graph")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Revision Graph — sample-shop")

        let paymentNode = anyElement("revision-graph-node-\(graph.paymentShort)", in: window)
        let mainNode = anyElement("revision-graph-node-\(graph.mainShort)", in: window)
        XCTAssertTrue(paymentNode.waitForExistence(timeout: 30), "feature/payment の節点が出ない")
        XCTAssertTrue(mainNode.waitForExistence(timeout: 10), "main の節点が出ない")

        paymentNode.click()
        XCTAssertTrue(window.buttons["revision-graph-show-log"].waitForExistence(timeout: 10), "1 つ選んだときの操作が出ない")
        XCUIElement.perform(withKeyModifiers: .command) { mainNode.click() }
        let compare = window.buttons["revision-graph-compare"]
        XCTAssertTrue(compare.waitForExistence(timeout: 10), "2 つ選んでも「2 つの差分を見る」が出ない")

        // 比べる向きは図の並びで決まる（下にある方が比べる元）。
        let paymentIsLower = paymentNode.frame.minY > mainNode.frame.minY
        let base = paymentIsLower ? graph.paymentFull : graph.mainFull
        let target = paymentIsLower ? graph.mainFull : graph.paymentFull
        compare.click()

        let diff = waitForWindow(app, title: "Diff \(base.prefix(8))..\(target.prefix(8)) — sample-shop")
        XCTAssertTrue(diff.staticTexts["diff-file-PaymentView.swift"].waitForExistence(timeout: 30), "feature/payment で足したファイルが出ない")
        XCTAssertTrue(diff.staticTexts["diff-file-CartView.swift"].exists, "main で足したファイルが出ない")
        XCTAssertFalse(diff.staticTexts["diff-file-README.md"].exists, "両方で同じファイルは差分に入らない")
    }

    /// 節点を選んで「ログを開く」を押すと、その節点の参照（feature/payment）を起点にした履歴の画面が開く。
    /// 現在のブランチ（main）にしか無いコミットは出ない。
    func testRevisionGraphOpensLogFromSelectedNode() throws {
        let graph = try makeDivergedGraph()
        let first = try gitLine(["rev-parse", "main~1"])
        let app = launch(action: "revision-graph")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Revision Graph — sample-shop")

        let paymentNode = anyElement("revision-graph-node-\(graph.paymentShort)", in: window)
        XCTAssertTrue(paymentNode.waitForExistence(timeout: 30), "feature/payment の節点が出ない")
        paymentNode.click()
        let showLog = window.buttons["revision-graph-show-log"]
        XCTAssertTrue(showLog.waitForExistence(timeout: 10), "「ログを開く」が出ない")
        showLog.click()

        let log = waitForWindow(app, title: "Log — sample-shop")
        XCTAssertTrue(historyLogRow(graph.paymentFull, in: log).waitForExistence(timeout: 30), "feature/payment のコミットが出ない")
        XCTAssertTrue(historyLogRow(first, in: log).exists, "feature/payment の元になったコミットが出ない")
        XCTAssertFalse(historyLogRow(graph.mainFull, in: log).exists, "main にしか無いコミットが出ている（起点が feature/payment でない）")
        XCTAssertEqual(try currentBranch(), "main", "ログを開くだけで切り替えない")
    }

    // MARK: - Reflog（#43）

    /// Reflog で消えたコミットの行の「ここからブランチを作成...」に名前を入れると、そのコミットを指すブランチができる。
    /// 現在のブランチと作業ツリーは変わらない。
    func testReflogCreatesBranchAtLostCommit() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        let payment = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["reset", "--hard", "HEAD~1"])
        XCTAssertFalse(fileExists("PaymentView.swift"), "事前準備: Add payment が消えた状態になっていない")

        let app = launch(action: "reflog")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Reflog — sample-shop")
        waitForText(identifier: "reflog-description-HEAD@{1}", containing: "commit: Add payment", in: window)

        chooseContextMenu(app, on: anyElement("reflog-row-HEAD@{1}", in: window), item: "ここからブランチを作成...")
        answerBranchNamePrompt("feature/recovered", app: app)

        waitUntil("ブランチができる") { ((try? self.localBranches()) ?? []).contains("feature/recovered") }
        XCTAssertEqual(try gitLine(["rev-parse", "feature/recovered"]), payment, "消えたコミットを指していない")
        XCTAssertEqual(try currentBranch(), "main", "作ったブランチには切り替えない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), first)
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }
}
