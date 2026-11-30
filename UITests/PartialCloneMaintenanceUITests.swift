import XCTest

/// 部分クローン（Issue #82）と、定期的な手入れの登録（Issue #91）の画面テスト。名前はすべて架空。
///
/// - Clone の画面の「取り方」: `file://` のリモート（一時フォルダのリポジトリ）から、過去のファイルの中身を省いて取る・履歴を浅く取る。
///   結果は git（省かれたものの数、コミットの数、浅い複製かどうか）で確かめる。
/// - 部分クローンのリポジトリでは、Blame と履歴の画面に「通信が起きる」ことの案内が出る。
/// - 設定の「高速化」タブの「定期的な手入れ」: 登録する・外す・止める。**実行機の本物の設定と launchd には触れない。**
///   利用者の設定（global）は `GIT_CONFIG_GLOBAL` の一時ファイル、plist の置き場所は一時の `HOME`、launchctl は
///   git の公式のテストと同じ `GIT_TEST_MAINT_SCHEDULER` で、引数を書き留めるだけのスクリプトに置き換える。
final class PartialCloneMaintenanceUITests: TerrapinUITestCase {
    private let maintenanceWindowTitle = "Terrapin 設定"

    // MARK: - 道具

    /// 送り元（テスト用のリポジトリ）に、README.md を書き換えるコミットを 2 つ足して、合わせて 3 つにする。
    /// `allowFilter` が true なら、送り元が部分クローンの求め（`--filter`）に応じるようにする。
    private func prepareOrigin(allowFilter: Bool) throws {
        for number in 2...3 {
            _ = try commitFile("v\(number)\n", to: "README.md", message: "update \(number)")
        }
        if allowFilter { try git(["config", "uploadpack.allowFilter", "true"]) }
    }

    /// 送り元の `file://` の URL。
    private var originFileURL: String { "file://" + repo.path }

    /// 保存先の親になる（リポジトリではない）フォルダを作って、Clone の画面を開く。
    private func openClone() throws -> (app: XCUIApplication, window: XCUIElement, workspace: URL) {
        let workspace = try makeSiblingFolder("workspace")
        let app = launchAnsweringPanels(action: "clone", panelAnswers: [], target: workspace)
        let window = waitForWindow(app, title: "Clone")
        return (app, window, workspace)
    }

    /// URL とフォルダ名を入れる（クリップボードの URL が最初から入っていることがあるので、中身は入れ替える）。
    private func fillClone(url: String, folder: String, in window: XCUIElement) {
        replaceText(url, in: window.textFields["clone-url"])
        replaceText(folder, in: window.textFields["clone-folder-name"])
    }

    /// Clone を押して、終わる（ボタンが「Finder で表示」に替わる）まで待つ。
    private func runClone(in window: XCUIElement) {
        let button = window.buttons["clone-button"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "Clone のボタンが見つからない")
        waitUntilEnabled(button)
        button.click()
        XCTAssertTrue(window.buttons["clone-reveal-button"].waitForExistence(timeout: 60), "Clone が完了しない")
    }

    /// 出来たリポジトリで git を実行する。
    private func gitLine(_ arguments: [String], in directory: URL) throws -> String {
        try gitLine(["-C", directory.path] + arguments)
    }

    /// 手元に無い（省かれた）ものの数。`--missing=print` は取りに行かずに `?` で始まる行で知らせる。
    private func missingObjectCount(in directory: URL) throws -> Int {
        try git(["-C", directory.path, "rev-list", "--objects", "--missing=print", "HEAD"])
            .split(separator: "\n").filter { $0.hasPrefix("?") }.count
    }

    // MARK: - Clone の「取り方」

    /// 「過去のファイルの中身は、必要になったときに取る」を選ぶと、案内が出て、Clone したリポジトリでは過去の中身が省かれている。
    func testCloneOmitsOldFileContentsWhenFilterIsChosen() throws {
        try prepareOrigin(allowFilter: true)
        let (app, window, workspace) = try openClone()
        defer { app.terminate() }
        fillClone(url: originFileURL, folder: "partial-shop", in: window)

        XCTAssertFalse(anyElement("clone-options-note", in: window).exists, "何も選んでいないのに案内が出ている")
        let filter = window.checkBoxes["clone-filter-blobs"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10), "部分クローンの選択肢が見つからない")
        filter.click()
        waitForText(identifier: "clone-options-note", containing: "通信が起きます", in: window)

        runClone(in: window)
        let cloned = workspace.appendingPathComponent("partial-shop")
        XCTAssertEqual(try gitLine(["config", "--get", "remote.origin.partialclonefilter"], in: cloned), "blob:none")
        XCTAssertEqual(try gitLine(["rev-list", "--count", "HEAD"], in: cloned), "3", "履歴は全部ある")
        XCTAssertEqual(try missingObjectCount(in: cloned), 2, "README.md の過去の中身 2 つが省かれている")
        XCTAssertEqual(try String(contentsOf: cloned.appendingPathComponent("README.md"), encoding: .utf8), "v3\n")
        XCTAssertFalse(anyElement("clone-result-notes", in: window).exists, "指定が効いたのに、効かなかった案内が出ている")
    }

    /// 「履歴を浅く取る」を選んで数を入れると、その数のコミットだけを取る。数が読めないあいだは Clone を押せない。
    func testCloneLimitsHistoryWhenDepthIsChosen() throws {
        try prepareOrigin(allowFilter: false)
        let (app, window, workspace) = try openClone()
        defer { app.terminate() }
        fillClone(url: originFileURL, folder: "shallow-shop", in: window)

        let depth = window.textFields["clone-depth"]
        XCTAssertTrue(depth.waitForExistence(timeout: 10), "コミットの数の欄が見つからない")
        XCTAssertFalse(depth.isEnabled, "浅く取るを選ぶ前は、数を入れられない")
        window.checkBoxes["clone-shallow"].click()
        waitUntilEnabled(depth)
        waitForText(identifier: "clone-options-note", containing: "--single-branch", in: window)

        replaceText("0", in: depth)
        XCTAssertTrue(anyElement("clone-depth-problem", in: window).waitForExistence(timeout: 10), "0 を入れたのに理由が出ない")
        XCTAssertFalse(window.buttons["clone-button"].isEnabled, "数が読めないのに Clone を押せる")
        replaceText("2", in: depth)
        waitUntilGone(anyElement("clone-depth-problem", in: window))

        runClone(in: window)
        let cloned = workspace.appendingPathComponent("shallow-shop")
        XCTAssertEqual(try gitLine(["rev-list", "--count", "HEAD"], in: cloned), "2")
        XCTAssertEqual(try gitLine(["rev-parse", "--is-shallow-repository"], in: cloned), "true")
        XCTAssertFalse(anyElement("clone-result-notes", in: window).exists, "指定が効いたのに、効かなかった案内が出ている")
    }

    /// `file://` でない手元のパスからの Clone では、git は 2 つの指定を無視する。押す前に案内し、終わったあとにも効かなかったことを出す。
    func testCloneFromLocalPathTellsThatOptionsAreIgnored() throws {
        try prepareOrigin(allowFilter: true)
        let (app, window, workspace) = try openClone()
        defer { app.terminate() }
        fillClone(url: repo.path, folder: "local-shop", in: window)

        window.checkBoxes["clone-filter-blobs"].click()
        window.checkBoxes["clone-shallow"].click()
        waitForText(identifier: "clone-options-note", containing: "file://", in: window)

        runClone(in: window)
        let cloned = workspace.appendingPathComponent("local-shop")
        XCTAssertEqual(try gitLine(["rev-list", "--count", "HEAD"], in: cloned), "3", "履歴は全部取られている")
        XCTAssertEqual(try gitLine(["rev-parse", "--is-shallow-repository"], in: cloned), "false")
        XCTAssertEqual(try missingObjectCount(in: cloned), 0)
        waitForText(identifier: "clone-result-notes", containing: "--depth", in: window)
        waitForText(identifier: "clone-result-notes", containing: "--filter", in: window)
    }

    // MARK: - 部分クローンのリポジトリでの案内

    /// テスト用のリポジトリを送り元にして部分クローンを作り、以後の操作の対象をそのリポジトリに替える。
    private func switchToPartialClone() throws {
        try prepareOrigin(allowFilter: true)
        let cloned = try makeSiblingFolder("clones").appendingPathComponent("sample-shop")
        try git(["clone", "--filter=blob:none", originFileURL, cloned.path])
        XCTAssertEqual(try missingObjectCount(in: cloned), 2, "事前準備: 過去の中身が省かれていること")
        repo = cloned
    }

    /// 部分クローンでは、Blame の画面に案内が出る。Blame そのものは、足りない中身を git が取りに行って出来上がる。
    func testBlameShowsNetworkNoticeInPartialClone() throws {
        try switchToPartialClone()
        let app = launch(action: "blame", selectedFiles: ["README.md"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Blame — sample-shop/README.md")

        waitForText(identifier: "blame-partial-clone-notice", containing: "部分クローン", in: window)
        waitForText(identifier: "blame-partial-clone-notice", containing: "通信", in: window)
        waitForText(identifier: "blame-author-1", containing: "Test User", in: window)
        XCTAssertEqual(try missingObjectCount(in: repo), 1, "Blame に要る 1 つ前の中身を取りに行っている")
    }

    func testLogShowsNetworkNoticeInPartialClone() throws {
        try switchToPartialClone()
        let app = launch(action: "log")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Log — sample-shop")
        waitForText(identifier: "log-partial-clone-notice", containing: "部分クローン", in: window)
    }

    /// ふつうのリポジトリでは案内を出さない。
    func testOrdinaryRepositoryShowsNoNotice() throws {
        let app = launch(action: "log")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Log — sample-shop")
        XCTAssertTrue(anyElement("log-table", in: window).waitForExistence(timeout: 30), "履歴の表が出ない")
        XCTAssertFalse(anyElement("log-partial-clone-notice", in: window).exists, "部分クローンでないのに案内が出ている")
    }

    // MARK: - 定期的な手入れ（git maintenance）

    /// 本物の設定と launchd に触れないための環境。
    private struct MaintenanceSandbox {
        let home: URL
        let globalConfig: URL
        let launchctlLog: URL
        let environment: [String: String]

        var launchAgents: URL { home.appendingPathComponent("Library/LaunchAgents") }

        func plists() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: launchAgents.path)) ?? []).sorted()
        }

        func launchctlCalls() -> [String] {
            ((try? String(contentsOf: launchctlLog, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }
    }

    private func makeMaintenanceSandbox() throws -> MaintenanceSandbox {
        let home = try makeSiblingFolder("home")
        let globalConfig = siblingURL("global.gitconfig")
        try "".write(to: globalConfig, atomically: true, encoding: .utf8)
        let log = siblingURL("launchctl-args.txt")
        let fake = siblingURL("fake-launchctl")
        // 引数を書き留めるだけ。`list` には「読み込まれていない」と答える（git は読み込まれていれば登録をやり直さない）。
        try "#!/bin/sh\necho \"$*\" >> '\(log.path)'\nif [ \"$1\" = 'list' ]; then exit 1; fi\nexit 0\n"
            .write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        XCTAssertFalse(fake.path.contains(" "), "git は代わりのコマンドを空白で分けるので、パスに空白があってはならない")
        // 実行役はサンドボックスの中にいるので、実行役が書いたスクリプトには隔離の印（com.apple.quarantine）が付き、
        // アプリの動かす git はそのファイルを直接は実行できない（「cannot exec …: Operation not permitted」）。
        // git は代わりのコマンドを空白で分けて実行するので、実行ファイルは `/bin/sh` にし、スクリプトは最初の引数として読ませる。
        return MaintenanceSandbox(home: home, globalConfig: globalConfig, launchctlLog: log, environment: [
            "HOME": home.path, "GIT_CONFIG_GLOBAL": globalConfig.path, "GIT_TEST_MAINT_SCHEDULER": "launchctl:/bin/sh " + fake.path,
        ])
    }

    /// 設定画面を開き、「フォルダ」タブでテスト用のリポジトリを監視フォルダに足してから「高速化」タブへ移る。
    private func openMaintenance(_ sandbox: MaintenanceSandbox) -> (app: XCUIApplication, window: XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test", "--action", "settings", "--target", repo.path] + launchLanguage
        app.launchEnvironment = gitEnvironment
            .merging(["TERRAPIN_UITEST_PANEL_ANSWERS": repo.path]) { _, new in new }
            .merging(sandbox.environment) { _, new in new }
        app.launch()
        let window = waitForWindow(app, title: maintenanceWindowTitle)
        chooseSettingsTab("フォルダ", in: window)
        let add = window.buttons["settings-folders-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "「フォルダを追加…」が見つからない")
        add.click()
        XCTAssertTrue(
            anyElement("settings-folder-\(watchedFolderKey(repo))", in: window).waitForExistence(timeout: 15),
            "監視フォルダに追加できない"
        )
        chooseSettingsTab("高速化", in: window)
        XCTAssertTrue(
            anyElement("settings-fsmonitor-row-\(watchedFolderKey(repo))", in: window).waitForExistence(timeout: 30),
            "「高速化」タブにリポジトリが出ない"
        )
        // 「定期的な手入れ」は窓より下にある。下の端まで送ってから、行が出るのを待つ。
        scrollMaintenance(to: "settings-maintenance-reload", in: window)
        XCTAssertTrue(
            anyElement("settings-maintenance-row-\(watchedFolderKey(repo))", in: window).waitForExistence(timeout: 30),
            "「定期的な手入れ」にリポジトリが出ない"
        )
        return (app, window)
    }

    /// 設定の Form を、識別子 `identifier` の部品が窓の中に見えるまで送る（「定期的な手入れ」は窓より下にある）。
    /// macOS の `scroll(byDeltaX:deltaY:)` の向きは資料で確かめられなかったので、片方で見えなければ逆も試す（画面一覧と同じやり方）。
    private func scrollMaintenance(to identifier: String, in window: XCUIElement) {
        let scrollView = window.scrollViews.firstMatch
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5), "設定のスクロールする範囲が見つからない")
        func visible() -> Bool {
            let target = anyElement(identifier, in: window)
            return target.exists && window.frame.contains(target.frame)
        }
        for delta in [-3000.0, 3000.0, -400.0, 400.0] where !visible() {
            scrollView.scroll(byDeltaX: 0, deltaY: delta)
            Thread.sleep(forTimeInterval: 0.6)
        }
        XCTAssertTrue(visible(), "\(identifier) が窓の中に見えない")
    }

    /// 見える所まで送ってから、識別子のボタンを押す。
    private func pressMaintenanceButton(_ identifier: String, in window: XCUIElement) {
        let button = identified(identifier, in: window.buttons)
        XCTAssertTrue(button.waitForExistence(timeout: 30), "ボタン \(identifier) が見つからない")
        scrollMaintenance(to: identifier, in: window)
        waitUntilEnabled(button)
        button.click()
    }

    /// 行の状態の文に `text` が出るまで待つ。出なかったときは、そのとき画面に出ていた文（状態・失敗・お知らせ）と、
    /// 一時の設定・plist・launchctl の代わりが呼ばれた記録を失敗の文に入れる（Mac の実行機でしか起きない失敗の原因を追えるように）。
    private func waitForMaintenanceState(
        _ key: String, containing text: String, in window: XCUIElement, sandbox: MaintenanceSandbox, timeout: TimeInterval = 30
    ) {
        let state = anyElement("settings-maintenance-state-\(key)", in: window)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if state.exists, shownText(state).contains(text) { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        func shown(_ identifier: String) -> String {
            let element = anyElement(identifier, in: window)
            return element.exists ? shownText(element) : "（出ていない）"
        }
        XCTFail("""
        状態に「\(text)」が出ない。
        状態: \(state.exists ? shownText(state) : "（出ていない）")
        失敗の表示: \(shown("settings-maintenance-error"))
        お知らせ: \(shown("settings-maintenance-notice"))
        一時の maintenance.repo: \(registeredRepositories(sandbox))
        一時の plist: \(sandbox.plists())
        launchctl の代わりが受けた引数: \(sandbox.launchctlCalls())
        """)
    }

    /// 一時の global の設定にある `maintenance.repo` の値。
    private func registeredRepositories(_ sandbox: MaintenanceSandbox) -> [String] {
        // 値が 1 つも無いとき、git config --get-all は終了コード 1 で何も出さない。
        let arguments = ["config", "--file", sandbox.globalConfig.path, "--get-all", "maintenance.repo"]
        guard gitSucceeds(arguments), let output = try? git(arguments) else { return [] }
        return output.split(separator: "\n").map(String.init)
    }

    /// このリポジトリの設定（local）にある、手入れの設定の名前。
    private func localMaintenanceSettings() -> [String] {
        guard gitSucceeds(["config", "--local", "--get-regexp", "^maintenance\\."]),
              let output = try? git(["config", "--local", "--name-only", "--get-regexp", "^maintenance\\."]) else { return [] }
        return output.split(separator: "\n").map(String.init).sorted()
    }

    /// 開いただけでは登録しない。確認して登録すると、一時の global に書かれ、plist が一時の HOME に出来て、
    /// 裏での取得はしない設定になる。外すと一覧と設定が元に戻り、止めると plist が消える。
    func testMaintenanceRegisterUnregisterAndStop() throws {
        let sandbox = try makeMaintenanceSandbox()
        let (app, window) = openMaintenance(sandbox)
        defer { app.terminate() }
        let key = watchedFolderKey(repo)

        // アプリが plist の置き場所を一時の HOME から求めていること（＝git にも同じ HOME が渡る）を、押す前に確かめる。
        // そうなっていなければ、本物の LaunchAgents に触れるおそれがあるので、ここで止める。
        scrollMaintenance(to: "settings-maintenance-agents-folder", in: window)
        waitForText(
            identifier: "settings-maintenance-agents-folder", containing: sandbox.launchAgents.path, in: window
        )
        waitForText(identifier: "settings-maintenance-scheduler", containing: "ありません", in: window)
        scrollMaintenance(to: "settings-maintenance-state-\(key)", in: window)
        waitForText(identifier: "settings-maintenance-state-\(key)", containing: "登録していません", in: window)
        scrollMaintenance(to: "settings-maintenance-description", in: window)
        let description = anyElement("settings-maintenance-description", in: window)
        XCTAssertTrue(shownText(description).contains("maintenance.repo"), "説明に、書く設定が出ていない: \(shownText(description))")
        XCTAssertTrue(shownText(description).contains("launchd"), "説明に、登録先が出ていない: \(shownText(description))")
        XCTAssertEqual(registeredRepositories(sandbox), [], "開いただけで登録されている")
        XCTAssertEqual(sandbox.plists(), [], "開いただけで plist が出来ている")

        // 確認でキャンセルすれば、何も起きない。
        pressMaintenanceButton("settings-maintenance-register-\(key)", in: window)
        pressAlertButton(app, title: "キャンセル")
        XCTAssertEqual(registeredRepositories(sandbox), [])
        XCTAssertEqual(sandbox.launchctlCalls(), [])

        // 登録する。
        pressMaintenanceButton("settings-maintenance-register-\(key)", in: window)
        pressAlertButton(app, title: "登録する")
        waitForMaintenanceState(key, containing: "登録済み（裏での取得はしません）", in: window, sandbox: sandbox)
        XCTAssertEqual(registeredRepositories(sandbox).count, 1, "一時の global に 1 つ書かれる")
        XCTAssertEqual(try gitLine(["config", "--local", "--get", "maintenance.prefetch.enabled"]), "false")
        XCTAssertEqual(try gitLine(["config", "--local", "--get", "maintenance.auto"]), "false")
        XCTAssertEqual(sandbox.plists(), [
            "org.git-scm.git.daily.plist", "org.git-scm.git.hourly.plist", "org.git-scm.git.weekly.plist",
        ])
        XCTAssertTrue(sandbox.launchctlCalls().contains { $0.hasPrefix("bootstrap gui/") }, "launchctl の代わりが呼ばれていない")
        XCTAssertFalse(anyElement("settings-maintenance-error", in: window).exists, "失敗の表示が出ている")
        scrollMaintenance(to: "settings-maintenance-scheduler", in: window)
        waitForText(identifier: "settings-maintenance-scheduler", containing: "org.git-scm.git.hourly.plist", in: window)

        // 外す。一覧と、登録で増えた設定が元に戻る。launchd の登録（plist）は残る。
        pressMaintenanceButton("settings-maintenance-unregister-\(key)", in: window)
        pressAlertButton(app, title: "登録を外す")
        waitForText(identifier: "settings-maintenance-state-\(key)", containing: "登録していません", in: window)
        XCTAssertEqual(registeredRepositories(sandbox), [])
        XCTAssertEqual(localMaintenanceSettings(), [], "登録で増えた設定が残っている")
        XCTAssertEqual(sandbox.plists().count, 3, "外しただけで plist が消えた")

        // 止める。plist が消える。
        pressMaintenanceButton("settings-maintenance-stop", in: window)
        pressAlertButton(app, title: "止める")
        waitUntil("plist が消える") { sandbox.plists().isEmpty }
        scrollMaintenance(to: "settings-maintenance-scheduler", in: window)
        waitForText(identifier: "settings-maintenance-scheduler", containing: "ありません", in: window)
        XCTAssertEqual(sandbox.plists(), [])
        XCTAssertTrue(sandbox.launchctlCalls().contains { $0.hasPrefix("bootout gui/") })
    }
}
