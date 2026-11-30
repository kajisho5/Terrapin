import XCTest

/// 英語で起動したときに、画面が英語で出ることを確かめる（Issue #27）。
/// 起動引数で英語（`-AppleLanguages (en)`）を指定する。部品は識別子で探し、表示の文字が英語の文言であることを確かめる。
/// ほかのテストは日本語で起動する（`UITestLanguage.japanese`）。名前はすべて架空。
final class EnglishUITests: TerrapinUITestCase {
    override var launchLanguage: [String] { UITestLanguage.english }

    /// 表示の文字に日本語（ひらがな・カタカナ・漢字）が無い。
    private func assertNoJapanese(_ element: XCUIElement, _ what: String) {
        let text = shownText(element)
        let japanese = text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
        XCTAssertFalse(japanese, "\(what) に日本語が残っている: \(text)")
    }

    /// Commit 画面: 窓の題と、上の帯の「Recent Messages」・コミット後の選択（Close）が英語で出る。
    func testCommitWindowIsInEnglish() throws {
        try write("v2\n", to: "README.md")
        let app = launch(action: "commit")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Commit — sample-shop")

        waitForText(identifier: "commit-recent-messages", containing: "Recent Messages", in: window)
        assertNoJapanese(anyElement("commit-recent-messages", in: window), "最近のメッセージのメニュー")
        waitForText(identifier: "commit-after-action", containing: "Close", in: window)
        assertNoJapanese(anyElement("commit-after-action", in: window), "コミット後の選択")
        XCTAssertTrue(anyElement("commit-path-README.md", in: window).waitForExistence(timeout: 30), "変更したファイルの行が出ない")
    }

    /// 設定画面: 窓の題・タブの名前・一般タブの部品が英語で出る。
    func testSettingsWindowIsInEnglish() throws {
        let app = launch(action: "settings")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Terrapin Settings")

        chooseSettingsTab("General", in: window)
        waitForText(identifier: "settings-update-check-now", containing: "Check Now", in: window)
        waitForText(identifier: "settings-update-automatic", containing: "Check for new versions automatically", in: window)
        assertNoJapanese(anyElement("settings-update-automatic", in: window), "新しいバージョンの確認")

        chooseSettingsTab("Hooks", in: window)
        waitForText(identifier: "settings-hook-add", containing: "Add…", in: window)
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

        waitForText(identifier: "log-scope", containing: "Current Branch", in: window)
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
