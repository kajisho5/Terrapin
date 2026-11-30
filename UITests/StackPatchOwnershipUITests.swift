import XCTest

// MARK: - Rebase で上に積んだブランチも動かす（--update-refs。Issue #85）

/// Rebase の画面の「この上に作ったブランチも動かす」を実際に操作して確かめるテスト。名前はすべて架空。
final class RebaseUpdateRefsUITests: TerrapinUITestCase {
    /// main（README を v2 にしたコミットを 1 つ足す）と、その手前から積んだ feature/payment（2 コミット）、
    /// さらにその上の feature/payment-ui（1 コミット。現在のブランチ）を作る。
    /// - Returns: main の先端、feature/payment の先端、載せ替える 3 つのコミット（古い順）。
    private func makeStackedBranches() throws -> (main: String, payment: String, commits: [String]) {
        try git(["checkout", "-b", "feature/payment"])
        let model = try commitFile("struct Payment {}\n", to: "Payment.swift", message: "Add payment model")
        let form = try commitFile("struct PaymentForm {}\n", to: "PaymentForm.swift", message: "Add payment form")
        try git(["checkout", "-b", "feature/payment-ui"])
        let view = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment view")
        try git(["checkout", "main"])
        let mainHead = try commitFile("v2\n", to: "README.md", message: "Update readme on main")
        try git(["checkout", "feature/payment-ui"])
        return (mainHead, form, [model, form, view])
    }

    /// Rebase 画面を開き、載せ替え先に main を入れて対象を読み込む。
    private func openRebaseOntoMainBranch(expecting hashes: [String]) -> (app: XCUIApplication, window: XCUIElement) {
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

    private func pressRebaseAndConfirm(_ app: XCUIApplication, window: XCUIElement) {
        let run = window.buttons["rebase-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()
        pressAlertButton(app, title: "Rebase", excluding: "rebase-run")
    }

    /// 選択肢を入れると、動くブランチの名前が出て、Rebase のあと積んだブランチも main の上に載る。
    func testUpdateRefsMovesTheStackedBranch() throws {
        let (mainHead, oldPayment, commits) = try makeStackedBranches()
        let (app, window) = openRebaseOntoMainBranch(expecting: commits)
        defer { app.terminate() }

        let toggle = window.checkBoxes["rebase-update-refs"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "「この上に作ったブランチも動かす」が見つからない")
        waitUntilEnabled(toggle)
        // 入れる前は、範囲を指しているブランチを「動かしません」として出す。
        waitForText(identifier: "rebase-update-refs-branches", containing: "feature/payment", in: window)
        toggle.click()
        waitForText(identifier: "rebase-update-refs-branches", containing: "一緒に動かすブランチ", in: window)
        waitForText(identifier: "rebase-update-refs-branches", containing: "feature/payment", in: window)
        XCTAssertFalse(anyElement("rebase-update-refs-unavailable", in: window).exists, "使える git なのに理由が出ている")

        pressRebaseAndConfirm(app, window: window)
        waitUntil("現在のブランチが main の上に載る") {
            (try? self.gitLine(["merge-base", "HEAD", "main"])) == mainHead
                && (try? self.gitLine(["rev-list", "--count", "main..HEAD"])) == "3"
        }
        waitUntil("積んだブランチも動く") { (try? self.gitLine(["rev-parse", "feature/payment"])) != oldPayment }
        XCTAssertEqual(try gitLine(["rev-parse", "feature/payment"]), try gitLine(["rev-parse", "HEAD~1"]), "載せ替えた後のコミットを指す")
        XCTAssertEqual(try gitLine(["merge-base", "feature/payment", "main"]), mainHead)
        XCTAssertEqual(try subjects("main..feature/payment"), ["Add payment form", "Add payment model"])
        XCTAssertEqual(try currentBranch(), "feature/payment-ui")
    }

    /// 選択肢を入れなければ、積んだブランチは元のコミットのまま（今までどおり）。
    func testStackedBranchStaysWithoutUpdateRefs() throws {
        let (mainHead, oldPayment, commits) = try makeStackedBranches()
        let (app, window) = openRebaseOntoMainBranch(expecting: commits)
        defer { app.terminate() }

        let toggle = window.checkBoxes["rebase-update-refs"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        waitForText(identifier: "rebase-update-refs-branches", containing: "動かしません", in: window)

        pressRebaseAndConfirm(app, window: window)
        waitUntil("現在のブランチが main の上に載る") {
            (try? self.gitLine(["merge-base", "HEAD", "main"])) == mainHead
                && (try? self.gitLine(["rev-list", "--count", "main..HEAD"])) == "3"
        }
        XCTAssertEqual(try gitLine(["rev-parse", "feature/payment"]), oldPayment, "積んだブランチは動かない")
    }
}

// MARK: - クリップボードのパッチ・Stash をパッチとして保存（Issue #83）

/// 「パッチの適用」画面の「クリップボードから」と、Stash 一覧の「パッチとして保存」を実際に操作して確かめるテスト。
final class ClipboardAndStashPatchUITests: TerrapinUITestCase {
    /// クリップボードに文字を入れる（テストの実行役から。アプリはそれを読む）。
    private func setClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// README.md を v2 にする差分（`git diff` の出力）を返す。作業ツリーは元に戻す。
    private func makeReadmeDiff() throws -> String {
        try write("v2\n", to: "README.md")
        let diff = try git(["diff"])
        try git(["checkout", "--", "README.md"])
        XCTAssertEqual(try read("README.md"), "v1\n", "事前準備: README.md が元に戻っていること")
        XCTAssertTrue(diff.contains("diff --git"), "事前準備: 差分ができていない")
        return diff
    }

    /// コピーした差分（最後の改行が落ち、前後に説明が付いたもの）を「クリップボードから」で受け取り、「適用」で作業ツリーに反映できる。
    func testApplyPatchFromClipboard() throws {
        let diff = try makeReadmeDiff()
        let head = try gitLine(["rev-parse", "HEAD"])
        setClipboard("この差分を当ててください:\n" + diff.trimmingCharacters(in: .newlines))

        let app = launch(action: "apply-patch")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Apply Patch — sample-shop")

        let fromClipboard = window.buttons["apply-patch-clipboard"]
        XCTAssertTrue(fromClipboard.waitForExistence(timeout: 15), "「クリップボードから」が見つからない")
        waitUntilEnabled(fromClipboard)
        fromClipboard.click()
        XCTAssertTrue(anyElement("apply-patch-check-ok", in: window).waitForExistence(timeout: 30), "当てられるという確認が出ない")
        waitForText(identifier: "apply-patch-file", containing: "クリップボードのパッチ", in: window)

        let apply = window.buttons["apply-patch-apply"]
        waitUntilEnabled(apply)
        apply.click()
        XCTAssertTrue(anyElement("apply-patch-applied", in: window).waitForExistence(timeout: 30), "適用の結果が出ない")

        XCTAssertEqual(try read("README.md"), "v2\n")
        XCTAssertEqual(try statusLines(), [" M README.md"], "作業ツリーにだけ反映されること")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), head, "コミットは作られないこと")
    }

    /// クリップボードの中身がパッチでなければ、理由が出て何も変わらない。
    func testClipboardWithoutPatchShowsReasonAndChangesNothing() throws {
        setClipboard("https://example.com/sample-shop.git")
        let app = launch(action: "apply-patch")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Apply Patch — sample-shop")

        let fromClipboard = window.buttons["apply-patch-clipboard"]
        XCTAssertTrue(fromClipboard.waitForExistence(timeout: 15))
        waitUntilEnabled(fromClipboard)
        fromClipboard.click()
        waitUntil("読めない理由が出る") {
            self.combinedText(identifier: "apply-patch-error", in: window).contains("パッチ")
        }
        XCTAssertFalse(anyElement("apply-patch-check-ok", in: window).exists)
        let apply = window.buttons["apply-patch-apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        XCTAssertFalse(apply.isEnabled, "パッチが無いので適用できないこと")
        XCTAssertEqual(try statusLines(), [])
    }

    /// Stash 一覧の「パッチとして保存」で、未追跡のファイルも含むパッチができ、Stash は一覧に残る。
    /// できたパッチは、きれいな作業ツリーに当てられる。
    func testSaveStashAsPatchKeepsTheStashAndIncludesUntrackedFiles() throws {
        try write("v2\n", to: "README.md")
        try write("struct CartView {}\n", to: "CartView.swift")
        try git(["stash", "push", "--include-untracked", "-m", "wip cart"])
        XCTAssertEqual(try statusLines(), [], "事前準備: stash したあとは変更が無いこと")
        let saved = try makeSiblingFolder("exported").appendingPathComponent("stash-0.patch")

        let app = launchAnsweringPanels(action: "stash-pop", panelAnswers: [saved.path])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Stash — sample-shop")

        let save = window.buttons["stash-list-save-patch"]
        XCTAssertTrue(save.waitForExistence(timeout: 30), "「パッチとして保存」が見つからない")
        waitUntilEnabled(save)
        save.click()
        waitForText(identifier: "stash-list-notice", containing: "stash-0.patch", in: window)

        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path), "パッチのファイルができていない")
        let patch = try String(contentsOf: saved, encoding: .utf8)
        XCTAssertTrue(patch.contains("diff --git a/README.md b/README.md"), "変更が入っていない")
        XCTAssertTrue(patch.contains("diff --git a/CartView.swift b/CartView.swift"), "未追跡のファイルが入っていない")
        XCTAssertEqual(try git(["stash", "list", "--format=%gs"]).split(separator: "\n").count, 1, "Stash は一覧に残ること")
        XCTAssertEqual(try statusLines(), [], "作業ツリーは変わらないこと")

        try git(["apply", "--check", saved.path])
        try git(["apply", saved.path])
        XCTAssertEqual(try read("README.md"), "v2\n")
        XCTAssertEqual(try read("CartView.swift"), "struct CartView {}\n")
    }
}

// MARK: - フォルダの持ち主が違うときの案内（safe.directory。Issue #80）

/// git に「持ち主が違う」ものとして扱わせて（`GIT_TEST_ASSUME_DIFFERENT_OWNER=1`。git の公式のテストと同じ方法）、
/// エラーの案内と、確認つきで `safe.directory` に足す流れを確かめるテスト。利用者の設定（global）は一時ファイルに向ける。
final class SafeDirectoryUITests: TerrapinUITestCase {
    private var globalConfig: URL { base.appendingPathComponent("global-config") }

    /// 持ち主が違うものとして扱わせる環境（アプリに渡す）。
    private func strangerEnvironment() throws -> [String: String] {
        try "".write(to: globalConfig, atomically: true, encoding: .utf8)
        return ["GIT_TEST_ASSUME_DIFFERENT_OWNER": "1", "GIT_CONFIG_GLOBAL": globalConfig.path]
    }

    private func globalConfigText() -> String {
        (try? String(contentsOf: globalConfig, encoding: .utf8)) ?? ""
    }

    /// 一時の設定ファイルに書かれた `safe.directory` の値。
    private func safeDirectories() throws -> [String] {
        guard gitSucceeds(["config", "--file", globalConfig.path, "--get-all", "safe.directory"]) else { return [] }
        return try git(["config", "--file", globalConfig.path, "--get-all", "safe.directory"])
            .split(separator: "\n").map(String.init)
    }

    /// 画面の読み込みが断られると、git の文面に続けて、理由と直し方（このフォルダだけを足すコマンド）が出る。
    func testRefusedRepositoryShowsReasonAndCommandInErrorBox() throws {
        let app = launch(action: "rebase", extraEnvironment: try strangerEnvironment())
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Rebase — sample-shop")

        waitUntil("持ち主が違うという案内が出る") {
            self.combinedText(identifier: "rebase-error", in: window).contains("git が操作を断りました（safe.directory）")
        }
        let text = combinedText(identifier: "rebase-error", in: window)
        XCTAssertTrue(text.contains("git config --global --add safe.directory"), "足すコマンドが出ていない: \(text)")
        XCTAssertTrue(text.contains("sample-shop"), "足すフォルダの名前が出ていない: \(text)")
        XCTAssertFalse(text.contains("safe.directory '*'") || text.contains("safe.directory *"), "すべてを許す値を勧めている: \(text)")
        XCTAssertEqual(globalConfigText(), "", "案内を出すだけで、設定は書き換えない")
    }

    /// 「Trust This Folder」は確認を出し、「信頼して足す」を押したときだけ、そのリポジトリの最上位 1 つを足す。
    func testTrustFolderAddsOnlyThisRepositoryAfterConfirmation() throws {
        let topLevel = try gitLine(["rev-parse", "--show-toplevel"])
        let app = launch(action: "safe-directory", extraEnvironment: try strangerEnvironment())
        defer { app.terminate() }

        pressAlertButton(app, title: "信頼して足す")
        waitUntil("safe.directory に足される") { (try? self.safeDirectories()) == [topLevel] }
        XCTAssertFalse(globalConfigText().contains("*"), "すべてを許す値は書かない")
        // 足したあとの知らせを閉じる。
        pressAlertButton(app, title: "OK")
    }

    /// 確認で「キャンセル」を押すと、何も書かない。
    func testTrustFolderCancelWritesNothing() throws {
        let app = launch(action: "safe-directory", extraEnvironment: try strangerEnvironment())
        defer { app.terminate() }

        let trust = app.buttons["信頼して足す"].firstMatch
        XCTAssertTrue(trust.waitForExistence(timeout: 30), "確認のダイアログが出ない")
        pressAlertButton(app, title: "キャンセル")
        waitUntilGone(trust)
        XCTAssertEqual(globalConfigText(), "", "キャンセルしたので、設定は書き換えない")
    }

    /// 断られていないフォルダでは、足す確認を出さず、その旨だけを知らせる。
    func testTrustFolderOnOrdinaryRepositoryOffersNothingToAdd() throws {
        try "".write(to: globalConfig, atomically: true, encoding: .utf8)
        let app = launch(action: "safe-directory", extraEnvironment: ["GIT_CONFIG_GLOBAL": globalConfig.path])
        defer { app.terminate() }

        let ok = app.buttons["OK"].firstMatch
        XCTAssertTrue(ok.waitForExistence(timeout: 30), "知らせのダイアログが出ない")
        XCTAssertFalse(app.buttons["信頼して足す"].exists, "断られていないのに、足す確認が出ている")
        ok.click()
        XCTAssertEqual(globalConfigText(), "")
    }
}
