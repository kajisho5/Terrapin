import AppKit
import XCTest

/// 差分・マージエディタ・履歴・リビジョングラフに足した機能（Issue #8・#31・#44・#50〜#53）を、実際に操作して確かめるテスト。
/// 名前はすべて架空。
final class ViewerExtrasUITests: TerrapinUITestCase {
    // MARK: - 共通

    /// 履歴の 1 行（識別子 `log-row-<ハッシュ>`）。
    private func historyRow(_ hash: String, in window: XCUIElement) -> XCUIElement {
        anyElement("log-row-\(hash)", in: window)
    }

    /// 履歴画面を開き、`hashes` の行がすべて出るまで待つ。
    /// - Parameter keepingPreferences: true なら、前の起動で保存した設定を空にせずに開く（開き直しても残ることを確かめるため）。
    private func openHistory(
        expecting hashes: [String], keepingPreferences: Bool = false
    ) -> (app: XCUIApplication, window: XCUIElement) {
        let app = keepingPreferences
            ? launch(action: "log", extraEnvironment: ["TERRAPIN_UITEST_KEEP_PREFERENCES": "1"])
            : launch(action: "log")
        let window = waitForWindow(app, title: "Log — sample-shop")
        for hash in hashes {
            XCTAssertTrue(historyRow(hash, in: window).waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) の行が出ない")
        }
        return (app, window)
    }

    /// メニュー型の切り替え（Picker や Menu）を開いて項目を選ぶ。
    private func chooseFromMenu(_ identifier: String, item title: String, in window: XCUIElement, app: XCUIApplication) {
        let control = anyElement(identifier, in: window)
        XCTAssertTrue(control.waitForExistence(timeout: 10), "\(identifier) が見つからない")
        control.click()
        let item = app.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "\(identifier) のメニューに「\(title)」が出ない")
        item.click()
    }

    // MARK: - 差分（#50）

    /// 「空白を表示」で空白が「·」になる。コピーした差分の文字は元の空白のまま（印は入らない）。
    func testDiffShowsWhitespaceMarksButCopiesPlainText() throws {
        try write("let total = 1\n", to: "Total.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add total"])
        try write("let  total = 2\n", to: "Total.swift")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("placeholder", forType: .string)

        let app = launch(action: "diff", selectedFiles: ["Total.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Diff — sample-shop")

        let line = anyElement("diff-line-new-1", in: window)
        XCTAssertTrue(line.waitForExistence(timeout: 30), "変更後の 1 行目が出ない")
        XCTAssertTrue(shownText(line).contains("let  total = 2"), "表示が違う: \(shownText(line))")
        XCTAssertFalse(shownText(line).contains("·"), "切り替える前から印が出ている")

        let toggle = window.checkBoxes["diff-show-whitespace"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "「空白を表示」が見つからない")
        toggle.click()
        waitForText(identifier: "diff-line-new-1", containing: "let··total·=·2", in: window)

        let copy = window.buttons["diff-copy"]
        waitUntilEnabled(copy)
        copy.click()
        waitUntil("クリップボードに差分が入る") {
            (NSPasteboard.general.string(forType: .string) ?? "").contains("+let  total = 2\n")
        }
        let copied = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(copied.hasPrefix("diff --git a/Total.swift b/Total.swift\n"), "unified の形でない: \(copied)")
        XCTAssertTrue(copied.contains("-let total = 1\n"))
        XCTAssertFalse(copied.contains("·"), "コピーした文字に表示の印が入ってはいけない")
        XCTAssertEqual(try read("Total.swift"), "let  total = 2\n", "画面の操作でファイルは変わらない")
    }

    /// 改行コードを CRLF から LF に変えただけのファイルは、「改行コードの違いを無視」で変更なしになる。
    func testDiffIgnoreCRAtEndOfLine() throws {
        try write("cake\r\ntart\r\n", to: "Menu.txt")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add menu"])
        try write("cake\ntart\n", to: "Menu.txt")
        XCTAssertEqual(try statusLines(), [" M Menu.txt"], "事前準備: 改行コードだけを変えた")

        let app = launch(action: "diff", selectedFiles: ["Menu.txt"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Diff — sample-shop")
        XCTAssertTrue(anyElement("diff-content", in: window).waitForExistence(timeout: 30), "既定では改行コードの違いも差分になる")

        var picker = window.popUpButtons["diff-whitespace-picker"].firstMatch
        if !picker.waitForExistence(timeout: 10) { picker = anyElement("diff-whitespace-picker", in: window) }
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "空白の扱いの切り替えが見つからない")
        picker.click()
        let item = app.menuItems["改行コードの違いを無視（--ignore-cr-at-eol）"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "空白の扱いに「改行コードの違いを無視」が無い")
        item.click()

        waitForText(identifier: "diff-placeholder", containing: "表示する変更はありません", in: window)
        XCTAssertFalse(anyElement("diff-content", in: window).exists, "改行コードだけの変更が差分として残っている")
    }

    /// サブモジュールの記録を進めると、テキストの差分ではなく「サブモジュール: 旧 → 新」と間のコミットの数が出る。
    func testDiffShowsSubmoduleRange() throws {
        let library = siblingURL("payment-lib")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try git(["-C", library.path, "init", "-b", "main"])
        var hashes: [String] = []
        for (index, text) in ["struct Money {}\n", "struct Money { let yen: Int }\n", "struct Money { let yen: Int; let tax: Int }\n"].enumerated() {
            try text.write(to: library.appendingPathComponent("Money.swift"), atomically: true, encoding: .utf8)
            try git(["-C", library.path, "add", "-A"])
            try git(["-C", library.path, "commit", "-m", "Money \(index + 1)"])
            hashes.append(try gitLine(["-C", library.path, "rev-parse", "HEAD"]))
        }
        try git(["-c", "protocol.file.allow=always", "submodule", "add", library.path, "libs/payment"])
        try git(["-C", "libs/payment", "checkout", "-q", hashes[0]])
        try git(["add", "-A"])
        try git(["commit", "-m", "Add payment library"])
        try git(["-C", "libs/payment", "checkout", "-q", hashes[2]])
        XCTAssertEqual(try statusLines(), [" M libs/payment"], "事前準備: サブモジュールの記録だけが変わった")

        let app = launch(action: "diff", selectedFiles: ["libs/payment"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Diff — sample-shop")

        waitForText(
            identifier: "diff-submodule-summary",
            containing: "サブモジュール libs/payment: \(hashes[0].prefix(8)) → \(hashes[2].prefix(8))", in: window
        )
        waitForText(identifier: "diff-submodule-count", containing: "間のコミット 2 件", in: window)
        XCTAssertFalse(anyElement("diff-content", in: window).exists, "テキストの差分は出さない")
    }

    // MARK: - マージエディタ（#51）

    /// 「共通の元（base）を表示」で 4 面になり、共通の元の面に分かれる前の行が出る。
    func testMergeEditorShowsBasePane() throws {
        try write("header\nv1\nfooter\n", to: "README.md")
        try git(["commit", "-am", "Add header and footer"])
        try git(["checkout", "-b", "feature/payment"])
        try write("header\npayment side\nfooter\n", to: "README.md")
        try git(["commit", "-am", "Change readme on payment"])
        try git(["checkout", "main"])
        try write("header\nmain side\nfooter\n", to: "README.md")
        try git(["commit", "-am", "Change readme on main"])
        XCTAssertFalse(gitSucceeds(["merge", "feature/payment"]), "事前準備: マージが競合で止まること")

        let app = launch(action: "conflicts")
        defer { app.terminate() }
        let conflicts = waitForWindow(app, title: "進行中の操作 — sample-shop")
        let openButton = conflicts.buttons["conflicts-merge-editor"]
        XCTAssertTrue(openButton.waitForExistence(timeout: 30))
        waitUntilEnabled(openButton)
        openButton.click()
        let editor = waitForWindow(app, title: "競合の解決 — README.md")
        waitForText(identifier: "merge-editor-unresolved-count", containing: "未解決 1 / 1 件", in: editor)

        let baseLine = anyElement("merge-editor-base-line-2", in: editor)
        XCTAssertFalse(baseLine.exists, "切り替える前は共通の元の面を出さない")
        let toggle = editor.checkBoxes["merge-editor-show-base"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "「共通の元（base）を表示」が見つからない")
        toggle.click()
        waitForText(identifier: "merge-editor-base-line-2", containing: "v1", in: editor)
        XCTAssertTrue(shownText(anyElement("merge-editor-base-line-1", in: editor)).contains("header"))

        // 戻すと 3 面に戻る。表示の切り替えだけなので、競合はそのまま。
        toggle.click()
        waitUntilGone(baseLine)
        XCTAssertEqual(try git(["diff", "--name-only", "--diff-filter=U"]), "README.md\n")
    }

    // MARK: - 履歴（#52・#53）

    /// 「拡張正規表現」にすると `cart|payment` でどちらかに当たるコミットが出る。「文字どおり」に戻すと何も当たらない。
    func testHistoryRegexSearch() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        let cart = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Add cart")
        let payment = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "add payment")
        let readme = try commitFile("v2\n", to: "README.md", message: "Update readme")
        let (app, window) = openHistory(expecting: [readme, payment, cart, first])
        defer { app.terminate() }

        chooseFromMenu("log-search-matching", item: "拡張正規表現（-E）", in: window, app: app)
        typeText("cart|payment", into: window.textFields["log-search"])
        waitUntilGone(historyRow(readme, in: window))
        XCTAssertTrue(historyRow(cart, in: window).waitForExistence(timeout: 15), "Add cart が出ない")
        XCTAssertTrue(historyRow(payment, in: window).exists, "add payment が出ない")
        XCTAssertFalse(historyRow(first, in: window).exists)

        // 文字どおりに探すと「cart|payment」という文字を含むコミットは無い。
        chooseFromMenu("log-search-matching", item: "文字どおり（-F）", in: window, app: app)
        waitUntilGone(historyRow(cart, in: window))
        XCTAssertFalse(historyRow(payment, in: window).exists)
    }

    /// 検索の対象を「増減した文字（-S）」にすると、その文字の数が変わったコミットだけが出て、行を動かしただけのコミットは出ない。
    /// 「変更行の正規表現（-G）」に切り替えると、行を動かしたコミットも出る（#77）。
    func testHistoryContentSearch() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        let add = try commitFile("func applyCoupon() {}\nlet total = 0\n", to: "Cart.swift", message: "Add coupon")
        let move = try commitFile("let total = 0\nfunc applyCoupon() {}\n", to: "Cart.swift", message: "Move coupon")
        let readme = try commitFile("v2\n", to: "README.md", message: "Update readme")
        let (app, window) = openHistory(expecting: [readme, move, add, first])
        defer { app.terminate() }

        chooseFromMenu("log-search-field", item: "増減した文字（-S）", in: window, app: app)
        typeText("applyCoupon", into: window.textFields["log-search"])
        waitUntilGone(historyRow(readme, in: window))
        XCTAssertTrue(historyRow(add, in: window).waitForExistence(timeout: 30), "applyCoupon を足したコミットが出ない")
        XCTAssertFalse(historyRow(move, in: window).exists, "-S で、行を動かしただけのコミットが出た")
        XCTAssertFalse(historyRow(first, in: window).exists)

        chooseFromMenu("log-search-field", item: "変更行の正規表現（-G）", in: window, app: app)
        XCTAssertTrue(historyRow(move, in: window).waitForExistence(timeout: 30), "-G で、行を動かしたコミットが出ない")
        XCTAssertTrue(historyRow(add, in: window).exists)
        XCTAssertFalse(historyRow(readme, in: window).exists)
    }

    /// origin が GitHub の形なら、履歴の行のショートカットメニューでコミットのページの、変更ファイルのショートカットメニューで
    /// そのコミットでのファイルのページのリンクをコピーできる（#79）。Terrapin は通信せず、URL を組み立てるだけ。
    func testHistoryCopiesRemoteLinksForCommitAndFile() throws {
        // 架空のリモート。登録するだけで、通信はしない。資格情報はリンクに入らない。
        try git(["remote", "add", "origin", "https://kana:secret@github.com/example/sample-shop.git"])
        let cart = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Add cart")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("placeholder", forType: .string)

        let (app, window) = openHistory(expecting: [cart])
        defer { app.terminate() }

        chooseContextMenu(app, on: historyRow(cart, in: window), item: "リモートのリンクをコピー")
        waitUntil("コミットのページのリンクが入る") {
            NSPasteboard.general.string(forType: .string) == "https://github.com/example/sample-shop/commit/\(cart)"
        }

        // 先頭のコミット（Add cart）が選ばれていて、変更ファイルに CartView.swift が出る。
        chooseContextMenu(app, on: anyElement("log-changed-file-CartView.swift", in: window), item: "ファイルのリンクをコピー")
        waitUntil("ファイルのページのリンクが入る") {
            NSPasteboard.general.string(forType: .string) == "https://github.com/example/sample-shop/blob/\(cart)/CartView.swift"
        }
        XCTAssertFalse((NSPasteboard.general.string(forType: .string) ?? "").contains("secret"), "資格情報がリンクに入った")
    }

    /// 1 ページ（200 件）より古いコミットに付けたタグを「参照へ移動」で選ぶと、そこまで読み進めて選ぶ。
    func testHistoryJumpToTagReadsOlderPages() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        try git(["tag", "v0.1.0", first])
        for index in 1...210 {
            try git(["commit", "--allow-empty", "-q", "-m", "Commit \(index)"])
        }
        let head = try gitLine(["rev-parse", "HEAD"])
        let (app, window) = openHistory(expecting: [head])
        defer { app.terminate() }
        XCTAssertFalse(historyRow(first, in: window).exists, "事前準備: 最初のページには最初のコミットが無い")

        chooseFromMenu("log-jump-menu", item: "v0.1.0", in: window, app: app)

        XCTAssertTrue(historyRow(first, in: window).waitForExistence(timeout: 60), "タグのコミットまで読み進めない")
        waitForText(identifier: "log-detail-message", containing: "first", in: window)
    }

    /// 「表示する列」で作者の列を隠すと見出しから消え、開き直しても隠れたまま。戻すと出る。
    /// bugtraq の設定が無いリポジトリでは、課題番号の列は出ない。
    func testHistoryColumnsToggleIsRemembered() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        var (app, window) = openHistory(expecting: [first])
        XCTAssertTrue(anyElement("log-column-author", in: window).waitForExistence(timeout: 10), "作者の列が出ていない")
        XCTAssertFalse(anyElement("log-column-issue", in: window).exists, "bugtraq の設定が無いのに課題番号の列が出ている")

        chooseFromMenu("log-columns-menu", item: "作者の列", in: window, app: app)
        waitUntilGone(anyElement("log-column-author", in: window))
        XCTAssertTrue(anyElement("log-column-hash", in: window).exists, "ほかの列まで消えた")
        app.terminate()

        (app, window) = openHistory(expecting: [first], keepingPreferences: true)
        XCTAssertTrue(anyElement("log-column-date", in: window).waitForExistence(timeout: 10))
        XCTAssertFalse(anyElement("log-column-author", in: window).exists, "隠した列の設定が残っていない")

        // 元に戻せることも確かめる（設定はテスト専用の保存先にあり、次の起動で空になる）。
        chooseFromMenu("log-columns-menu", item: "作者の列", in: window, app: app)
        XCTAssertTrue(anyElement("log-column-author", in: window).waitForExistence(timeout: 10), "作者の列が戻らない")
        app.terminate()
    }

    /// bugtraq の設定があるリポジトリでは課題番号の列が出て、メッセージの番号が入る。ショートカットメニューに「課題を開く」が出る。
    func testHistoryIssueColumn() throws {
        try git(["config", "bugtraq.url", "https://issues.example.com/%BUGID%"])
        try git(["config", "bugtraq.logregex", "#(\\d+)"])
        let fix = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Fix cart total #12")
        let (app, window) = openHistory(expecting: [fix])
        defer { app.terminate() }

        XCTAssertTrue(anyElement("log-column-issue", in: window).waitForExistence(timeout: 15), "課題番号の列が出ない")
        waitForText(identifier: "log-row-issue-\(fix)", containing: "12", in: window)

        // ブラウザは開かず、メニューに出ることだけを確かめる。
        let row = historyRow(fix, in: window)
        row.rightClick()
        XCTAssertTrue(app.menuItems["課題を開く（12）"].firstMatch.waitForExistence(timeout: 10), "ショートカットメニューに「課題を開く」が出ない")
        window.typeKey(.escape, modifierFlags: [])
    }

    /// 連続した 3 つのコミットを選んで「ここまでを 1 つにまとめる（Squash）」を選ぶと、Rebase の画面がその指定で開き、
    /// 実行すると 1 つのコミットになる。
    func testHistorySquashOpensRebaseWithChoices() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        let cart = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Add cart")
        let total = try commitFile("struct CartView { let total = 0 }\n", to: "CartView.swift", message: "Add total")
        let tax = try commitFile("struct CartView { let total = 0; let tax = 0 }\n", to: "CartView.swift", message: "Add tax")
        let (app, window) = openHistory(expecting: [tax, total, cart, first])
        defer { app.terminate() }

        historyRow(tax, in: window).click()
        chooseContextMenu(app, on: historyRow(cart, in: window), item: "比較の相手に選ぶ")
        chooseContextMenu(app, on: historyRow(tax, in: window), item: "このコミットからここまでを 1 つにまとめる（Squash）...")

        let rebase = waitForWindow(app, title: "Rebase — sample-shop")
        for (hash, choice) in [(cart, "Pick"), (total, "Squash"), (tax, "Squash")] {
            let popUp = anyElement("rebase-choice-\(hash)", in: rebase)
            XCTAssertTrue(popUp.waitForExistence(timeout: 30), "行 \(hash.prefix(7)) が出ない")
            waitUntil("行 \(hash.prefix(7)) が \(choice) になる") { self.shownText(popUp).contains(choice) }
        }

        let run = rebase.buttons["rebase-run"]
        waitUntilEnabled(run)
        run.click()
        pressAlertButton(app, title: "Rebase", excluding: "rebase-run")
        waitUntil("3 つのコミットが 1 つにまとまる") { ((try? self.subjects()) ?? []).count == 2 }
        XCTAssertEqual(try subjects().last, "first")
        XCTAssertEqual(try read("CartView.swift"), "struct CartView { let total = 0; let tax = 0 }\n")
        XCTAssertEqual(try currentBranch(), "main")
    }

    // MARK: - ファイルの履歴・比較・Switch（#31・#8）

    /// ファイルを 1 つ選んで Log を開くと、そのファイルを変えたコミットだけが出て、リネーム前のコミットまで辿る。
    func testFileHistoryFollowsRename() throws {
        let added = try commitFile("struct Cart {}\n", to: "Cart.swift", message: "Add cart")
        let readme = try commitFile("v2\n", to: "README.md", message: "Update readme")
        try git(["mv", "Cart.swift", "CartView.swift"])
        try git(["commit", "-m", "Rename cart"])
        let renamed = try gitLine(["rev-parse", "HEAD"])
        let polished = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Polish cart view")

        let app = launch(action: "log", selectedFiles: ["CartView.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Log — sample-shop/CartView.swift")
        for hash in [polished, renamed, added] {
            XCTAssertTrue(historyRow(hash, in: window).waitForExistence(timeout: 30), "コミット \(hash.prefix(7)) が出ない")
        }
        XCTAssertFalse(historyRow(readme, in: window).exists, "ほかのファイルだけを変えたコミットが出ている")
        XCTAssertFalse(historyRow(try gitLine(["rev-parse", "HEAD~4"]), in: window).exists, "最初のコミットは CartView.swift を変えていない")
    }

    /// 2 つのコミットを選んで「選んだ 2 つを比較」を選ぶと、古い側から新しい側への差分の画面が開く。
    func testCompareTwoSelectedCommits() throws {
        let cart = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Add cart")
        _ = try commitFile("v2\n", to: "README.md", message: "Update readme")
        let payment = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        let (app, window) = openHistory(expecting: [payment, cart])
        defer { app.terminate() }

        historyRow(payment, in: window).click()
        chooseContextMenu(app, on: historyRow(cart, in: window), item: "比較の相手に選ぶ")
        XCTAssertTrue(anyElement("log-row-marked", in: window).waitForExistence(timeout: 10), "比較の相手の印が出ない")
        chooseContextMenu(app, on: historyRow(payment, in: window), item: "選んだ 2 つを比較")

        let diff = waitForWindow(app, title: "Diff \(cart.prefix(8))..\(payment.prefix(8)) — sample-shop")
        XCTAssertTrue(diff.staticTexts["diff-file-README.md"].waitForExistence(timeout: 30), "間で変えた README.md が出ない")
        XCTAssertTrue(diff.staticTexts["diff-file-PaymentView.swift"].exists, "新しい側で足した PaymentView.swift が出ない")
        XCTAssertFalse(diff.staticTexts["diff-file-CartView.swift"].exists, "古い側で足したファイルは差分に入らない")
    }

    /// ショートカットメニューの「このコミットへ Switch...」で Switch の画面がそのコミットを入れて開き、Switch するとブランチから離れる。
    func testSwitchToCommitFromHistoryDetachesHead() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        let readme = try commitFile("v2\n", to: "README.md", message: "Update readme")
        let (app, window) = openHistory(expecting: [readme, first])
        defer { app.terminate() }

        chooseContextMenu(app, on: historyRow(first, in: window), item: "このコミットへ Switch...")
        let switchWindow = waitForWindow(app, title: "Switch / Checkout — sample-shop")
        let commitField = switchWindow.textFields["switch-commit"]
        XCTAssertTrue(commitField.waitForExistence(timeout: 10))
        XCTAssertEqual(commitField.value as? String, first, "選んだコミットが入っていない")
        let button = switchWindow.buttons["switch-button"]
        waitUntilEnabled(button)
        button.click()
        waitUntilGone(switchWindow)

        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), first)
        XCTAssertFalse(gitSucceeds(["symbolic-ref", "-q", "HEAD"]), "detached HEAD になっていない")
        XCTAssertEqual(try read("README.md"), "v1\n")
    }

    // MARK: - リビジョングラフ（#44）

    /// main と feature/payment が枝分かれした状態にする。節点の識別子に使う短いハッシュ（git の %h）を返す。
    private func makeGraphBranches() throws -> (payment: String, mainTip: String, mainTipFull: String) {
        try git(["checkout", "-b", "feature/payment"])
        _ = try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        try git(["checkout", "main"])
        let tip = try commitFile("struct CartView {}\n", to: "CartView.swift", message: "Add cart")
        return (
            try gitLine(["log", "-1", "--format=%h", "feature/payment"]), try gitLine(["log", "-1", "--format=%h", "main"]), tip
        )
    }

    /// 拡大・縮小のボタンで倍率の表示が段階ごとに変わり、端の段階ではそれ以上進めない。
    func testRevisionGraphZoomSteps() throws {
        _ = try makeGraphBranches()
        let app = launch(action: "revision-graph")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Revision Graph — sample-shop")

        let level = anyElement("revision-graph-zoom-level", in: window)
        waitForText(level, equals: "100%")
        let zoomIn = window.buttons["revision-graph-zoom-in"]
        let zoomOut = window.buttons["revision-graph-zoom-out"]
        XCTAssertTrue(zoomIn.waitForExistence(timeout: 10))
        zoomIn.click()
        waitForText(level, equals: "125%")
        zoomIn.click()
        waitForText(level, equals: "150%")
        XCTAssertFalse(zoomIn.isEnabled, "いちばん大きい段階では拡大できない")
        for expected in ["125%", "100%", "90%", "75%"] {
            zoomOut.click()
            waitForText(level, equals: expected)
        }
        XCTAssertFalse(zoomOut.isEnabled, "いちばん小さい段階では縮小できない")
    }

    /// 節点のショートカットメニューの「ここからブランチを作成...」で名前を入れると、その節点のコミットを指すブランチができる（切り替えない）。
    func testRevisionGraphCreateBranchFromContextMenu() throws {
        let hashes = try makeGraphBranches()
        let app = launch(action: "revision-graph")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Revision Graph — sample-shop")

        let node = anyElement("revision-graph-node-\(hashes.mainTip)", in: window)
        XCTAssertTrue(node.waitForExistence(timeout: 30), "main の節点が出ない")
        chooseContextMenu(app, on: node, item: "ここからブランチを作成...")

        // 名前を聞く確認の画面（NSAlert）。リビジョングラフの画面には入力欄が無いので、アプリの中の入力欄はこれだけ。
        let create = app.buttons["Create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 15), "ブランチ名を聞く画面が出ない")
        typeText("feature/graph", into: app.textFields.firstMatch)
        create.click()

        waitUntil("ブランチができる") { ((try? self.localBranches()) ?? []).contains("feature/graph") }
        XCTAssertEqual(try gitLine(["rev-parse", "feature/graph"]), hashes.mainTipFull, "ショートカットメニューを開いた節点を指していない")
        XCTAssertEqual(try currentBranch(), "main", "作ったブランチには切り替えない")
    }
}
