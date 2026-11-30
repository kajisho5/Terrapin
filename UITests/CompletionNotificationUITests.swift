import XCTest

/// 設定「一般」の「通知」（時間のかかった操作が終わったら通知する。Issue #84）を確かめるテスト。名前はすべて架空。
///
/// 通知そのもの（通知センターの表示）は自動では確かめられない。ここで確かめるのは、設定の入・切が残ることと、
/// 「出したことにした通知」の記録だけ。`--ui-test` の起動では、アプリは macOS の通知にも許可のダイアログにも触らない
/// （`CompletionNotifier` が記録だけの `RecordingNotificationBackend` を使う）。許可を求められたときの答えと記録の場所は、
/// 環境変数で渡す（`CompletionNotifier.uiTest…Key`）。
final class CompletionNotificationUITests: TerrapinUITestCase {
    private let settingsTitle = "Terrapin 設定"
    private let toggleIdentifier = "settings-notify-long-operations"

    /// 「時間のかかった操作が終わったら通知する」の切り替え（Form の中の Toggle は環境で種類が変わる）。
    private func notifyToggle(in window: XCUIElement) -> XCUIElement {
        XCTAssertTrue(anyElement(toggleIdentifier, in: window).waitForExistence(timeout: 15), "通知の切り替えが見つからない")
        scrollToNotifyToggle(in: window)
        let switchElement = identified(toggleIdentifier, in: window.switches)
        if switchElement.exists { return switchElement }
        let checkBox = identified(toggleIdentifier, in: window.checkBoxes)
        return checkBox.exists ? checkBox : anyElement(toggleIdentifier, in: window)
    }

    /// 「通知」は「一般」タブの下のほうにあるので、切り替えが窓の中に見えるまで Form を送る。
    /// `scroll(byDeltaX:deltaY:)` の向きは決め打ちせず、片方で見えなければ逆も試す（画面一覧のテストと同じやり方）。
    private func scrollToNotifyToggle(in window: XCUIElement) {
        let scrollView = window.scrollViews.firstMatch
        guard scrollView.waitForExistence(timeout: 5) else { return }
        func visible() -> Bool {
            let target = anyElement(toggleIdentifier, in: window)
            return target.exists && window.frame.contains(target.frame)
        }
        for delta in [-3000.0, 3000.0] where !visible() {
            scrollView.scroll(byDeltaX: 0, deltaY: delta)
            Thread.sleep(forTimeInterval: 0.6)
        }
    }

    private func toggleIsOn(_ toggle: XCUIElement) -> Bool {
        let value = "\(toggle.value ?? "")"
        return value == "1" || value == "true"
    }

    /// 設定を開いて「一般」タブを出す。
    private func openGeneralSettings(_ environment: [String: String] = [:]) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "settings", extraEnvironment: environment)
        let window = waitForWindow(app, title: settingsTitle)
        chooseSettingsTab("一般", in: window)
        return (app, window)
    }

    /// 設定で通知を入にして、アプリを終わらせる（次の起動は `TERRAPIN_UITEST_KEEP_PREFERENCES` で設定を引き継ぐ）。
    private func turnOnNotifications() {
        let (app, window) = openGeneralSettings()
        let toggle = notifyToggle(in: window)
        XCTAssertFalse(toggleIsOn(toggle), "最初から入になっている")
        toggle.click()
        waitUntil("通知の切り替えが入になる") { self.toggleIsOn(self.notifyToggle(in: window)) }
        app.terminate()
    }

    /// ローカルの bare リポジトリを origin にし、main を送って上流にする。
    private func makeOrigin() throws {
        let bare = siblingURL("origin-shop.git")
        try git(["init", "--bare", "-b", "main", bare.path])
        try git(["remote", "add", "origin", bare.path])
        try git(["push", "-u", "origin", "main"])
    }

    /// Fetch の画面で実行を押し、完了の表示を待つ。
    private func runFetch(_ app: XCUIApplication) {
        let window = waitForWindow(app, title: "Fetch — sample-shop")
        let runButton = window.buttons["operation-run-button"]
        XCTAssertTrue(runButton.waitForExistence(timeout: 15))
        waitUntilEnabled(runButton)
        runButton.click()
        XCTAssertTrue(anyElement("operation-succeeded", in: window).waitForExistence(timeout: 60), "Fetch が完了しない")
    }

    private func recordedNotifications(at url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    // MARK: - 設定

    /// 何も保存していない状態では切。説明に、出す中身と許可を尋ねる時機が書いてある。断られたという注意は出ない。
    func testNotificationIsOffByDefault() throws {
        let (app, window) = openGeneralSettings()
        defer { app.terminate() }

        XCTAssertFalse(toggleIsOn(notifyToggle(in: window)), "既定で入になっている")
        waitForText(identifier: "settings-notify-description", containing: "リモートの URL は出しません", in: window)
        XCTAssertFalse(anyElement("settings-notify-denied", in: window).exists, "切なのに「許可されていません」が出ている")
    }

    /// 入にした設定は、開き直しても残る。許可されたときは「許可されていません」を出さない。
    func testNotificationChoiceSurvivesRelaunch() throws {
        turnOnNotifications()

        let (app, window) = openGeneralSettings(["TERRAPIN_UITEST_KEEP_PREFERENCES": "1"])
        defer { app.terminate() }
        XCTAssertTrue(toggleIsOn(notifyToggle(in: window)), "開き直すと切に戻っている")
        XCTAssertFalse(anyElement("settings-notify-denied", in: window).exists, "許可されたのに「許可されていません」が出ている")

        // 切に戻すと、切のまま残る表示になる。
        notifyToggle(in: window).click()
        waitUntil("通知の切り替えが切になる") { !self.toggleIsOn(self.notifyToggle(in: window)) }
    }

    /// 許可を断られたときは、入のまま、直し方（システム設定の「通知」）を出す。切に戻すと消える。
    func testDeniedPermissionShowsHowToFix() throws {
        let (app, window) = openGeneralSettings(["TERRAPIN_UITEST_NOTIFICATION_AUTHORIZATION": "deny"])
        defer { app.terminate() }

        XCTAssertFalse(anyElement("settings-notify-denied", in: window).exists, "入にする前から出ている")
        notifyToggle(in: window).click()
        waitForText(identifier: "settings-notify-denied", containing: "システム設定の「通知」", in: window)
        XCTAssertTrue(toggleIsOn(notifyToggle(in: window)), "断られたら切に戻っている")

        notifyToggle(in: window).click()
        waitUntilGone(anyElement("settings-notify-denied", in: window))
    }

    // MARK: - 出したことにした通知の記録

    /// 入のとき、決めた時間以上かかり、窓が手前にない操作が終わると、通知を出す。
    /// 記録には操作の名前とリポジトリのフォルダの名前だけがあり、リモートの場所は無い。
    func testFinishedOperationIsRecordedWhenEnabled() throws {
        try makeOrigin()
        turnOnNotifications()
        let record = siblingURL("notifications.log")

        let app = launch(action: "fetch", extraEnvironment: [
            "TERRAPIN_UITEST_KEEP_PREFERENCES": "1",
            "TERRAPIN_UITEST_NOTIFICATION_LOG": record.path,
            "TERRAPIN_UITEST_NOTIFICATION_MIN_SECONDS": "0",
            "TERRAPIN_UITEST_NOTIFICATION_ASSUME_BACKGROUND": "1",
        ])
        defer { app.terminate() }
        runFetch(app)

        waitUntil("通知の記録が書かれる") { !self.recordedNotifications(at: record).isEmpty }
        let text = recordedNotifications(at: record)
        XCTAssertEqual(text, "Fetch が終わりました\tsample-shop\n")
        XCTAssertFalse(text.contains("origin-shop"), "リモートの場所が出ている: \(text)")
        XCTAssertFalse(text.contains("/"), "場所が出ている: \(text)")
    }

    /// 切のとき（既定）は、同じ条件でも通知を出さない。
    func testFinishedOperationIsNotRecordedWhenDisabled() throws {
        try makeOrigin()
        let record = siblingURL("notifications.log")

        let app = launch(action: "fetch", extraEnvironment: [
            "TERRAPIN_UITEST_NOTIFICATION_LOG": record.path,
            "TERRAPIN_UITEST_NOTIFICATION_MIN_SECONDS": "0",
            "TERRAPIN_UITEST_NOTIFICATION_ASSUME_BACKGROUND": "1",
        ])
        defer { app.terminate() }
        runFetch(app)

        // 出すなら完了の直後に書かれる。少し待っても記録が無いことを確かめる。
        let waited = expectation(description: "通知の記録を待つ")
        waited.isInverted = true
        wait(for: [waited], timeout: 3)
        XCTAssertEqual(recordedNotifications(at: record), "", "切なのに通知を出した")
    }

    /// 入でも、窓が手前にあるあいだに終わった操作は知らせない（テストの窓はいつも手前にある）。
    func testFinishedOperationIsNotRecordedWhileWindowIsFrontmost() throws {
        try makeOrigin()
        turnOnNotifications()
        let record = siblingURL("notifications.log")

        let app = launch(action: "fetch", extraEnvironment: [
            "TERRAPIN_UITEST_KEEP_PREFERENCES": "1",
            "TERRAPIN_UITEST_NOTIFICATION_LOG": record.path,
            "TERRAPIN_UITEST_NOTIFICATION_MIN_SECONDS": "0",
        ])
        defer { app.terminate() }
        runFetch(app)

        let waited = expectation(description: "通知の記録を待つ")
        waited.isInverted = true
        wait(for: [waited], timeout: 3)
        XCTAssertEqual(recordedNotifications(at: record), "", "窓が手前にあるのに通知を出した")
    }
}
