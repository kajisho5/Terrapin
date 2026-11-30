import XCTest

/// 設定「一般」の「新しいバージョン」（既定はオフ）→「今すぐ確認」と、メニューバーのメニューに出る知らせを確かめるテスト。
/// 「今すぐ確認」は、自動の確認がオフでも、押したときだけ問い合わせる。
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

    /// 「一般」の「新しいバージョンを自動で確認する」の切り替え（Form の中の Toggle は環境で種類が変わる）。
    private func automaticToggle(in window: XCUIElement) -> XCUIElement {
        let identifier = "settings-update-automatic"
        XCTAssertTrue(anyElement(identifier, in: window).waitForExistence(timeout: 15), "「新しいバージョンを自動で確認する」が見つからない")
        let switchElement = identified(identifier, in: window.switches)
        if switchElement.exists { return switchElement }
        let checkBox = identified(identifier, in: window.checkBoxes)
        return checkBox.exists ? checkBox : anyElement(identifier, in: window)
    }

    /// 切り替えが入っているか（スイッチやチェックボックスの value は "1" / "0" か数）。
    private func isOn(_ toggle: XCUIElement) -> Bool {
        let value = "\(toggle.value ?? "")"
        return value == "1" || value == "true"
    }

    /// 何も保存していない状態では、新しいバージョンの自動の確認はオフ。説明も、オフのあいだは自分から通信しないと伝える。
    func testAutomaticCheckIsOffByDefault() throws {
        let app = launch(action: "settings")
        defer { app.terminate() }
        let window = waitForWindow(app, title: windowTitle)
        chooseSettingsTab("一般", in: window)

        let toggle = automaticToggle(in: window)
        XCTAssertFalse(isOn(toggle), "既定でオンになっている: \(shownText(toggle)) / \(String(describing: toggle.value))")
        waitForText(identifier: "settings-update-description", containing: "オフのあいだ、Terrapin は自分からは通信しません", in: window)
    }

    /// オンにした設定は、開き直しても残る（保存した値は、既定が変わっても書き換えない）。
    func testAutomaticCheckChoiceSurvivesRelaunch() throws {
        let first = launch(action: "settings")
        let firstWindow = waitForWindow(first, title: windowTitle)
        chooseSettingsTab("一般", in: firstWindow)
        let toggle = automaticToggle(in: firstWindow)
        XCTAssertFalse(isOn(toggle), "最初からオンになっている")
        toggle.click()
        waitUntil("切り替えがオンになる") { self.isOn(self.automaticToggle(in: firstWindow)) }
        first.terminate()

        let second = launch(action: "settings", extraEnvironment: ["TERRAPIN_UITEST_KEEP_PREFERENCES": "1"])
        defer { second.terminate() }
        let secondWindow = waitForWindow(second, title: windowTitle)
        chooseSettingsTab("一般", in: secondWindow)
        XCTAssertTrue(isOn(automaticToggle(in: secondWindow)), "開き直すとオフに戻っている")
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
