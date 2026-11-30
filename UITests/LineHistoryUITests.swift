import XCTest

/// Blame の画面で行の範囲を選び、その範囲の履歴（`git log -L`）を履歴の画面で見る流れ（Issue #87）を確かめるテスト。
/// 名前はすべて架空。
final class LineHistoryUITests: TerrapinUITestCase {
    private struct History {
        let added: String
        let tax: String
        let footer: String
    }

    /// 5 行のファイルを作り、2 行目を変えるコミットと、5 行目を変えるコミットを重ねる。
    private func makeHistory() throws -> History {
        let added = try commitFile(
            "let items = 0\nlet tax = 8\nlet shipping = 500\nlet note = 1\nlet footer = 1\n", to: "Cart.swift", message: "Add cart"
        )
        let tax = try commitFile(
            "let items = 0\nlet tax = 10\nlet shipping = 500\nlet note = 1\nlet footer = 1\n", to: "Cart.swift", message: "Change tax",
            author: "Kana Sample <kana@example.com>"
        )
        let footer = try commitFile(
            "let items = 0\nlet tax = 10\nlet shipping = 500\nlet note = 1\nlet footer = 2\n", to: "Cart.swift", message: "Change footer"
        )
        return History(added: added, tax: tax, footer: footer)
    }

    private func openBlame() -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "blame", selectedFiles: ["Cart.swift"])
        let window = waitForWindow(app, title: "Blame — sample-shop/Cart.swift")
        XCTAssertTrue(anyElement("blame-row-5", in: window).waitForExistence(timeout: 30), "Blame の行が出ない")
        return (app, window)
    }

    /// 2 行目をクリックし、Shift を押しながら 3 行目をクリックして、2〜3 行目を選ぶ。
    private func selectLines2To3(in window: XCUIElement) {
        anyElement("blame-row-2", in: window).click()
        waitForText(identifier: "blame-line-selection", containing: "2 行目を選んでいます", in: window)
        let third = anyElement("blame-row-3", in: window)
        XCUIElement.perform(withKeyModifiers: .shift) { third.click() }
        waitForText(identifier: "blame-line-selection", containing: "2〜3 行目を選んでいます", in: window)
    }

    /// 行を選ぶ前は「選んだ行の履歴」を押せない。2〜3 行目を選んで押すと、履歴の画面が開き、その範囲を変えたコミット
    /// （作成と 2 行目の変更）だけが出る。5 行目だけを変えたコミットは出ない。
    /// 履歴の画面では、範囲の説明が出て、表示範囲の切り替えと統計は使えない。
    func testSelectedLinesOpenTheirHistory() throws {
        let history = try makeHistory()
        let (app, blame) = openBlame()
        defer { app.terminate() }

        let button = blame.buttons["blame-line-history"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "「選んだ行の履歴」が見つからない")
        XCTAssertFalse(button.isEnabled, "行を選ぶ前から押せる")

        selectLines2To3(in: blame)
        waitUntilEnabled(button)
        button.click()

        let log = waitForWindow(app, title: "Log — sample-shop/Cart.swift:2-3")
        XCTAssertTrue(anyElement("log-row-\(history.tax)", in: log).waitForExistence(timeout: 30), "2 行目を変えたコミットが出ない")
        XCTAssertTrue(anyElement("log-row-\(history.added)", in: log).waitForExistence(timeout: 10), "ファイルを作ったコミットが出ない")
        XCTAssertFalse(anyElement("log-row-\(history.footer)", in: log).exists, "範囲の外（5 行目）だけを変えたコミットが出ている")

        waitForText(identifier: "log-line-range-note", containing: "Cart.swift の行 2-3", in: log)
        waitForText(identifier: "log-path-filter", containing: "Cart.swift:2-3", in: log)
        // パスの表示が増えるぶん帯が広がり、統計のボタンは「ほかの項目」のメニューへ移っていることがある。出ているほうで確かめる。
        let stats = log.buttons["log-stats-button"].firstMatch
        if stats.exists {
            XCTAssertFalse(stats.isEnabled, "行の範囲の履歴で統計を押せる")
        } else {
            let more = anyElement("log-toolbar-more", in: log)
            XCTAssertTrue(more.waitForExistence(timeout: 10), "統計のボタンも「ほかの項目」のメニューも見つからない")
            more.click()
            let item = app.menuItems["統計"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), "「ほかの項目」のメニューに「統計」が出ない")
            XCTAssertFalse(item.isEnabled, "行の範囲の履歴で統計を押せる")
            app.typeKey(.escape, modifierFlags: [])
        }
        XCTAssertFalse(anyElement("log-scope", in: log).isEnabled, "行の範囲の履歴で表示範囲を切り替えられる")

        // 選んだコミットの変更ファイルは、そのファイル 1 つ。
        anyElement("log-row-\(history.tax)", in: log).click()
        XCTAssertTrue(anyElement("log-changed-file-Cart.swift", in: log).waitForExistence(timeout: 30), "変更ファイルに Cart.swift が出ない")
    }

    /// 作業ツリーにコミットしていない行があるとき、その行を含む範囲の履歴は開かず、理由を出す。
    /// コミット済みの行だけの範囲は、上に行を足してずれていても、同じ行の履歴として開く。
    func testUncommittedLinesAreExplainedAndShiftedLinesStillWork() throws {
        let history = try makeHistory()
        // 先頭に 1 行足す（コミットしない）。tax は 3 行目、shipping は 4 行目にずれる。
        try write("// draft\nlet items = 0\nlet tax = 10\nlet shipping = 500\nlet note = 1\nlet footer = 2\n", to: "Cart.swift")
        let (app, blame) = openBlame()
        defer { app.terminate() }

        // 1 行目（コミットしていない行）だけを選ぶ。
        anyElement("blame-row-1", in: blame).click()
        let button = blame.buttons["blame-line-history"]
        waitUntilEnabled(button)
        button.click()
        waitForText(identifier: "blame-line-history-notice", containing: "コミットしていない変更があるため", in: blame)

        // 3〜4 行目（HEAD では 2〜3 行目）を選ぶ。
        anyElement("blame-row-3", in: blame).click()
        let fourth = anyElement("blame-row-4", in: blame)
        XCUIElement.perform(withKeyModifiers: .shift) { fourth.click() }
        waitForText(identifier: "blame-line-selection", containing: "3〜4 行目を選んでいます", in: blame)
        button.click()

        let log = waitForWindow(app, title: "Log — sample-shop/Cart.swift:2-3")
        XCTAssertTrue(anyElement("log-row-\(history.tax)", in: log).waitForExistence(timeout: 30), "tax の行を変えたコミットが出ない")
        XCTAssertFalse(anyElement("log-row-\(history.footer)", in: log).exists, "範囲の外だけを変えたコミットが出ている")
    }
}
