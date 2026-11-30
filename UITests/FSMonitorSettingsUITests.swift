import XCTest

/// 設定画面「高速化」タブ（大きなリポジトリを速くする）の画面テスト。名前はすべて架空。
///
/// - 監視フォルダに追加したリポジトリが一覧に出て、切り替えでこのリポジトリの local 設定に core.fsmonitor=true が書かれ、
///   監視の常駐が動き、もう一度切り替えると設定が消えて常駐が止まる（GitHub の macOS ランナーの git 2.56 は対応済み）。
/// - bare リポジトリと、利用者自身が global に設定している場合は、切り替えを出さずに理由を出す。
/// - どのテストも、最後に必ず監視の常駐を止める。
final class FSMonitorSettingsUITests: TerrapinUITestCase {
    private let fsMonitorWindowTitle = "Terrapin 設定"

    // MARK: - 道具

    /// 対話の答えに `folder` を渡して設定画面を開き、「フォルダ」タブで監視フォルダに追加してから「高速化」タブへ移る。
    private func openSpeedUpTab(watching folder: URL, extraEnvironment: [String: String] = [:]) -> (app: XCUIApplication, window: XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test", "--action", "settings", "--target", repo.path] + launchLanguage
        app.launchEnvironment = gitEnvironment
            .merging(["TERRAPIN_UITEST_PANEL_ANSWERS": folder.path]) { _, new in new }
            .merging(extraEnvironment) { _, new in new }
        app.launch()
        let window = waitForWindow(app, title: fsMonitorWindowTitle)
        chooseSettingsTab("フォルダ", in: window)
        let add = window.buttons["settings-folders-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "「フォルダを追加…」が見つからない")
        add.click()
        XCTAssertTrue(
            anyElement("settings-folder-\(watchedFolderKey(folder))", in: window).waitForExistence(timeout: 15),
            "監視フォルダに追加できない"
        )
        chooseSettingsTab("高速化", in: window)
        XCTAssertTrue(
            anyElement("settings-fsmonitor-row-\(watchedFolderKey(folder))", in: window).waitForExistence(timeout: 30),
            "「高速化」タブにリポジトリが出ない"
        )
        return (app, window)
    }

    /// 行の切り替え（Form の中の Toggle は環境で種類が変わる）。無ければ nil。
    /// 種類を問わず識別子で 1 回だけ待ち、出てから種類を選ぶ（スイッチだけを時間切れまで待つと、
    /// チェックボックスになる環境では毎回その分を待つ。実行 46321243887 では 10 秒と 15 秒を待っていた）。
    private func speedUpToggle(for folder: URL, in window: XCUIElement, timeout: TimeInterval) -> XCUIElement? {
        let identifier = "settings-fsmonitor-toggle-\(watchedFolderKey(folder))"
        let element = anyElement(identifier, in: window)
        guard element.waitForExistence(timeout: timeout) else { return nil }
        let switchElement = identified(identifier, in: window.switches)
        if switchElement.exists { return switchElement }
        let checkBox = identified(identifier, in: window.checkBoxes)
        return checkBox.exists ? checkBox : element
    }

    /// このリポジトリの local 設定に core.fsmonitor があるか。
    private func hasLocalFSMonitor() -> Bool {
        gitSucceeds(["config", "--local", "--get", "core.fsmonitor"])
    }

    /// このリポジトリの local 設定の core.fsmonitor が `true` か（値の正規表現で絞ると、合う値が無ければ終了コード 1）。
    private func localFSMonitorIsTrue() -> Bool {
        gitSucceeds(["config", "--local", "--get", "core.fsmonitor", "^true$"])
    }

    /// テストの終わりに、監視の常駐を止める（動いていなければ何もしない）。
    private func stopFSMonitorDaemonAtEnd(in folder: URL) {
        addTeardownBlock { [weak self] in
            guard let self else { return }
            let process = Process()
            let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
            process.executableURL = URL(fileURLWithPath: candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/git")
            process.arguments = ["fsmonitor--daemon", "stop"]
            process.currentDirectoryURL = folder
            process.environment = ProcessInfo.processInfo.environment.merging(self.gitEnvironment) { _, new in new }
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                XCTFail("監視の常駐を止める git を起動できない: \(error)")
            }
            let status = Process()
            status.executableURL = process.executableURL
            status.arguments = ["fsmonitor--daemon", "status"]
            status.currentDirectoryURL = folder
            status.environment = process.environment
            status.standardOutput = Pipe()
            status.standardError = Pipe()
            do {
                try status.run()
                status.waitUntilExit()
                XCTAssertNotEqual(status.terminationStatus, 0, "テストの後に監視の常駐が残っている")
            } catch {
                XCTFail("監視の常駐の状態を確かめられない: \(error)")
            }
        }
    }

    // MARK: - 切り替え

    /// 小さなリポジトリでも切り替えは出て、「効果は見込めません」と添えられる。オンで設定が書かれて常駐が動き、
    /// オフで設定が消えて常駐が止まる。
    func testSpeedUpToggleWritesAndRemovesLocalSetting() throws {
        stopFSMonitorDaemonAtEnd(in: repo)
        XCTAssertFalse(hasLocalFSMonitor(), "事前準備: core.fsmonitor が設定されていないこと")
        let (app, window) = openSpeedUpTab(watching: repo)
        defer { app.terminate() }
        let key = watchedFolderKey(repo)

        waitForText(identifier: "settings-fsmonitor-state-\(key)", containing: "オフ", in: window)
        waitForText(identifier: "settings-fsmonitor-note-\(key)", containing: "このリポジトリでは効果は見込めません", in: window)
        waitForText(identifier: "settings-fsmonitor-count-\(key)", containing: "約 1 件", in: window)
        let description = anyElement("settings-fsmonitor-description", in: window)
        XCTAssertTrue(description.waitForExistence(timeout: 10), "説明文が出ない")
        XCTAssertTrue(shownText(description).contains("core.fsmonitor=true"), "説明文に書く設定が出ていない: \(shownText(description))")

        let stateText = shownText(anyElement("settings-fsmonitor-state-\(key)", in: window))
        guard let toggle = speedUpToggle(for: repo, in: window, timeout: 10) else {
            XCTFail("切り替えが出ない（状態: \(stateText)）")
            return
        }
        toggle.click()
        waitUntil("core.fsmonitor=true が local に書かれる") { self.localFSMonitorIsTrue() }
        waitUntil("監視の常駐が動く") { self.gitSucceeds(["fsmonitor--daemon", "status"]) }
        waitForText(identifier: "settings-fsmonitor-state-\(key)", containing: "オン", in: window)

        let toggleAgain = try XCTUnwrap(speedUpToggle(for: repo, in: window, timeout: 15), "オンにした後に切り替えが消えた")
        waitUntilEnabled(toggleAgain)
        toggleAgain.click()
        waitUntil("core.fsmonitor が local から消える") { !self.hasLocalFSMonitor() }
        waitUntil("監視の常駐が止まる") { !self.gitSucceeds(["fsmonitor--daemon", "status"]) }
        waitForText(identifier: "settings-fsmonitor-state-\(key)", containing: "オフ", in: window)
        XCTAssertFalse(anyElement("settings-fsmonitor-error", in: window).exists, "失敗の表示が出ている")
    }

    // MARK: - 使えないとき

    /// bare リポジトリは一覧に出るが、切り替えは出ず、理由が出る。
    func testBareRepositoryShowsReasonInsteadOfToggle() throws {
        let bare = siblingURL("sample-origin.git")
        try git(["init", "--bare", "-b", "main", bare.path])
        let (app, window) = openSpeedUpTab(watching: bare)
        defer { app.terminate() }
        let key = watchedFolderKey(bare)

        waitForText(identifier: "settings-fsmonitor-state-\(key)", containing: "使えません", in: window)
        XCTAssertNil(speedUpToggle(for: bare, in: window, timeout: 3), "bare リポジトリに切り替えが出ている")
    }

    /// 利用者自身が global に core.fsmonitor=true を書いているときは「すでに有効です（あなたの git の設定）」と出し、
    /// 切り替えは出さない（アプリは設定に触れない）。
    func testUserGlobalSettingShowsAlreadyEnabled() throws {
        stopFSMonitorDaemonAtEnd(in: repo)
        let config = siblingURL("global.gitconfig")
        try "[core]\n\tfsmonitor = true\n".write(to: config, atomically: true, encoding: .utf8)
        let (app, window) = openSpeedUpTab(watching: repo, extraEnvironment: ["GIT_CONFIG_GLOBAL": config.path])
        defer { app.terminate() }
        let key = watchedFolderKey(repo)

        waitForText(identifier: "settings-fsmonitor-state-\(key)", containing: "すでに有効です（あなたの git の設定", in: window)
        XCTAssertNil(speedUpToggle(for: repo, in: window, timeout: 3), "利用者の設定があるのに切り替えが出ている")
        XCTAssertFalse(hasLocalFSMonitor(), "local に設定が書かれた")
        let globalValue = try gitLine(["config", "--file", config.path, "--get", "core.fsmonitor"])
        XCTAssertEqual(globalValue, "true", "利用者の global の設定が変わった")
    }

    // MARK: - リポジトリの設定にあるプログラム

    /// リポジトリの設定に fsmonitor のフック（プログラムのパス）が書かれていると、「自動の読み取りでは使っていません」と出る。
    /// 信頼すると「信頼しています」に変わり、信頼をやめると元に戻る。リポジトリの設定そのものは変えない。
    func testRepositoryProgramSettingIsShownAndCanBeTrusted() throws {
        let marker = siblingURL("fsmonitor-ran")
        let hook = siblingURL("sample-hook.sh")
        try "#!/bin/sh\ntouch '\(marker.path)'\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        try git(["config", "core.fsmonitor", hook.path])
        let (app, window) = openSpeedUpTab(watching: repo)
        defer { app.terminate() }
        let key = watchedFolderKey(repo)

        waitForText(
            identifier: "settings-fsmonitor-programs-\(key)", containing: "このリポジトリの設定にあるプログラムは、自動の読み取りでは使っていません",
            in: window
        )
        waitForText(identifier: "settings-fsmonitor-programs-list-\(key)", containing: "core.fsmonitor", in: window)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "設定画面の読み取りでフックが動いた")

        let trust = identified("settings-fsmonitor-trust-\(key)", in: window.buttons)
        XCTAssertTrue(trust.waitForExistence(timeout: 10), "「このリポジトリを信頼する…」が出ない")
        waitUntilEnabled(trust)
        trust.click()
        pressAlertButton(app, title: "信頼する", excluding: "settings-fsmonitor-trust-\(key)")
        waitForText(identifier: "settings-fsmonitor-programs-\(key)", containing: "このリポジトリを信頼しています", in: window)

        let untrust = identified("settings-fsmonitor-untrust-\(key)", in: window.buttons)
        XCTAssertTrue(untrust.waitForExistence(timeout: 10), "「信頼をやめる」が出ない")
        untrust.click()
        waitForText(identifier: "settings-fsmonitor-programs-\(key)", containing: "自動の読み取りでは使っていません", in: window)
        XCTAssertEqual(try gitLine(["config", "--local", "--get", "core.fsmonitor"]), hook.path, "リポジトリの設定が変わった")
    }
}
