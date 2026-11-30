import AppKit
import XCTest

/// 履歴画面（ショートカットメニューの「Log」）の絞り込み・ショートカットメニューの操作・統計を実際に操作して確かめるテスト。名前はすべて架空。
final class LogWindowUITests: TerrapinUITestCase {
    /// 履歴の中のコミット（ハッシュ）。
    private struct History {
        let first: String
        let payment: String
        let readme: String
        let merge: String
    }

    /// main に、別の作者（Kana Sample）が feature/payment で作ったコミットをマージした履歴を作る。
    /// 現在のブランチ（main）の履歴は 4 件: first・Add payment（Kana Sample）・Update readme・Merge（マージコミット）。
    /// Test User のコミットは 3 件、Kana Sample は 1 件。
    private func makeHistory() throws -> History {
        let first = try gitLine(["rev-parse", "HEAD"])
        try git(["checkout", "-b", "feature/payment"])
        try write("struct PaymentView {}\n", to: "PaymentView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add payment", "--author", "Kana Sample <kana@example.com>"])
        let payment = try gitLine(["rev-parse", "HEAD"])
        try git(["checkout", "main"])
        try write("v2\n", to: "README.md")
        try git(["commit", "-am", "Update readme"])
        let readme = try gitLine(["rev-parse", "HEAD"])
        try git(["merge", "--no-ff", "-m", "Merge feature/payment", "feature/payment"])
        let merge = try gitLine(["rev-parse", "HEAD"])
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%an", payment]), "Kana Sample", "事前準備: 作者が違う")
        XCTAssertEqual(try gitLine(["rev-parse", "\(merge)^2"]), payment, "事前準備: マージコミットになっていない")
        return History(first: first, payment: payment, readme: readme, merge: merge)
    }

    /// 履歴画面を開き、4 件の行がすべて出るまで待つ。
    private func openLog(_ history: History) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "log")
        let window = waitForWindow(app, title: "Log — sample-shop")
        for hash in [history.merge, history.readme, history.payment, history.first] {
            XCTAssertTrue(row(hash, in: window).waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) の行が出ない")
        }
        return (app, window)
    }

    /// 履歴の 1 行（識別子 `log-row-<ハッシュ>`）。
    private func row(_ hash: String, in window: XCUIElement) -> XCUIElement {
        anyElement("log-row-\(hash)", in: window)
    }

    // MARK: - 絞り込み

    /// 「マージを隠す」でマージコミットの行だけが消え、外すと戻る。作者で絞ると、その作者のコミットだけが残る。
    func testFilterHidesMergesAndNarrowsByAuthor() throws {
        let history = try makeHistory()
        let (app, window) = openLog(history)
        defer { app.terminate() }

        let toggle = window.buttons["log-filter-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.click()

        // マージを隠す: 4 件 → 3 件（マージコミットだけ消える）。
        let hideMerges = window.checkBoxes["log-filter-hide-merges"]
        XCTAssertTrue(hideMerges.waitForExistence(timeout: 10), "絞り込みの帯に「マージを隠す」が出ない")
        hideMerges.click()
        waitUntilGone(row(history.merge, in: window))
        for hash in [history.readme, history.payment, history.first] {
            XCTAssertTrue(row(hash, in: window).waitForExistence(timeout: 15), "マージ以外のコミット \(hash.prefix(7)) まで消えた")
        }

        // 外すと 4 件に戻る。
        hideMerges.click()
        XCTAssertTrue(row(history.merge, in: window).waitForExistence(timeout: 30), "「マージを隠す」を外してもマージコミットが戻らない")

        // 作者で絞る: 4 件 → 1 件（Kana Sample のコミットだけ）。
        typeText("Kana", into: window.textFields["log-filter-author"])
        waitUntilGone(row(history.first, in: window))
        XCTAssertTrue(row(history.payment, in: window).waitForExistence(timeout: 15), "Kana Sample のコミットが残っていない")
        XCTAssertFalse(row(history.readme, in: window).exists, "ほかの作者のコミットが残っている")
        XCTAssertFalse(row(history.merge, in: window).exists, "ほかの作者のコミットが残っている")

        // 「条件をクリア」で 4 件に戻る。
        let clear = window.buttons["log-filter-clear"]
        waitUntilEnabled(clear)
        clear.click()
        XCTAssertTrue(row(history.first, in: window).waitForExistence(timeout: 30), "条件をクリアしても行が戻らない")
        XCTAssertTrue(row(history.merge, in: window).exists)
    }

    // MARK: - ショートカットメニュー

    /// 古いコミット（first）のショートカットメニューから「このコミットにタグを作成...」で軽量タグを作ると、そのコミットを指すタグができる。
    func testCreateTagFromContextMenu() throws {
        let history = try makeHistory()
        let (app, window) = openLog(history)
        defer { app.terminate() }

        chooseContextMenu(app, on: row(history.first, in: window), item: "このコミットにタグを作成...")

        let tagWindow = waitForWindow(app, title: "Create Tag — sample-shop")
        let createButton = tagWindow.buttons["create-tag-button"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        typeText("v0.1.0", into: tagWindow.textFields["create-tag-name"])
        // 既定は注釈つき（メッセージが空なので押せない）。チェックを外して軽量タグにする。
        let annotated = tagWindow.checkBoxes["create-tag-annotated"]
        XCTAssertTrue(annotated.waitForExistence(timeout: 10))
        annotated.click()
        waitUntilEnabled(createButton)
        createButton.click()
        waitUntilGone(tagWindow)

        XCTAssertEqual(try gitLine(["tag", "--list"]), "v0.1.0")
        XCTAssertEqual(try gitLine(["rev-parse", "refs/tags/v0.1.0^{commit}"]), history.first, "ショートカットメニューを開いたコミットを指していない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), history.merge, "HEAD は動かないこと")
    }

    /// ショートカットメニューの「ハッシュをコピー」で、そのコミットの完全なハッシュがクリップボードに入る。
    func testCopyHashFromContextMenu() throws {
        let history = try makeHistory()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("placeholder", forType: .string)

        let (app, window) = openLog(history)
        defer { app.terminate() }

        chooseContextMenu(app, on: row(history.readme, in: window), item: "ハッシュをコピー")

        waitUntil("クリップボードにハッシュが入る") {
            NSPasteboard.general.string(forType: .string) == history.readme
        }
        // コピーしただけなので、リポジトリは変わらない。
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), history.merge)
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: - 統計

    /// 統計のボタンでシートが開き、作者ごとの行（Test User 3 件、Kana Sample 1 件）が出る。
    func testStatisticsSheetListsAuthors() throws {
        let history = try makeHistory()
        let (app, window) = openLog(history)
        defer { app.terminate() }

        let statsButton = window.buttons["log-stats-button"]
        XCTAssertTrue(statsButton.waitForExistence(timeout: 10))
        statsButton.click()

        // シートの中は、アプリ全体から識別子で探す（シートがウィンドウの子として見えるかは環境によるため）。
        let testUser = anyElement("log-stats-author-Test User", in: app)
        let kana = anyElement("log-stats-author-Kana Sample", in: app)
        XCTAssertTrue(testUser.waitForExistence(timeout: 30), "統計に Test User の行が出ない")
        XCTAssertTrue(kana.waitForExistence(timeout: 10), "統計に Kana Sample の行が出ない")
        XCTAssertTrue(testUser.staticTexts["3"].waitForExistence(timeout: 10), "Test User の件数が 3 になっていない")
        XCTAssertTrue(kana.staticTexts["1"].waitForExistence(timeout: 10), "Kana Sample の件数が 1 になっていない")

        // 閉じるとシートが消える。
        let close = anyElement("log-stats-close", in: app)
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.click()
        waitUntilGone(testUser)
    }
}
