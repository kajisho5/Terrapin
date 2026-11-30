import XCTest

/// 英語で起動したときに、画面が英語で出ることを確かめる（Issue #27）。
/// 起動引数で英語（`-AppleLanguages (en)`）を指定する。部品は識別子で探し、表示の文字が英語の文言であることを確かめる。
/// ほかのテストは日本語で起動する（`UITestLanguage.japanese`）。名前はすべて架空。
final class EnglishUITests: TerrapinUITestCase {
    override var launchLanguage: [String] { UITestLanguage.english }

    /// 部品の表示の文字。label・value に加えて title も見る。
    /// メニューのボタン（SwiftUI の Menu）やチェックボックス（Toggle）は、表示の文字が label ではなく title に入る
    /// （CI の Mac で、画面には「Recent Messages」と出ているのに label・value には無かった）。
    private func displayedText(_ element: XCUIElement) -> String {
        [element.label, element.value as? String ?? "", element.title].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 識別子の付いた部品の表示の文字（label・value・title）に `text` が含まれるまで待つ。
    private func waitForDisplayedText(identifier: String, containing text: String, in window: XCUIElement) {
        let element = anyElement(identifier, in: window)
        XCTAssertTrue(element.waitForExistence(timeout: 30), "部品 \(identifier) が見つからない（「\(text)」を待っていた）")
        let deadline = Date().addingTimeInterval(30)
        while !displayedText(element).contains(text), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        // 出なかったときは、何が見えていたかを残す（label・value・title の中身と、部品の説明）。
        XCTAssertTrue(
            displayedText(element).contains(text),
            "\(identifier) に「\(text)」が出ない。見えていた文字: 「\(displayedText(element))」 部品: \(element.debugDescription)"
        )
    }

    /// 表示の文字に日本語（ひらがな・カタカナ・漢字）が無い。
    private func assertNoJapanese(_ element: XCUIElement, _ what: String) {
        let text = displayedText(element)
        let japanese = text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
        XCTAssertFalse(japanese, "\(what) に日本語が残っている: \(text)")
    }

    /// Commit 画面: 窓の題と、上の帯の「Recent Messages」・コミット後の選択（Close）が英語で出る。
    func testCommitWindowIsInEnglish() throws {
        try write("v2\n", to: "README.md")
        let app = launch(action: "commit")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Commit — sample-shop")

        waitForDisplayedText(identifier: "commit-recent-messages", containing: "Recent Messages", in: window)
        assertNoJapanese(anyElement("commit-recent-messages", in: window), "最近のメッセージのメニュー")
        waitForDisplayedText(identifier: "commit-after-action", containing: "Close", in: window)
        assertNoJapanese(anyElement("commit-after-action", in: window), "コミット後の選択")
        XCTAssertTrue(anyElement("commit-path-README.md", in: window).waitForExistence(timeout: 30), "変更したファイルの行が出ない")
    }

    /// 設定画面: 窓の題・タブの名前・一般タブの部品が英語で出る。
    func testSettingsWindowIsInEnglish() throws {
        let app = launch(action: "settings")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Terrapin Settings")

        chooseSettingsTab("General", in: window)
        waitForDisplayedText(identifier: "settings-update-check-now", containing: "Check Now", in: window)
        // 設定の Form の中の Toggle は、文字を持たないスイッチと、その横の別の文字（StaticText）に分かれる
        // （実行 46376268423 の記録: 識別子の付いた部品は Switch で、label も title も value も文字を持たない）。
        // スイッチがあることを識別子で、英語の見出しが出ていることを文字で確かめる。
        XCTAssertTrue(
            anyElement("settings-update-automatic", in: window).waitForExistence(timeout: 10),
            "設定の「新しいバージョンを自動で確認する」のスイッチが見つからない"
        )
        XCTAssertTrue(
            window.staticTexts["Check for new versions automatically"].firstMatch.waitForExistence(timeout: 10),
            "設定の一般に「Check for new versions automatically」が出ない"
        )

        chooseSettingsTab("Hooks", in: window)
        waitForDisplayedText(identifier: "settings-hook-add", containing: "Add…", in: window)
        for tab in ["Folders", "Badges", "Git", "Performance"] {
            XCTAssertTrue(window.tabs[tab].firstMatch.waitForExistence(timeout: 10), "設定画面のタブ「\(tab)」が見つからない")
        }
    }

    /// 履歴画面: 表示範囲の選択が英語で出て、行のショートカットメニューの項目が英語になる。
    func testLogWindowIsInEnglish() throws {
        let hash = try gitLine(["rev-parse", "HEAD"])
        let app = launch(action: "log")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Log — sample-shop")

        waitForDisplayedText(identifier: "log-scope", containing: "Current Branch", in: window)
        assertNoJapanese(anyElement("log-scope", in: window), "表示範囲の選択")

        let row = anyElement("log-row-\(hash)", in: window)
        XCTAssertTrue(row.waitForExistence(timeout: 30), "コミットの行が出ない")
        // ショートカットメニューの項目は、ほかのテストと同じく項目の名前で探す（日本語では「メッセージをコピー」）。
        row.rightClick()
        XCTAssertTrue(app.menuItems["Copy Message"].firstMatch.waitForExistence(timeout: 10), "ショートカットメニューに「Copy Message」が出ない")
        XCTAssertTrue(app.menuItems["Copy Hash"].firstMatch.exists, "ショートカットメニューに「Copy Hash」が出ない")
        XCTAssertFalse(app.menuItems["メッセージをコピー"].firstMatch.exists, "ショートカットメニューが日本語のまま")
        window.typeKey(.escape, modifierFlags: [])
    }
}
