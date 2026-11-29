import XCTest

/// Commit 画面のハンク選択と、Push の画面を実際に操作して確かめるテスト。名前はすべて架空。
final class CommitPushUITests: TerrapinUITestCase {
    // MARK: - Commit 画面のハンク選択

    /// 20 行のファイルの 2 行目と 19 行目を変えると、離れているので差分は 2 つのハンクになる。
    /// 2 つ目のハンクのチェックを外してコミットすると、1 つ目だけがコミットされ、2 つ目は作業ツリーに残る。
    func testCommitOnlySelectedHunk() throws {
        let original = (1...20).map { "line \($0)" }
        try write(original.joined(separator: "\n") + "\n", to: "CartView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add cart view"])

        var changed = original
        changed[1] = "line 2 changed"
        changed[18] = "line 19 changed"
        try write(changed.joined(separator: "\n") + "\n", to: "CartView.swift")

        var committed = original
        committed[1] = "line 2 changed"

        let app = launch(action: "commit")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Commit — sample-shop")

        // 変更のあるファイルは 1 つだけなので、開いた時点で選ばれていて、右に差分とハンクのチェックが出る。
        let firstHunk = window.checkBoxes["commit-hunk-0"]
        let secondHunk = window.checkBoxes["commit-hunk-1"]
        XCTAssertTrue(firstHunk.waitForExistence(timeout: 30), "1 つ目のハンクのチェックが出ない")
        XCTAssertTrue(secondHunk.waitForExistence(timeout: 10), "2 つ目のハンクのチェックが出ない")
        XCTAssertFalse(window.checkBoxes["commit-hunk-2"].exists, "ハンクは 2 つのはず")

        secondHunk.click()
        // 一部だけを選ぶと、ファイルの行に「1/2 ハンク」と出る。
        waitForText(anyElement("commit-hunk-summary", in: window), equals: "1/2 ハンク")

        let message = window.textViews["commit-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.click()
        message.typeText("Rename the second line")

        let commitButton = window.buttons["commit-button"]
        waitUntilEnabled(commitButton)
        commitButton.click()

        waitUntil("コミットができる") {
            (try? self.gitLine(["log", "-1", "--format=%s"])) == "Rename the second line"
        }
        // コミットの中身: 2 行目だけが変わり、19 行目は元のまま。
        XCTAssertEqual(try git(["show", "HEAD:CartView.swift"]), committed.joined(separator: "\n") + "\n")
        // 作業ツリーのファイルは触られず、両方の変更が残っている。
        XCTAssertEqual(try read("CartView.swift"), changed.joined(separator: "\n") + "\n")
        // コミットとの差は 19 行目だけ。索引はコミットと同じ（ステージされたまま残る変更は無い）。
        let remaining = try git(["diff", "HEAD", "--", "CartView.swift"]).split(separator: "\n")
            .filter { ($0.hasPrefix("+") || $0.hasPrefix("-")) && !$0.hasPrefix("+++") && !$0.hasPrefix("---") }
            .map(String.init)
        XCTAssertEqual(remaining, ["-line 19", "+line 19 changed"])
        XCTAssertEqual(try git(["diff", "--cached", "--name-only"]), "")
    }

    // MARK: - Push

    /// ローカルの bare リポジトリ（origin-shop.git）を作り、origin として登録する。
    private func makeBareOrigin() throws -> URL {
        let bare = siblingURL("origin-shop.git")
        try git(["init", "--bare", "-b", "main", bare.path])
        try git(["remote", "add", "origin", bare.path])
        return bare
    }

    /// 手元で 1 つコミットを足す。
    private func commitPayment() throws -> String {
        try write("struct PaymentView {}\n", to: "PaymentView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add payment"])
        return try gitLine(["rev-parse", "HEAD"])
    }

    /// 実行を押して、完了の表示を待つ。失敗の表示が出たら、画面に出た git の出力をテストの失敗に添える。
    private func runAndWaitForSuccess(_ window: XCUIElement) {
        let runButton = window.buttons["operation-run-button"]
        XCTAssertTrue(runButton.waitForExistence(timeout: 15))
        waitUntilEnabled(runButton)
        runButton.click()

        let succeeded = anyElement("operation-succeeded", in: window)
        if !succeeded.waitForExistence(timeout: 60) {
            let failed = anyElement("operation-failed", in: window).exists
            XCTFail(failed ? "Push が失敗と表示された" : "Push が終わらない")
        }
    }

    /// 上流が設定済みのブランチで Push すると、bare リポジトリにコミットが届き、追跡ブランチも進む。
    func testPushSendsCommitToBareOrigin() throws {
        let bare = try makeBareOrigin()
        try git(["push", "-u", "origin", "main"])
        let head = try commitPayment()
        XCTAssertNotEqual(try gitLine(["--git-dir", bare.path, "rev-parse", "main"]), head, "事前準備: まだ送っていない")

        let app = launch(action: "push")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Push — sample-shop")

        // 送る予定として、出ていくコミットが 1 件と出る。
        waitForText(anyElement("operation-plan-outgoing", in: window), equals: "出ていく 1 件")
        runAndWaitForSuccess(window)

        XCTAssertEqual(try gitLine(["--git-dir", bare.path, "rev-parse", "main"]), head, "bare 側にコミットが届いていない")
        XCTAssertEqual(try gitLine(["--git-dir", bare.path, "log", "-1", "--format=%s", "main"]), "Add payment")
        XCTAssertEqual(try gitLine(["rev-parse", "origin/main"]), head, "追跡ブランチが進んでいない")
    }

    /// 上流の無いブランチは「上流ブランチとして設定する」を入れて Push すると、bare 側にブランチができ、上流も設定される。
    func testPushWithSetUpstreamCreatesRemoteBranch() throws {
        let bare = try makeBareOrigin()
        let head = try commitPayment()
        XCTAssertFalse(gitSucceeds(["--git-dir", bare.path, "rev-parse", "--verify", "-q", "refs/heads/main"]), "事前準備: bare は空")

        let app = launch(action: "push")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Push — sample-shop")

        let setUpstream = window.checkBoxes["push-set-upstream"]
        XCTAssertTrue(setUpstream.waitForExistence(timeout: 15))
        setUpstream.click()
        runAndWaitForSuccess(window)

        XCTAssertEqual(try gitLine(["--git-dir", bare.path, "rev-parse", "refs/heads/main"]), head, "bare 側にブランチができていない")
        XCTAssertEqual(try gitLine(["config", "branch.main.remote"]), "origin", "上流が設定されていない")
        XCTAssertEqual(try gitLine(["config", "branch.main.merge"]), "refs/heads/main")
    }
}
