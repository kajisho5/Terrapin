import XCTest

// MARK: - 履歴の作り替えと調査の画面テストで共通に使う道具（このファイルより後に足したテストでも使う）

extension TerrapinUITestCase {
    /// `--selected` を付けて起動する（Blame のように、選んだファイルを対象にする操作向け）。
    /// - Parameter selectedFiles: リポジトリの最上位からの相対パス。
    func launch(action: String, selectedFiles: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test", "--action", action, "--target", repo.path] + launchLanguage
            + selectedFiles.flatMap { ["--selected", repo.appendingPathComponent($0).path] }
        app.launchEnvironment = gitEnvironment
        app.launch()
        return app
    }

    /// 確認の NSAlert のボタンを押す。画面にも同じ文字のボタンがあるとき（Rebase など）向けに、
    /// 画面側のボタンの識別子を除いて探す。
    func pressAlertButton(_ app: XCUIApplication, title: String, excluding identifier: String) {
        let predicate = NSPredicate(format: "(title == %@ OR label == %@) AND identifier != %@", title, title, identifier)
        let button = app.buttons.matching(predicate).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "確認のダイアログに「\(title)」が出ない")
        button.click()
    }

    /// 入力欄の中身を入れ替える（全選択してから打つ）。
    func replaceText(_ text: String, in field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 10), "入力欄が見つからない")
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }

    /// ファイルを書いてコミットし、そのコミットのハッシュを返す。
    @discardableResult
    func commitFile(_ text: String, to relativePath: String, message: String, author: String? = nil) throws -> String {
        try write(text, to: relativePath)
        try git(["add", "-A"])
        var arguments = ["commit", "-m", message]
        if let author { arguments += ["--author", author] }
        try git(arguments)
        return try gitLine(["rev-parse", "HEAD"])
    }

    /// リポジトリの中にファイルがあるか。
    func fileExists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: repo.appendingPathComponent(relativePath).path)
    }

    /// `git log` の件名（新しい順）。`range` を渡すとその範囲だけ。
    func subjects(_ range: String = "HEAD") throws -> [String] {
        try git(["log", "--format=%s", range]).split(separator: "\n").map(String.init)
    }
}

// MARK: - Rebase・Merge のオプション

/// 対話式 Rebase と、Merge のオプション（Squash・No fast-forward）を実際に操作して確かめるテスト。名前はすべて架空。
final class RebaseMergeUITests: TerrapinUITestCase {
    /// feature/payment に `commits`（ファイル・中身・件名）を順にコミットし、main にも 1 つコミットを足す。
    /// 終わったら feature/payment に戻る。
    /// - Returns: main の先端と、feature/payment のコミット（古い順）。
    private func makePaymentBranch(_ commits: [(path: String, text: String, subject: String)]) throws -> (main: String, payment: [String]) {
        try git(["checkout", "-b", "feature/payment"])
        var hashes: [String] = []
        for commit in commits {
            hashes.append(try commitFile(commit.text, to: commit.path, message: commit.subject))
        }
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")
        try git(["checkout", "feature/payment"])
        return (mainHead, hashes)
    }

    /// Rebase 画面を開き、載せ替え先に main を入れて対象を読み込む。`hashes` の行がすべて出るまで待つ。
    private func openRebase(expecting hashes: [String]) -> (app: XCUIApplication, window: XCUIElement) {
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

    /// 行の扱い（Pick・Squash・Drop など）をメニューから選ぶ。
    private func choose(_ title: String, forRow hash: String, app: XCUIApplication, window: XCUIElement) {
        let popUp = anyElement("rebase-choice-\(hash)", in: window)
        XCTAssertTrue(popUp.waitForExistence(timeout: 10), "行 \(hash.prefix(7)) の扱いのメニューが見つからない")
        popUp.click()
        let item = app.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "扱いのメニューに「\(title)」が出ない")
        item.click()
        waitUntil("行 \(hash.prefix(7)) が \(title) になる") { self.shownText(popUp).contains(title) }
    }

    /// 「Rebase」を押し、確認で「Rebase」を押す。
    private func runRebase(_ app: XCUIApplication, window: XCUIElement) {
        let run = window.buttons["rebase-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()
        pressAlertButton(app, title: "Rebase", excluding: "rebase-run")
    }

    // MARK: Rebase

    /// 3 つのうち 2 つ目を Squash、3 つ目を Drop にして main の上に載せ替えると、
    /// main の上にコミットが 1 つだけ残り、2 つ目の変更とメッセージがまとめられ、3 つ目の変更は消える。
    func testRebaseSquashAndDrop() throws {
        let (mainHead, payment) = try makePaymentBranch([
            ("Payment.swift", "struct Payment { let amont: Int }\n", "Add payment model"),
            ("Payment.swift", "struct Payment { let amount: Int }\n", "Fix payment typo"),
            ("Debug.txt", "debug\n", "Add debug log"),
        ])
        let (app, window) = openRebase(expecting: payment)
        defer { app.terminate() }

        choose("Squash", forRow: payment[1], app: app, window: window)
        choose("Drop", forRow: payment[2], app: app, window: window)
        runRebase(app, window: window)

        waitUntil("main の上にコミットが 1 つだけになる") {
            self.gitSucceeds(["merge-base", "--is-ancestor", mainHead, "HEAD"])
                && (try? self.gitLine(["rev-list", "--count", "main..HEAD"])) == "1"
        }
        XCTAssertEqual(try currentBranch(), "feature/payment")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^"]), mainHead, "main の先端の上に載っていない")
        XCTAssertEqual(try subjects("main..HEAD"), ["Add payment model"])
        // Squash はメッセージを両方つなげる。
        let message = try git(["log", "-1", "--format=%B"])
        XCTAssertTrue(message.contains("Fix payment typo"), "Squash したコミットのメッセージが残っていない: \(message)")
        XCTAssertEqual(try read("Payment.swift"), "struct Payment { let amount: Int }\n", "Squash した変更が入っていない")
        XCTAssertFalse(fileExists("Debug.txt"), "Drop したコミットの変更が残っている")
        XCTAssertEqual(try read("README.md"), "v2\n", "main の変更が入っていない")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    /// 3 つ目の行を「上へ」で 1 つ上げてから実行すると、その順に適用し直される（1 つ目は上へ動かせない）。
    func testRebaseReordersCommits() throws {
        let (mainHead, payment) = try makePaymentBranch([
            ("Payment.swift", "struct Payment {}\n", "Add payment model"),
            ("CartView.swift", "struct CartView {}\n", "Add cart view"),
            ("Receipt.swift", "struct Receipt {}\n", "Add receipt"),
        ])
        let (app, window) = openRebase(expecting: payment)
        defer { app.terminate() }

        let firstUp = anyElement("rebase-move-up-\(payment[0])", in: window)
        XCTAssertTrue(firstUp.waitForExistence(timeout: 10))
        XCTAssertFalse(firstUp.isEnabled, "いちばん上の行は上へ動かせないこと")

        let thirdUp = anyElement("rebase-move-up-\(payment[2])", in: window)
        XCTAssertTrue(thirdUp.waitForExistence(timeout: 10))
        waitUntilEnabled(thirdUp)
        thirdUp.click()
        // 最後の行ではなくなったので、下へも動かせるようになる。
        waitUntilEnabled(anyElement("rebase-move-down-\(payment[2])", in: window))

        runRebase(app, window: window)

        waitUntil("main の上に並べ替えた順で載る") {
            self.gitSucceeds(["merge-base", "--is-ancestor", mainHead, "HEAD"])
                && (try? self.subjects("main..HEAD")) == ["Add cart view", "Add receipt", "Add payment model"]
        }
        XCTAssertEqual(try currentBranch(), "feature/payment")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD~3"]), mainHead)
        for path in ["Payment.swift", "CartView.swift", "Receipt.swift", "README.md"] {
            XCTAssertTrue(fileExists(path), "\(path) が無い")
        }
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: Merge のオプション

    /// Merge 画面でマージ元を入れる。
    private func openMerge(source: String) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "merge")
        let window = waitForWindow(app, title: "Merge — sample-shop")
        typeText(source, into: window.textFields["merge-source"])
        return (app, window)
    }

    private func pressMerge(in window: XCUIElement) {
        let mergeButton = window.buttons["merge-button"]
        XCTAssertTrue(mergeButton.waitForExistence(timeout: 10))
        waitUntilEnabled(mergeButton)
        mergeButton.click()
    }

    /// Squash を入れてマージすると、コミットは作られず、相手の変更が索引に載るだけ（マージ中にもならない）。
    func testMergeSquashStagesChangesWithoutCommit() throws {
        try git(["checkout", "-b", "feature/payment"])
        try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")

        let (app, window) = openMerge(source: "feature/payment")
        defer { app.terminate() }
        let squash = window.checkBoxes["merge-squash"]
        XCTAssertTrue(squash.waitForExistence(timeout: 10))
        squash.click()
        pressMerge(in: window)

        waitUntil("相手の変更が索引に載る") {
            (try? self.gitLine(["diff", "--cached", "--name-only"])) == "PaymentView.swift"
        }
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), mainHead, "コミットが作られてはいけない")
        XCTAssertFalse(try subjects().contains("Add payment"), "相手のコミットが履歴に入ってはいけない")
        XCTAssertFalse(gitSucceeds(["rev-parse", "-q", "--verify", "MERGE_HEAD"]), "マージ中になってはいけない")
        XCTAssertEqual(try statusLines(), ["A  PaymentView.swift"])
        XCTAssertEqual(try currentBranch(), "main")
    }

    /// No fast-forward を選ぶと、早送りできる場合でもマージコミット（親が 2 つ）ができる。
    func testMergeNoFastForwardCreatesMergeCommit() throws {
        let mainHead = try gitLine(["rev-parse", "HEAD"])
        try git(["checkout", "-b", "feature/payment"])
        let paymentHead = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["checkout", "main"])
        XCTAssertTrue(gitSucceeds(["merge-base", "--is-ancestor", "main", "feature/payment"]), "事前準備: 早送りできる状態になっていない")

        let (app, window) = openMerge(source: "feature/payment")
        defer { app.terminate() }
        chooseSegment("No fast-forward", in: window)
        pressMerge(in: window)

        waitUntil("マージコミットができる") {
            self.gitSucceeds(["rev-parse", "-q", "--verify", "HEAD^2"])
        }
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^1"]), mainHead, "1 番目の親が元の main でない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD^2"]), paymentHead, "2 番目の親が feature/payment でない")
        XCTAssertNotEqual(try gitLine(["rev-parse", "HEAD"]), paymentHead, "早送りになっている")
        XCTAssertEqual(try currentBranch(), "main")
        XCTAssertTrue(fileExists("PaymentView.swift"))
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: 合わせる前の競合の見込み

    /// 競合する相手を選ぶと「競合しそうです」の 1 行が出て、押すと競合しそうなファイルの名前が出る。
    /// 調べるだけで、HEAD・索引・作業ツリーは変わらない（Merge は押さない）。
    func testMergeShowsLikelyConflictFiles() throws {
        try commitFile("struct PaymentView {}\n", to: "Payment View.swift", message: "Add payment view")
        try git(["checkout", "-b", "feature/payment"])
        try commitFile("v2 payment\n", to: "README.md", message: "Update readme on payment")
        try commitFile("struct PaymentView { let amount: Int }\n", to: "Payment View.swift", message: "Add amount")
        try git(["checkout", "main"])
        try commitFile("v2 main\n", to: "README.md", message: "Update readme on main")
        let mainHead = try commitFile("struct PaymentView { let total: Int }\n", to: "Payment View.swift", message: "Add total")

        let (app, window) = openMerge(source: "feature/payment")
        defer { app.terminate() }

        waitForText(identifier: "merge-conflict-preview", containing: "競合しそうです: 2 個のファイル", in: window)
        let line = window.buttons["merge-conflict-preview"]
        XCTAssertTrue(line.waitForExistence(timeout: 10), "競合しそうの 1 行が押せる部品になっていない")
        line.click()
        waitForText(identifier: "merge-conflict-preview-files", containing: "Payment View.swift", in: window)
        waitForText(identifier: "merge-conflict-preview-files", containing: "README.md", in: window)

        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), mainHead, "調べただけで HEAD が動いた")
        XCTAssertFalse(gitSucceeds(["rev-parse", "-q", "--verify", "MERGE_HEAD"]), "調べただけでマージ中になった")
        XCTAssertEqual(try git(["status", "--porcelain"]), "", "調べただけで作業ツリーか索引が変わった")
    }

    /// 競合しない相手では「競合はなさそうです」と出る（名前の一覧は出ない）。
    func testMergeShowsNoLikelyConflict() throws {
        try git(["checkout", "-b", "feature/payment"])
        try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")

        let (app, window) = openMerge(source: "feature/payment")
        defer { app.terminate() }

        waitForText(identifier: "merge-conflict-preview", containing: "競合はなさそうです", in: window)
        XCTAssertFalse(anyElement("merge-conflict-preview-files", in: window).exists, "競合しないのに名前の一覧が出ている")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), mainHead)
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }
}
