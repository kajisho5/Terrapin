import XCTest

/// 設定「一般」の「新しいバージョン」→「今すぐ確認」と、メニューバーのメニューに出る知らせを確かめるテスト。
///
/// 本物の通信はしない。`TERRAPIN_UITEST_UPDATE_RESPONSE`（`UpdateNotifier.uiTestResponsePathKey`）で、
/// GitHub の「最新のリリース」の応答の見本（架空の中身）のファイルを読ませる。
/// 「最新です」の確かめには、どのアプリのバージョンより古い 0.0.1 を、知らせの確かめには、どれより新しい 99.0.0 を使う
/// （アプリのバージョンが上がってもテストを直さずに済むように）。
final class UpdateCheckUITests: TerrapinUITestCase {
    private let windowTitle = "Terrapin 設定"

    /// 応答の見本を一時フォルダに書き、その場所を返す。
    private func writeReleaseSample(tag: String) throws -> URL {
        let url = siblingURL("latest-release-\(tag).json")
        let body = """
        {"tag_name":"\(tag)","html_url":"https://github.com/kajisho5/Terrapin/releases/tag/\(tag)",\
        "name":"Terrapin \(tag)","draft":false,"prerelease":false,"body":"架空のリリースノート","assets":[]}
        """
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// 見本を渡して設定画面を開き、「一般」タブで「今すぐ確認」を押す。
    private func openUpdateSettingsAndCheck(sample: URL) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "settings", extraEnvironment: ["TERRAPIN_UITEST_UPDATE_RESPONSE": sample.path])
        let window = waitForWindow(app, title: windowTitle)
        chooseSettingsTab("一般", in: window)
        var button = window.buttons["settings-update-check-now"].firstMatch
        if !button.waitForExistence(timeout: 10) {
            button = anyElement("settings-update-check-now", in: window)
        }
        XCTAssertTrue(button.waitForExistence(timeout: 5), "「今すぐ確認」が見つからない")
        waitUntilEnabled(button)
        button.click()
        return (app, window)
    }

    /// 公開されている最新のリリースが自分より古ければ「最新です」と出る。メニューに知らせは出ない。
    func testCheckNowReportsUpToDate() throws {
        let sample = try writeReleaseSample(tag: "v0.0.1")
        let (app, window) = openUpdateSettingsAndCheck(sample: sample)
        defer { app.terminate() }

        waitForText(identifier: "settings-update-result", containing: "最新です", in: window)
        XCTAssertFalse(shownText(anyElement("settings-update-result", in: window)).contains("新しいバージョン"))
    }

    /// 新しいバージョンがあれば、結果の文に出て、メニューバーのメニューに「新しいバージョン … があります」と
    /// 「このバージョンは知らせない」が出る（押すとブラウザが開くので、押さずに確かめる）。
    func testCheckNowShowsAvailableVersionInStatusMenu() throws {
        let sample = try writeReleaseSample(tag: "v99.0.0")
        let (app, window) = openUpdateSettingsAndCheck(sample: sample)
        defer { app.terminate() }

        waitForText(identifier: "settings-update-result", containing: "新しいバージョン 99.0.0 があります", in: window)

        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 10), "メニューバーのアイコンが見つからない")
        statusItem.click()
        let notice = app.menuItems["新しいバージョン 99.0.0 があります"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "メニューに新しいバージョンの知らせが出ない")
        XCTAssertTrue(app.menuItems["このバージョンは知らせない"].firstMatch.exists, "メニューに「このバージョンは知らせない」が出ない")
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
    }
}
