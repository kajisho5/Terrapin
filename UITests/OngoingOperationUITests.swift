import XCTest

/// 途中で止まった操作の続き（続行・スキップ・中止）と、その周りの操作（Bisect の Skip、Merge の Fast-forward only、
/// Reset の Mixed、複数コミットの Cherry-pick、Rebase の autosquash）を実際に操作して確かめるテスト。名前はすべて架空。
final class OngoingOperationUITests: TerrapinUITestCase {
    // MARK: - 準備

    /// main の README.md を「main side」にし、feature/payment に 3 つのコミット（Payment.swift を足す・
    /// README.md を「payment side」にする・Debug.txt を足す）を作る。feature/payment にいる状態で返す。
    /// - Returns: main の先端と、feature/payment のコミット（古い順）。
    private func makeConflictingPaymentBranch() throws -> (main: String, payment: [String]) {
        try git(["checkout", "-b", "feature/payment"])
        var payment: [String] = []
        payment.append(try commitFile("struct Payment {}\n", to: "Payment.swift", message: "Add payment model"))
        payment.append(try commitFile("payment side\n", to: "README.md", message: "Change readme on payment"))
        payment.append(try commitFile("debug\n", to: "Debug.txt", message: "Add debug log"))
        try git(["checkout", "main"])
        let mainHead = try commitFile("main side\n", to: "README.md", message: "Change readme on main")
        try git(["checkout", "feature/payment"])
        return (mainHead, payment)
    }

    /// `.git` の中の目印（`rebase-merge` など）があるか。場所は git に尋ねる（worktree でも同じ書き方で済むように）。
    private func gitMarkerExists(_ name: String) throws -> Bool {
        let path = try gitLine(["rev-parse", "--path-format=absolute", "--git-path", name])
        return FileManager.default.fileExists(atPath: path)
    }

    /// Rebase 画面を開いて main を載せ替え先にし、`hashes` の行が出るまで待つ。
    private func openRebaseOntoMain(expecting hashes: [String]) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "rebase")
        let window = waitForWindow(app, title: "Rebase — sample-shop")
        typeText("main", into: window.textFields["rebase-upstream"])
        let load = window.buttons["rebase-load"]
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        waitUntilEnabled(load)
        load.click()
        for hash in hashes {
            XCTAssertTrue(anyElement("rebase-row-\(hash)", in: window).waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) の行が出ない")
        }
        return (app, window)
    }

    /// 行の扱いをメニューから選ぶ。
    private func chooseRebaseChoice(_ title: String, forRow hash: String, app: XCUIApplication, window: XCUIElement) {
        let popUp = anyElement("rebase-choice-\(hash)", in: window)
        XCTAssertTrue(popUp.waitForExistence(timeout: 10), "行 \(hash.prefix(7)) の扱いのメニューが見つからない")
        popUp.click()
        let item = app.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "扱いのメニューに「\(title)」が出ない")
        item.click()
        waitUntil("行 \(hash.prefix(7)) が \(title) になる") { self.shownText(popUp).contains(title) }
    }

    /// 「Rebase」を押し、確認で「Rebase」を押す。
    private func confirmRebase(_ app: XCUIApplication, window: XCUIElement) {
        let run = window.buttons["rebase-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()
        pressAlertButton(app, title: "Rebase", excluding: "rebase-run")
    }

    /// 対話式 Rebase（Debug.txt のコミットを Drop）を始め、README.md の競合で止まって進行中の操作の画面が開くまで進める。
    private func startInteractiveRebaseThatConflicts() throws
        -> (app: XCUIApplication, window: XCUIElement, main: String, payment: [String]) {
        let (mainHead, payment) = try makeConflictingPaymentBranch()
        let (app, rebaseWindow) = openRebaseOntoMain(expecting: payment)
        chooseRebaseChoice("Drop", forRow: payment[2], app: app, window: rebaseWindow)
        confirmRebase(app, window: rebaseWindow)

        // 競合すると Rebase 画面は閉じ、進行中の操作の画面が開く。
        let window = waitForWindow(app, title: "進行中の操作 — sample-shop")
        waitUntilGone(rebaseWindow)
        XCTAssertTrue(try gitMarkerExists("rebase-merge"), "リベースの途中になっていない")
        XCTAssertTrue(try gitMarkerExists("rebase-merge/interactive"), "対話式のリベースになっていない")
        // 競合したファイルは README.md の 1 つだけなので、行のボタンは 1 組。
        XCTAssertTrue(window.buttons["conflicts-ours"].waitForExistence(timeout: 15), "競合したファイルの行が出ない")
        return (app, window, mainHead, payment)
    }

    /// 進行中の操作の画面のボタンを押す（押せるようになるまで待つ）。
    private func pressConflictsButton(_ identifier: String, in window: XCUIElement) {
        let button = window.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "\(identifier) が見つからない")
        waitUntilEnabled(button)
        button.click()
    }

    /// 履歴画面を開き、`hashes` の行が出るまで待つ。
    private func openLogExpecting(_ hashes: [String]) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "log")
        let window = waitForWindow(app, title: "Log — sample-shop")
        for hash in hashes {
            XCTAssertTrue(anyElement("log-row-\(hash)", in: window).waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) の行が出ない")
        }
        return (app, window)
    }

    /// 履歴画面の表示範囲を「すべてのブランチ」にする。
    private func showAllBranches(_ app: XCUIApplication, in window: XCUIElement) {
        let scope = anyElement("log-scope", in: window)
        XCTAssertTrue(scope.waitForExistence(timeout: 10), "表示範囲のメニューが見つからない")
        scope.click()
        let allBranches = app.menuItems["すべてのブランチ"].firstMatch
        XCTAssertTrue(allBranches.waitForExistence(timeout: 10))
        allBranches.click()
    }

    // MARK: - (a)〜(c) 対話式 Rebase の続行・スキップ・中止

    /// 対話式 Rebase が競合で止まり、「相手側を採用」（リベース中は自分のコミットの側）→「続行」で最後まで終わる。
    func testInteractiveRebaseConflictTakeTheirsThenContinue() throws {
        let (app, window, mainHead, _) = try startInteractiveRebaseThatConflicts()
        defer { app.terminate() }

        pressConflictsButton("conflicts-theirs", in: window)
        waitUntilGone(window.buttons["conflicts-theirs"])
        pressConflictsButton("conflicts-continue", in: window)

        waitUntil("リベースが終わる") { (try? self.gitMarkerExists("rebase-merge")) == false }
        XCTAssertEqual(try currentBranch(), "feature/payment")
        XCTAssertEqual(try subjects("main..HEAD"), ["Change readme on payment", "Add payment model"], "Drop した行が残っているか、並びが違う")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD~2"]), mainHead, "main の先端の上に載っていない")
        XCTAssertEqual(try read("README.md"), "payment side\n", "相手側（載せ替えているコミット）の内容になっていない")
        XCTAssertFalse(fileExists("Debug.txt"), "Drop したコミットの変更が残っている")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    /// 対話式 Rebase が競合で止まり、「スキップ」で止まったコミットを取り込まずに最後まで終わる。
    func testInteractiveRebaseConflictSkip() throws {
        let (app, window, mainHead, _) = try startInteractiveRebaseThatConflicts()
        defer { app.terminate() }

        pressConflictsButton("conflicts-skip", in: window)

        waitUntil("リベースが終わる") { (try? self.gitMarkerExists("rebase-merge")) == false }
        XCTAssertEqual(try currentBranch(), "feature/payment")
        XCTAssertEqual(try subjects("main..HEAD"), ["Add payment model"], "スキップしたコミットが残っている")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^"]), mainHead)
        XCTAssertEqual(try read("README.md"), "main side\n", "スキップしたのに README.md が変わっている")
        XCTAssertTrue(fileExists("Payment.swift"))
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    /// 対話式 Rebase が競合で止まり、「中止」→ 確認で「中止する」で、始める前のブランチと先端に戻る。
    func testInteractiveRebaseConflictAbortRestoresBranch() throws {
        let (app, window, _, payment) = try startInteractiveRebaseThatConflicts()
        defer { app.terminate() }

        pressConflictsButton("conflicts-abort", in: window)
        pressAlertButton(app, title: "中止する")

        waitUntil("リベースが取りやめになる") { (try? self.gitMarkerExists("rebase-merge")) == false }
        XCTAssertEqual(try currentBranch(), "feature/payment")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), payment[2], "始める前の先端に戻っていない")
        XCTAssertEqual(try read("README.md"), "payment side\n")
        XCTAssertTrue(fileExists("Debug.txt"))
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
        // 途中の操作が無くなったので、続行・中止のボタンは消える。
        waitUntilGone(window.buttons["conflicts-continue"])
    }

    // MARK: - (d) Cherry-pick の競合を解決して続行

    /// 履歴画面のショートカットメニューの Cherry-pick が競合で止まり、ファイルを手で直して「解決済みにする」→「続行」で取り込める。
    func testCherryPickConflictResolvedManuallyThenContinue() throws {
        try git(["checkout", "-b", "feature/payment"])
        let paymentHead = try commitFile("payment side\n", to: "README.md", message: "Change readme on payment")
        try git(["checkout", "main"])
        let mainHead = try commitFile("main side\n", to: "README.md", message: "Change readme on main")

        let (app, logWindow) = openLogExpecting([mainHead])
        defer { app.terminate() }
        showAllBranches(app, in: logWindow)
        chooseContextMenu(app, on: anyElement("log-row-\(paymentHead)", in: logWindow), item: "Cherry-pick")
        let pickWindow = waitForWindow(app, title: "Cherry-pick — sample-shop")
        let run = pickWindow.buttons["pick-revert-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()

        let window = waitForWindow(app, title: "進行中の操作 — sample-shop")
        waitUntilGone(pickWindow)
        XCTAssertTrue(try gitMarkerExists("CHERRY_PICK_HEAD"), "Cherry-pick の途中になっていない")
        XCTAssertTrue(window.buttons["conflicts-resolved"].waitForExistence(timeout: 15), "競合したファイルの行が出ない")

        try write("main and payment\n", to: "README.md")
        pressConflictsButton("conflicts-resolved", in: window)
        waitUntilGone(window.buttons["conflicts-resolved"])
        pressConflictsButton("conflicts-continue", in: window)

        waitUntil("Cherry-pick が終わる") { (try? self.gitMarkerExists("CHERRY_PICK_HEAD")) == false }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^"]), mainHead, "main の先端の上にできていない")
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%s"]), "Change readme on payment")
        XCTAssertEqual(try read("README.md"), "main and payment\n", "手で直した内容になっていない")
        XCTAssertEqual(try gitLine(["rev-parse", "feature/payment"]), paymentHead, "取り込み元は変わらないこと")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: - (e) Bisect の Skip

    /// Bisect の途中で「Skip」を押すと、そのコミットが飛ばした印（refs/bisect/skip-*）付きになり、別のコミットに進む。
    /// 「終了して元に戻る」で元のブランチと先端に戻る。
    func testBisectSkipMovesToAnotherCommit() throws {
        var hashes = [try gitLine(["rev-parse", "HEAD"])]
        hashes.append(try commitFile("total=100\n", to: "total.txt", message: "Add total"))
        hashes.append(try commitFile("total=-1\n", to: "total.txt", message: "Break total"))
        hashes.append(try commitFile("tax is included\n", to: "notes.txt", message: "Add tax note"))
        hashes.append(try commitFile("v2\n", to: "README.md", message: "Update readme"))

        let app = launch(action: "bisect")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Bisect — sample-shop")
        let badField = window.textFields["bisect-bad-field"]
        XCTAssertTrue(badField.waitForExistence(timeout: 15))
        waitForText(badField, equals: "HEAD")
        typeText(hashes[0], into: window.textFields["bisect-good-field"])
        let start = window.buttons["bisect-start"]
        waitUntilEnabled(start)
        start.click()

        // Skip のボタンには識別子が無い（Bisect 画面は今回の変更の範囲外）ので、表示の文字で探す。
        let skip = window.buttons["bisect-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 30), "調べるコミットの画面にならない")
        waitUntilEnabled(skip)
        let tested = try gitLine(["rev-parse", "HEAD"])
        XCTAssertTrue(hashes[1...3].contains(tested), "good と bad のあいだのコミットを調べていない")
        skip.click()

        waitUntil("別のコミットに進む") {
            guard let head = try? self.gitLine(["rev-parse", "HEAD"]) else { return false }
            return head != tested && skip.exists && skip.isEnabled
        }
        XCTAssertTrue(gitSucceeds(["rev-parse", "-q", "--verify", "refs/bisect/skip-\(tested)"]), "飛ばしたコミットの印が無い")
        let next = try gitLine(["rev-parse", "HEAD"])
        XCTAssertTrue(hashes[1...3].contains(next), "次に調べるコミットが good と bad のあいだに無い")
        XCTAssertTrue(anyElement("bisect-current-commit", in: window).staticTexts[next].waitForExistence(timeout: 15),
                      "画面の「いま調べているコミット」が進んでいない")

        let finish = window.buttons["bisect-finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 10))
        waitUntilEnabled(finish)
        finish.click()
        pressAlertButton(app, title: "終了して元に戻る", excluding: "bisect-finish")
        waitUntil("Bisect が終わる") { !self.gitSucceeds(["bisect", "log"]) }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), hashes[4])
    }

    // MARK: - (f) Merge の Fast-forward only

    /// Merge 画面でマージ元と早送りの扱いを決めて Merge を押す。
    private func mergeWithFastForwardOnly(source: String) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "merge")
        let window = waitForWindow(app, title: "Merge — sample-shop")
        typeText(source, into: window.textFields["merge-source"])
        chooseSegment("Fast-forward only", in: window)
        let mergeButton = window.buttons["merge-button"]
        XCTAssertTrue(mergeButton.waitForExistence(timeout: 10))
        waitUntilEnabled(mergeButton)
        mergeButton.click()
        return (app, window)
    }

    /// 早送りできない（main にも別のコミットがある）ときは、マージせずに理由が出る。
    func testMergeFastForwardOnlyRefusesWhenDiverged() throws {
        try git(["checkout", "-b", "feature/payment"])
        try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")

        let (app, window) = mergeWithFastForwardOnly(source: "feature/payment")
        defer { app.terminate() }

        waitUntil("理由が出る") { self.combinedText(identifier: "merge-error", in: window).contains("早送りできない") }
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), mainHead, "マージされてはいけない")
        XCTAssertFalse(try gitMarkerExists("MERGE_HEAD"), "マージの途中になってはいけない")
        XCTAssertFalse(fileExists("PaymentView.swift"))
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
        XCTAssertFalse(window.buttons["merge-open-conflicts"].exists, "途中の操作は無いので、進行中の操作を開くボタンは出ない")
    }

    /// 早送りできるときは、マージコミットを作らずに先端が相手と同じになる。
    func testMergeFastForwardOnlyFastForwards() throws {
        try git(["checkout", "-b", "feature/payment"])
        let paymentHead = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["checkout", "main"])

        let (app, window) = mergeWithFastForwardOnly(source: "feature/payment")
        defer { app.terminate() }

        waitUntil("早送りされる") { (try? self.gitLine(["rev-parse", "HEAD"])) == paymentHead }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertFalse(window.descendants(matching: .any)["merge-error"].exists, "理由（失敗）が出てはいけない")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: - (g) Reset の Mixed

    /// Mixed で 1 つ前のコミットへ Reset すると、HEAD と索引が動き、取り消したコミットの変更は未ステージで残る。
    func testResetMixedKeepsChangesUnstaged() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        let payment = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        let readme = try commitFile("v2\n", to: "README.md", message: "Update readme")

        let (app, window) = openLogExpecting([readme, payment, first])
        defer { app.terminate() }
        chooseContextMenu(app, on: anyElement("log-row-\(payment)", in: window), item: "このコミットに Reset...")
        let resetWindow = waitForWindow(app, title: "Reset — sample-shop")
        let choice = resetWindow.buttons["reset-choice-mixed"]
        XCTAssertTrue(choice.waitForExistence(timeout: 15), "Mixed の選択肢が見つからない")
        choice.click()
        let run = resetWindow.buttons["reset-run"]
        waitForText(run, equals: "Reset（Mixed）")
        waitUntilEnabled(run)
        run.click()

        waitUntil("HEAD が Add payment に動く") { (try? self.gitLine(["rev-parse", "HEAD"])) == payment }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try statusLines(), [" M README.md"], "取り消したコミットの変更が未ステージで残っていない")
        XCTAssertEqual(try read("README.md"), "v2\n", "作業ツリーは変わらないこと")
        XCTAssertEqual(try subjects(), ["Add payment", "first"])
    }

    // MARK: - (h) 複数コミットの Cherry-pick

    /// ショートカットメニューから新しい方のコミットの Cherry-pick 画面を開き、古い方のコミットを欄から足すと、
    /// 古い順に並べ直されて、その順に両方が取り込まれる。
    func testCherryPickSeveralCommitsAddedInWindowAreAppliedOldestFirst() throws {
        try git(["checkout", "-b", "feature/payment"])
        let older = try commitFile("struct Payment {}\n", to: "Payment.swift", message: "Add payment model")
        let newer = try commitFile("struct Receipt {}\n", to: "Receipt.swift", message: "Add receipt")
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")

        let (app, logWindow) = openLogExpecting([mainHead])
        defer { app.terminate() }
        showAllBranches(app, in: logWindow)
        chooseContextMenu(app, on: anyElement("log-row-\(newer)", in: logWindow), item: "Cherry-pick")
        let window = waitForWindow(app, title: "Cherry-pick — sample-shop")
        XCTAssertTrue(anyElement("pick-revert-row-\(newer)", in: window).waitForExistence(timeout: 15))

        // 存在しない名前は足せず、理由が出る。
        typeText("feature/no-such-branch", into: window.textFields["pick-revert-add-field"])
        let add = window.buttons["pick-revert-add"]
        waitUntilEnabled(add)
        add.click()
        XCTAssertTrue(anyElement("pick-revert-add-problem", in: window).waitForExistence(timeout: 15), "足せない理由が出ない")
        XCTAssertFalse(anyElement("pick-revert-row-\(older)", in: window).exists)

        // 古い方のコミットを足す。
        replaceText(older, in: window.textFields["pick-revert-add-field"])
        waitUntilEnabled(add)
        add.click()
        XCTAssertTrue(anyElement("pick-revert-row-\(older)", in: window).waitForExistence(timeout: 15), "足したコミットの行が出ない")
        // 古い方が上（先に適用）に並ぶ。
        let olderRow = anyElement("pick-revert-row-\(older)", in: window)
        let newerRow = anyElement("pick-revert-row-\(newer)", in: window)
        XCTAssertLessThan(olderRow.frame.minY, newerRow.frame.minY, "古いコミットが先に並んでいない")

        let run = window.buttons["pick-revert-run"]
        waitUntilEnabled(run)
        run.click()

        waitUntil("main にコミットが 2 つ増える") { (try? self.gitLine(["rev-list", "--count", "\(mainHead)..HEAD"])) == "2" }
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertEqual(try subjects("\(mainHead)..HEAD"), ["Add receipt", "Add payment model"], "古い順に取り込まれていない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD~2"]), mainHead)
        XCTAssertTrue(fileExists("Payment.swift"))
        XCTAssertTrue(fileExists("Receipt.swift"))
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: - Rebase の autosquash

    /// autosquash を入れると、fixup! のコミットが対象の後ろへ動いて Fixup になり、実行すると 1 つにまとまる。
    /// 切ると元の並びと扱いに戻る。
    func testRebaseAutosquashMovesFixupAfterTarget() throws {
        try git(["checkout", "-b", "feature/payment"])
        let model = try commitFile("struct Payment { let amont: Int }\n", to: "Payment.swift", message: "Add payment model")
        let cart = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Add cart view")
        let fixup = try commitFile("struct Payment { let amount: Int }\n", to: "Payment.swift", message: "fixup! Add payment model")
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")
        try git(["checkout", "feature/payment"])

        let (app, window) = openRebaseOntoMain(expecting: [model, cart, fixup])
        defer { app.terminate() }
        let toggle = window.checkBoxes["rebase-autosquash"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "autosquash の切り替えが見つからない")
        let fixupChoice = anyElement("rebase-choice-\(fixup)", in: window)

        toggle.click()
        waitUntil("fixup! の行が Fixup になる") { self.shownText(fixupChoice).contains("Fixup") }
        let modelRow = anyElement("rebase-row-\(model)", in: window)
        let cartRow = anyElement("rebase-row-\(cart)", in: window)
        let fixupRow = anyElement("rebase-row-\(fixup)", in: window)
        XCTAssertLessThan(modelRow.frame.minY, fixupRow.frame.minY)
        XCTAssertLessThan(fixupRow.frame.minY, cartRow.frame.minY, "fixup! の行が対象のすぐ後ろに動いていない")

        // 切ると元に戻り、もう一度入れる。
        toggle.click()
        waitUntil("fixup! の行が Pick に戻る") { self.shownText(fixupChoice).contains("Pick") }
        toggle.click()
        waitUntil("もう一度 Fixup になる") { self.shownText(fixupChoice).contains("Fixup") }

        confirmRebase(app, window: window)
        waitUntil("main の上に 2 つのコミットが載る") {
            self.gitSucceeds(["merge-base", "--is-ancestor", mainHead, "HEAD"])
                && (try? self.subjects("main..HEAD")) == ["Add cart view", "Add payment model"]
        }
        XCTAssertEqual(try currentBranch(), "feature/payment")
        XCTAssertEqual(try read("Payment.swift"), "struct Payment { let amount: Int }\n", "fixup! の変更がまとめられていない")
        XCTAssertEqual(try git(["log", "-1", "--format=%B", "HEAD^"]).trimmingCharacters(in: .whitespacesAndNewlines),
                       "Add payment model", "Fixup のメッセージは捨てられること")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }
}
