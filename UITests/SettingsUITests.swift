import XCTest

/// 設定画面（タブの切り替え・バッジ・画面の明るさ・Git の利用者設定・フック）と、
/// 登録したフックが Commit で実際に動くことを、画面を操作して確かめるテスト。名前はすべて架空。
///
/// 実機の設定を汚さないための決まり:
/// - バッジと画面の明るさは、`--ui-test` のときはテスト専用の保存先（`Preferences.defaults`。起動のたびに空になる）に
///   保存される。テストはその保存先を `defaults` で読んで確かめる。念のため、終わったら元の値へ戻す。
/// - Git の利用者設定は、`GIT_CONFIG_GLOBAL` で一時ファイルを global の設定として使わせる（git 2.32 以降）。
///   アプリは起動時の環境変数をそのまま git に渡す（`LoginEnvironment.merge` が差し替えるのは PATH と SSH_AUTH_SOCK だけ）。
/// - フックの登録は、`TERRAPIN_UITEST_HOOKS_PATH`（`HooksModel.uiTestStorePathKey`）で一時ファイルに保存させる。
final class SettingsUITests: TerrapinUITestCase {
    /// `--ui-test` のときにアプリが使う、テスト専用の保存先の名前（`Preferences.defaults` と同じ決め方）。
    private let defaultsDomain = "com.seventh-well.terrapin.ui-test-preferences"
    private let windowTitle = "Terrapin 設定"

    // MARK: - 道具

    private func openSettings(extraEnvironment: [String: String] = [:]) -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "settings", extraEnvironment: extraEnvironment)
        return (app, waitForWindow(app, title: windowTitle))
    }

    /// 設定画面のタブを選ぶ。macOS のタブは radioButton として見えることが多いので、順に探す。
    private func selectSettingsTab(_ title: String, in window: XCUIElement) {
        let candidates = [
            window.tabGroups.firstMatch.radioButtons[title],
            window.radioButtons[title],
            window.tabs[title],
            window.buttons[title],
        ]
        for candidate in candidates where candidate.waitForExistence(timeout: 3) {
            candidate.click()
            return
        }
        XCTFail("設定画面のタブ「\(title)」が見つからない")
    }

    /// 識別子の付いたスイッチ・チェックボックス（Form の中の Toggle は環境で種類が変わる）。
    private func settingsToggle(_ identifier: String, in window: XCUIElement) -> XCUIElement {
        let switchElement = window.switches[identifier].firstMatch
        if switchElement.waitForExistence(timeout: 5) { return switchElement }
        let checkBox = window.checkBoxes[identifier].firstMatch
        if checkBox.waitForExistence(timeout: 2) { return checkBox }
        let element = anyElement(identifier, in: window)
        XCTAssertTrue(element.waitForExistence(timeout: 2), "切り替え \(identifier) が見つからない")
        return element
    }

    /// メニュー型の Picker（popUpButton）を開いて項目を選ぶ。
    private func pickMenuItem(_ title: String, from identifier: String, in window: XCUIElement, app: XCUIApplication) {
        var picker = window.popUpButtons[identifier].firstMatch
        if !picker.waitForExistence(timeout: 10) {
            picker = anyElement(identifier, in: window)
        }
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "選択肢 \(identifier) が見つからない")
        picker.click()
        let inPicker = picker.menuItems[title].firstMatch
        let item = inPicker.waitForExistence(timeout: 3) ? inPicker : app.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "\(identifier) のメニューに「\(title)」が出ない")
        item.click()
    }

    /// `/usr/bin/defaults` を実行する（アプリの設定はアプリとは別のプロセスから読み書きする）。
    @discardableResult
    private func runDefaults(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            XCTFail("defaults を起動できない: \(error)")
            return (-1, "")
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 保存されている値。無ければ nil。
    private func storedDefault(_ key: String) -> String? {
        let result = runDefaults(["read", defaultsDomain, key])
        return result.status == 0 ? result.output : nil
    }

    /// 真偽値の設定。`defaults read` は 1 / 0 で出す。無ければ nil。
    private func storedBool(_ key: String) -> Bool? {
        storedDefault(key).map { $0 == "1" }
    }

    private enum DefaultsType { case bool, string }

    /// いまの設定を控え、テストの終わり（アプリを閉じた後）に元へ戻す。無かった項目は消す。
    private func preserveDefaults(_ keys: [(String, DefaultsType)]) {
        let saved = keys.map { (key: $0.0, kind: $0.1, value: storedDefault($0.0)) }
        addTeardownBlock { [weak self] in
            guard let self else { return }
            for item in saved {
                guard let value = item.value else {
                    self.runDefaults(["delete", self.defaultsDomain, item.key])
                    continue
                }
                switch item.kind {
                case .bool:
                    self.runDefaults(["write", self.defaultsDomain, item.key, "-bool", value == "1" ? "YES" : "NO"])
                case .string:
                    self.runDefaults(["write", self.defaultsDomain, item.key, "-string", value])
                }
                XCTAssertEqual(self.storedDefault(item.key), value, "設定 \(item.key) を元に戻せなかった")
            }
        }
    }

    // MARK: - タブ

    /// 5 つのタブを順に選ぶと、それぞれの中身が出る。
    func testTabsSwitchContents() throws {
        let (app, window) = openSettings()
        defer { app.terminate() }

        let expectations: [(tab: String, identifier: String)] = [
            ("フォルダ", "settings-folders-add"),
            ("バッジ", "settings-propagate-untracked"),
            ("Git", "settings-git-user-name"),
            ("フック", "settings-hook-add"),
            ("一般", "settings-appearance"),
        ]
        for item in expectations {
            selectSettingsTab(item.tab, in: window)
            XCTAssertTrue(anyElement(item.identifier, in: window).waitForExistence(timeout: 15), "「\(item.tab)」タブの中身（\(item.identifier)）が出ない")
        }
    }

    // MARK: - バッジ

    /// 「未追跡を親フォルダに伝える」「無視されたファイルのバッジ」を切り替えると、そのたびに設定へ保存される。
    func testBadgeTogglesAreSaved() throws {
        preserveDefaults([("propagateUntracked", .bool), ("showIgnoredBadge", .bool)])
        let (app, window) = openSettings()
        defer { app.terminate() }
        selectSettingsTab("バッジ", in: window)

        for (identifier, key) in [("settings-propagate-untracked", "propagateUntracked"), ("settings-show-ignored-badge", "showIgnoredBadge")] {
            // 保存されていなければ既定は on（Preferences の既定）。
            let before = storedBool(key) ?? true
            let toggle = settingsToggle(identifier, in: window)
            toggle.click()
            waitUntil("\(key) が \(!before) で保存される") { self.storedBool(key) == !before }
            toggle.click()
            waitUntil("\(key) が \(before) に戻る") { self.storedBool(key) == before }
        }
    }

    // MARK: - 画面の明るさ

    /// 画面の明るさを ダーク → ライト → Mac に合わせる と選ぶと、そのたびに設定へ保存される。
    func testAppearanceChoiceIsSaved() throws {
        preserveDefaults([("appearance", .string)])
        let (app, window) = openSettings()
        defer { app.terminate() }
        selectSettingsTab("一般", in: window)

        for (title, value) in [("ダーク", "dark"), ("ライト", "light"), ("Mac の設定に合わせる", "system")] {
            pickMenuItem(title, from: "settings-appearance", in: window, app: app)
            waitUntil("画面の明るさが \(value) で保存される") { self.storedDefault("appearance") == value }
        }
    }

    // MARK: - Git の利用者設定

    /// global の設定（一時ファイル）の値が入力欄に出て、変えたときだけ「保存」が押せ、保存すると変えた項目だけが書き換わる。
    /// 空欄（未設定）にした core.autocrlf は設定から消える。
    func testGitUserSettingsLoadAndSave() throws {
        let config = siblingURL("global.gitconfig")
        try """
        [user]
        \tname = Test User
        \temail = test@example.invalid
        [init]
        \tdefaultBranch = main
        [pull]
        \trebase = false
        [core]
        \tautocrlf = input
        [alias]
        \tst = status
        """.write(to: config, atomically: true, encoding: .utf8)
        func value(_ key: String) throws -> String {
            try gitLine(["config", "--file", config.path, "--get", key])
        }

        let (app, window) = openSettings(extraEnvironment: ["GIT_CONFIG_GLOBAL": config.path])
        defer { app.terminate() }
        selectSettingsTab("Git", in: window)

        let name = window.textFields["settings-git-user-name"]
        waitForText(name, equals: "Test User")
        waitForText(window.textFields["settings-git-user-email"], equals: "test@example.invalid")
        waitForText(window.textFields["settings-git-default-branch"], equals: "main")
        waitForText(window.popUpButtons["settings-git-pull-rebase"], equals: "merge")
        waitForText(window.popUpButtons["settings-git-autocrlf"], equals: "input")

        let save = window.buttons["settings-git-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled, "何も変えていないあいだは保存を押せないこと")

        replaceText("Kana Sample", in: name)
        waitUntilEnabled(save)
        pickMenuItem("rebase", from: "settings-git-pull-rebase", in: window, app: app)
        pickMenuItem("未設定", from: "settings-git-autocrlf", in: window, app: app)
        save.click()

        waitForText(anyElement("settings-git-save-message", in: window), equals: "保存しました。")
        XCTAssertEqual(try value("user.name"), "Kana Sample")
        XCTAssertEqual(try value("user.email"), "test@example.invalid", "変えていない項目はそのまま")
        XCTAssertEqual(try value("init.defaultBranch"), "main")
        XCTAssertEqual(try value("pull.rebase"), "true")
        XCTAssertFalse(gitSucceeds(["config", "--file", config.path, "--get", "core.autocrlf"]), "未設定にした項目は消えること")
        XCTAssertEqual(try value("alias.st"), "status", "画面に無い項目は変わらないこと")

        // 保存した値を読み直すので、また「変更なし」に戻る。
        let disabled = expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: save)
        wait(for: [disabled], timeout: 15)
    }

    // MARK: - フック（登録の画面）

    /// 実行できるシェルスクリプトを一時フォルダに書く。
    private func writeHookScript(_ name: String, body: String) throws -> URL {
        let folder = siblingURL("hooks")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private var hookStore: URL { siblingURL("hooks/hooks.json") }

    /// 保存されたフックの登録（`ClientHookStore` の JSON）。ファイルが無ければ nil。
    private func storedHooks() throws -> [[String: Any]]? {
        guard let data = try? Data(contentsOf: hookStore) else { return nil }
        let document = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(document["hooks"] as? [[String: Any]], "hooks.json の形が違う")
    }

    /// 1 件だけ登録されていて、`check` を満たすまで待つ。
    private func waitForSingleHook(_ description: String, _ check: @escaping ([String: Any]) -> Bool) {
        waitUntil(description) {
            guard let hooks = try? self.storedHooks(), hooks.count == 1 else { return false }
            return check(hooks[0])
        }
    }

    /// フックを追加（種類・対象フォルダ・実行ファイル・引数・待つ／止める）、編集、有効の切り替え、削除（確認つき）する。
    /// 保存先はテストが指定した一時ファイルで、利用者の hooks.json には書かない。
    func testHooksAddEditToggleAndDelete() throws {
        let script = try writeHookScript("check.sh", body: "exit 0")
        let (app, window) = openSettings(extraEnvironment: ["TERRAPIN_UITEST_HOOKS_PATH": hookStore.path])
        defer { app.terminate() }
        selectSettingsTab("フック", in: window)
        waitForText(identifier: "settings-hook-store-path", containing: hookStore.path, in: window, timeout: 15)

        // 追加。入力が足りないあいだは理由が出て、保存を押せない。
        let add = window.buttons["settings-hook-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.click()
        let save = window.buttons["settings-hook-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "追加のシートが開かない")
        XCTAssertFalse(save.isEnabled)
        waitForText(identifier: "settings-hook-problem", containing: "対象のフォルダ", in: window)

        pickMenuItem("Push の前（pre-push）", from: "settings-hook-kind", in: window, app: app)
        typeText(repo.path, into: window.textFields["settings-hook-repository"])
        typeText(script.path, into: window.textFields["settings-hook-executable"])
        typeText("--strict", into: window.textViews["settings-hook-arguments"])
        settingsToggle("settings-hook-aborts", in: window).click()
        waitUntilEnabled(save)
        save.click()

        waitForSingleHook("追加したフックが保存される") { hook in
            hook["kind"] as? String == "pre-push" && hook["repositoryPath"] as? String == self.repo.path
                && hook["executable"] as? String == script.path && hook["arguments"] as? [String] == ["--strict"]
                && hook["waitsForCompletion"] as? Bool == true && hook["abortsOnFailure"] as? Bool == true
                && hook["isEnabled"] as? Bool == true
        }
        let id = try XCTUnwrap(try storedHooks()?.first?["id"] as? String)
        XCTAssertTrue(anyElement("settings-hook-row-check.sh", in: window).waitForExistence(timeout: 10), "一覧に行が出ない")

        // 編集: 引数を入れ替え、「終わるまで待つ」を外す（待たないフックは止めない扱いになる）。
        // 引数の欄で改行を打つと、シートの既定のボタン（保存）が押されることがあるので、1 行だけにする。
        let edit = window.buttons["settings-hook-edit-check.sh"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.click()
        XCTAssertTrue(save.waitForExistence(timeout: 10), "編集のシートが開かない")
        waitForText(window.textViews["settings-hook-arguments"], equals: "--strict")
        replaceText("--quick", in: window.textViews["settings-hook-arguments"])
        settingsToggle("settings-hook-waits", in: window).click()
        waitUntilEnabled(save)
        save.click()
        waitForSingleHook("編集した内容が同じ登録に保存される") { hook in
            hook["id"] as? String == id && hook["arguments"] as? [String] == ["--quick"]
                && hook["waitsForCompletion"] as? Bool == false && hook["abortsOnFailure"] as? Bool == false
        }

        // 有効の切り替え。
        settingsToggle("settings-hook-enabled-check.sh", in: window).click()
        waitForSingleHook("無効にしたことが保存される") { $0["id"] as? String == id && $0["isEnabled"] as? Bool == false }

        // 削除は確認してから。
        let delete = anyElement("settings-hook-delete-check.sh", in: window)
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        delete.click()
        pressAlertButton(app, title: "削除", excluding: "settings-hook-delete-check.sh")
        waitUntil("登録が空になる") { (try? self.storedHooks())?.isEmpty == true }
        waitUntilGone(anyElement("settings-hook-row-check.sh", in: window))
        XCTAssertTrue(FileManager.default.fileExists(atPath: script.path), "実行ファイルは消えないこと")
    }

    // MARK: - フック（Commit で実際に動く）

    /// Commit 画面が、フックの登録をテスト用の保存先（`TERRAPIN_UITEST_HOOKS_PATH`）から読むか。
    ///
    /// いまの Commit 画面は、作るとき（AppDelegate+Dialogs.swift の `CommitWindowModel(root:runner:queue:)`）に保存先を渡されず、
    /// 既定の `ClientHookGate.defaultStorePath`（利用者の hooks.json）を読む。テストが利用者の hooks.json を書き換えないよう、
    /// そこで `hookStorePath: HooksModel.storePath` を渡すようになるまで、次の 2 つは実行しない。渡すようにしたら true にする。
    private static let commitWindowReadsTestHookStore = true
    private static let commitHookSkipReason = "Commit 画面がフックの保存先をテスト用に切り替えられない（AppDelegate+Dialogs.swift で hookStorePath を渡す必要がある）ため"

    /// フックの登録を直接書く（画面での登録は testHooksAddEditToggleAndDelete で確かめている）。
    private func storeHook(kind: String, executable: URL, arguments: [String], abortsOnFailure: Bool) throws {
        let hook: [String: Any] = [
            "id": UUID().uuidString, "kind": kind, "repositoryPath": repo.path, "executable": executable.path,
            "arguments": arguments, "waitsForCompletion": true, "abortsOnFailure": abortsOnFailure, "isEnabled": true,
        ]
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "hooks": [hook]])
        try data.write(to: hookStore)
    }

    /// Commit 画面でメッセージを入れて Commit を押す。
    private func commitFromWindow(_ app: XCUIApplication, message text: String) -> XCUIElement {
        let window = waitForWindow(app, title: "Commit — sample-shop")
        let message = window.textViews["commit-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 15))
        message.click()
        message.typeText(text)
        let commitButton = window.buttons["commit-button"]
        waitUntilEnabled(commitButton)
        commitButton.click()
        return window
    }

    /// 失敗して止める pre-commit フックがあると、コミットされず、画面に理由（フックの出力）が出る。
    func testFailingPreCommitHookStopsCommitAndShowsReason() throws {
        try XCTSkipUnless(Self.commitWindowReadsTestHookStore, Self.commitHookSkipReason)
        let script = try writeHookScript("reject.sh", body: "echo 'payment check failed' >&2\nexit 3")
        try storeHook(kind: "pre-commit", executable: script, arguments: [], abortsOnFailure: true)
        try write("v2\n", to: "README.md")
        let head = try gitLine(["rev-parse", "HEAD"])

        let app = launch(action: "commit", extraEnvironment: ["TERRAPIN_UITEST_HOOKS_PATH": hookStore.path])
        defer { app.terminate() }
        let window = commitFromWindow(app, message: "Update readme")

        // Commit 画面のエラー欄には識別子が無いので、表示文字で探す（下の欄だけに出る文言）。
        let reason = window.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "payment check failed", "payment check failed")).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 30), "フックの出力が画面に出ない")
        XCTAssertTrue(shownText(reason).contains("フックが失敗したため"), "止めた理由が出ない: \(shownText(reason))")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), head, "コミットされてはいけない")
        XCTAssertEqual(try statusLines(), [" M README.md"])
        XCTAssertTrue(window.exists, "画面は閉じないこと")
    }

    /// 成功する pre-commit フックには、登録した引数のあとに「対象ファイルの一覧のファイル」「メッセージのファイル」「作業フォルダ」が渡り、
    /// 一覧にはコミットするファイルが 1 行ずつ入る。コミットはされる。
    func testPreCommitHookReceivesTargetFiles() throws {
        try XCTSkipUnless(Self.commitWindowReadsTestHookStore, Self.commitHookSkipReason)
        let arguments = siblingURL("hooks/arguments.txt")
        let files = siblingURL("hooks/files.txt")
        let message = siblingURL("hooks/message.txt")
        let script = try writeHookScript("record.sh", body: """
        printf '%s\\n' "$@" > '\(arguments.path)'
        cat "$2" > '\(files.path)'
        cat "$3" > '\(message.path)'
        """)
        try storeHook(kind: "pre-commit", executable: script, arguments: ["--strict"], abortsOnFailure: true)
        try write("v2\n", to: "README.md")

        let app = launch(action: "commit", extraEnvironment: ["TERRAPIN_UITEST_HOOKS_PATH": hookStore.path])
        defer { app.terminate() }
        let window = commitFromWindow(app, message: "Update readme")
        waitUntilGone(window)

        XCTAssertEqual(try gitLine(["log", "-1", "--format=%s"]), "Update readme")
        let received = try String(contentsOf: arguments, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(received.count, 4, "登録した引数 1 つ + 自動で付く 3 つ: \(received)")
        XCTAssertEqual(received.first, "--strict")
        XCTAssertEqual(received.last, repo.standardizedFileURL.resolvingSymlinksInPath().path, "最後は作業フォルダ")
        XCTAssertEqual(try String(contentsOf: files, encoding: .utf8), "README.md\n", "対象ファイルの一覧")
        XCTAssertEqual(
            try String(contentsOf: message, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), "Update readme",
            "メッセージのファイル"
        )
    }
}
