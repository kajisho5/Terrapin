import XCTest

// MARK: - ファイル・フォルダを選ぶ対話を通る画面テストで使う道具

extension TerrapinUITestCase {
    /// テストのための一時フォルダ（リポジトリの外）を作って返す。
    func makeSiblingFolder(_ name: String) throws -> URL {
        let url = siblingURL(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// git 以外の道具（unzip・tar）を実行し、終了コードと標準出力を返す。
    func runTool(_ executable: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// テストの git と同じ選び方で決めた git の場所（Homebrew のものがあれば優先する）。
    var preferredGitPath: String {
        let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/git"
    }

    /// アプリが監視フォルダを保存するときと同じ形のパス（シンボリックリンクを解決したもの）。
    func watchedFolderKey(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping
    }
}

/// ファイル・フォルダを選ぶ対話（NSOpenPanel / NSSavePanel）を通る画面を、対話の答えを起動時に渡して操作するテスト。
/// 答えはアプリの `PanelChooser` が受け取り、対話は出ない。名前はすべて架空。
final class PanelUITests: TerrapinUITestCase {
    // MARK: - Export

    /// 保存先の対話をキャンセルすると保存先は空のまま。選び直して zip と tar.gz で書き出すと、
    /// どちらにも追跡中のファイルだけが入り、未追跡のファイルは入らない。
    func testExportWritesZipAndTarGzWithTrackedFilesOnly() throws {
        try commitWorkingFile("struct CartView {}\n", to: "Sources/CartView.swift", message: "Add cart view")
        try write("memo\n", to: "notes.txt")
        XCTAssertEqual(try statusLines(), ["?? notes.txt"], "事前準備: 未追跡が 1 つだけあること")
        let exports = try makeSiblingFolder("exports")
        let zipPath = exports.appendingPathComponent("sample-shop.zip").path
        let tarPath = exports.appendingPathComponent("sample-shop.tar.gz").path

        let app = launchAnsweringPanels(action: "export", panelAnswers: ["", zipPath])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Export — sample-shop")

        let choose = window.buttons["export-choose-destination"]
        let run = window.buttons["export-run"]
        XCTAssertTrue(choose.waitForExistence(timeout: 15))
        XCTAssertTrue(run.waitForExistence(timeout: 10))

        // 1 回目はキャンセル。保存先は決まらず、書き出せない。
        choose.click()
        waitForText(identifier: "export-output-path", containing: "まだ選んでいません", in: window)
        XCTAssertFalse(run.isEnabled, "保存先を選ぶまでは書き出せないこと")

        // 2 回目で zip の保存先を選んで書き出す。
        choose.click()
        waitForText(identifier: "export-output-path", containing: zipPath, in: window)
        waitUntilEnabled(run)
        run.click()
        waitForText(identifier: "export-result", containing: zipPath, in: window, timeout: 60)
        XCTAssertFalse(anyElement("export-error", in: window).exists, "エラーが出ている")

        let zipList = try runTool("/usr/bin/unzip", ["-l", zipPath])
        XCTAssertEqual(zipList.status, 0, "unzip -l が失敗した: \(zipList.output)")
        // unzip -l の行は「大きさ 日付 時刻 名前」。名前が中身の 1 つのフォルダ（sample-shop/）で始まる行だけを拾う。
        let zipEntries = zipList.output.split(separator: "\n").compactMap { line -> String? in
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 4, fields[3].hasPrefix("sample-shop/") else { return nil }
            return String(fields[3])
        }
        XCTAssertEqual(
            zipEntries.filter { !$0.hasSuffix("/") }.sorted(),
            ["sample-shop/README.md", "sample-shop/Sources/CartView.swift"],
            "zip の中身が追跡中のファイルだけになっていない: \(zipList.output)"
        )

        // 形式を tar.gz に変えると、保存先の拡張子も付け替わる。そのまま書き出す。
        chooseSegment("tar.gz", in: window)
        waitForText(identifier: "export-output-path", containing: tarPath, in: window)
        waitUntilEnabled(run)
        run.click()
        waitForText(identifier: "export-result", containing: tarPath, in: window, timeout: 60)

        let tarList = try runTool("/usr/bin/tar", ["tzf", tarPath])
        XCTAssertEqual(tarList.status, 0, "tar tzf が失敗した")
        let tarEntries = tarList.output.split(separator: "\n").map(String.init)
            .filter { $0.hasPrefix("sample-shop/") && !$0.hasSuffix("/") }
        XCTAssertEqual(
            tarEntries.sorted(), ["sample-shop/README.md", "sample-shop/Sources/CartView.swift"],
            "tar.gz の中身が追跡中のファイルだけになっていない: \(tarList.output)"
        )
        XCTAssertEqual(try statusLines(), ["?? notes.txt"], "書き出しで作業ツリーが変わらないこと")
    }

    // MARK: - パッチの作成

    /// 直近 2 コミットを「このコミットから HEAD まで」でパッチにすると、選んだフォルダにパッチが 2 つでき、
    /// 2 コミット前の状態にはどちらも `git apply --check` で当てられる。
    func testCreatePatchWritesTwoPatchesIntoChosenFolder() throws {
        try commitWorkingFile("struct CartView {}\n", to: "CartView.swift", message: "Add cart view")
        try commitWorkingFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment view")
        let firstOfTwo = try gitLine(["rev-parse", "HEAD~1"])
        let patches = try makeSiblingFolder("patches")

        let app = launchAnsweringPanels(action: "create-patch", panelAnswers: [patches.path])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Create Patch — sample-shop")

        chooseSegment("このコミットから HEAD まで", in: window)
        typeText(firstOfTwo, into: window.textFields["create-patch-commit"])

        let choose = window.buttons["create-patch-choose-directory"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.click()
        waitForText(identifier: "create-patch-output-directory", containing: patches.path, in: window)

        let run = window.buttons["create-patch-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()
        waitForText(identifier: "create-patch-result-count", containing: "2 件", in: window, timeout: 60)
        XCTAssertFalse(anyElement("create-patch-error", in: window).exists, "エラーが出ている")

        let files = try FileManager.default.contentsOfDirectory(atPath: patches.path)
            .filter { $0.hasSuffix(".patch") }.sorted()
        XCTAssertEqual(files.count, 2, "パッチが 2 つできていない: \(files)")

        // 2 つのコミットは別々のファイルを足すだけなので、2 コミット前の状態にはどちらのパッチも当てられる。
        try git(["checkout", "-q", "--detach", "HEAD~2"])
        XCTAssertFalse(fileExists("CartView.swift"))
        XCTAssertFalse(fileExists("PaymentView.swift"))
        for file in files {
            try git(["apply", "--check", patches.appendingPathComponent(file).path])
        }
    }

    // MARK: - パッチの適用

    /// README.md を v2 にするパッチを作り、コミットを取り消しておく。パッチのパスを返す。
    private func makeReadmePatch() throws -> String {
        try commitFile("v2\n", to: "README.md", message: "Update readme")
        let folder = try makeSiblingFolder("incoming")
        let path = try gitLine(["format-patch", "-1", "HEAD", "-o", folder.path])
        try git(["reset", "-q", "--hard", "HEAD~1"])
        XCTAssertEqual(try read("README.md"), "v1\n", "事前準備: README.md が元に戻っていること")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path), "事前準備: パッチができていない")
        return path
    }

    /// 作っておいたパッチを選ぶと当てられると表示され、「適用」で作業ツリーに反映される（コミットは作られない）。
    func testApplyPatchUpdatesWorkingTree() throws {
        let patch = try makeReadmePatch()
        let head = try gitLine(["rev-parse", "HEAD"])

        let app = launchAnsweringPanels(action: "apply-patch", panelAnswers: [patch])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Apply Patch — sample-shop")

        let choose = window.buttons["apply-patch-choose"]
        XCTAssertTrue(choose.waitForExistence(timeout: 15))
        waitUntilEnabled(choose)
        choose.click()
        XCTAssertTrue(anyElement("apply-patch-check-ok", in: window).waitForExistence(timeout: 30), "当てられるという確認が出ない")

        let apply = window.buttons["apply-patch-apply"]
        waitUntilEnabled(apply)
        apply.click()
        XCTAssertTrue(anyElement("apply-patch-applied", in: window).waitForExistence(timeout: 30), "適用の結果が出ない")
        XCTAssertFalse(anyElement("apply-patch-error", in: window).exists, "エラーが出ている")

        XCTAssertEqual(try read("README.md"), "v2\n")
        XCTAssertEqual(try statusLines(), [" M README.md"], "作業ツリーにだけ反映されること")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), head, "コミットは作られないこと")
    }

    /// 今の作業ツリーに合わないパッチを選ぶと、当てられない理由が出て「適用」を押せない。何も変わらない。
    func testApplyPatchThatDoesNotFitShowsReasonAndChangesNothing() throws {
        let patch = try makeReadmePatch()
        let head = try commitFile("other\n", to: "README.md", message: "Rewrite readme")

        let app = launchAnsweringPanels(action: "apply-patch", panelAnswers: [patch])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Apply Patch — sample-shop")

        let choose = window.buttons["apply-patch-choose"]
        XCTAssertTrue(choose.waitForExistence(timeout: 15))
        waitUntilEnabled(choose)
        choose.click()
        XCTAssertTrue(anyElement("apply-patch-check-problem", in: window).waitForExistence(timeout: 30), "当てられないという表示が出ない")
        waitUntil("当てられない理由が出る") {
            !self.combinedText(identifier: "apply-patch-check-message", in: window)
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let apply = window.buttons["apply-patch-apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        XCTAssertFalse(apply.isEnabled, "合わないパッチは適用できないこと")
        XCTAssertFalse(anyElement("apply-patch-check-ok", in: window).exists)

        XCTAssertEqual(try read("README.md"), "other\n", "作業ツリーは変わらないこと")
        XCTAssertEqual(try statusLines(), [])
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), head)
    }

    // MARK: - 設定: 監視フォルダ

    /// フォルダを追加すると一覧に出る。入れ子（中・外）と重複は理由が出て追加されない。削除すると一覧から消える。
    /// （`--ui-test` の起動では設定はテスト専用の保存先に入り、起動のたびに空になる）
    func testSettingsWatchedFoldersAddRejectAndRemove() throws {
        let shop = try makeSiblingFolder("watched-shop")
        let inner = try makeSiblingFolder("watched-shop/Sources")
        let other = try makeSiblingFolder("watched-other")
        let shopKey = watchedFolderKey(shop)
        let otherKey = watchedFolderKey(other)

        // 順に: 追加できる / 中にある / 重複 / 中に含む（一時フォルダ全体）/ 追加できる
        let app = launchAnsweringPanels(
            action: "settings", panelAnswers: [shop.path, inner.path, shop.path, base.path, other.path]
        )
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Terrapin 設定")
        chooseSettingsTab("フォルダ", in: window)

        let add = window.buttons["settings-folders-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "「フォルダを追加…」が見つからない")
        XCTAssertFalse(anyElement("settings-folder-\(shopKey)", in: window).exists, "テスト専用の保存先が空で始まっていない")

        add.click()
        XCTAssertTrue(anyElement("settings-folder-\(shopKey)", in: window).waitForExistence(timeout: 15), "追加したフォルダが一覧に出ない")
        XCTAssertFalse(anyElement("settings-folders-message", in: window).exists, "追加できたのに注意が出ている")

        add.click()
        waitForText(identifier: "settings-folders-message", containing: "の中にあるため追加できません", in: window)
        XCTAssertFalse(anyElement("settings-folder-\(watchedFolderKey(inner))", in: window).exists, "入れ子のフォルダが追加された")

        add.click()
        waitForText(identifier: "settings-folders-message", containing: "すでに追加されています。", in: window)

        add.click()
        waitForText(identifier: "settings-folders-message", containing: "を中に含むため追加できません", in: window)
        XCTAssertFalse(anyElement("settings-folder-\(watchedFolderKey(base))", in: window).exists, "外側のフォルダが追加された")

        add.click()
        XCTAssertTrue(anyElement("settings-folder-\(otherKey)", in: window).waitForExistence(timeout: 15), "2 つ目のフォルダが一覧に出ない")
        waitUntilGone(anyElement("settings-folders-message", in: window), timeout: 10)

        let remove = identified("settings-folder-remove-\(shopKey)", in: window.buttons)
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "削除のボタンが見つからない")
        remove.click()
        waitUntilGone(anyElement("settings-folder-\(shopKey)", in: window))
        XCTAssertTrue(anyElement("settings-folder-\(otherKey)", in: window).exists, "削除していないフォルダまで消えた")
    }

    /// 同期アプリのフォルダ（ここではテスト用のホームの `Library/CloudStorage/Dropbox`）の中を追加すると、
    /// その行にだけ重なりの注意が出る。ふつうのフォルダには出ない。
    /// （本物のホームの同期フォルダに触らないよう、`TERRAPIN_UITEST_SYNC_HOME` で判定に使うホームを一時フォルダに変える）
    func testSettingsWatchedFolderInsideSyncFolderShowsNote() throws {
        let home = try makeSiblingFolder("sync-home")
        let synced = try makeSiblingFolder("sync-home/Library/CloudStorage/Dropbox/sample-shop")
        let plain = try makeSiblingFolder("watched-plain")
        let syncedKey = watchedFolderKey(synced)
        let plainKey = watchedFolderKey(plain)

        let app = launchAnsweringPanels(
            action: "settings", panelAnswers: [synced.path, plain.path],
            extraEnvironment: ["TERRAPIN_UITEST_SYNC_HOME": home.path]
        )
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Terrapin 設定")
        chooseSettingsTab("フォルダ", in: window)

        let add = window.buttons["settings-folders-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "「フォルダを追加…」が見つからない")

        add.click()
        XCTAssertTrue(anyElement("settings-folder-\(syncedKey)", in: window).waitForExistence(timeout: 15), "追加したフォルダが一覧に出ない")
        waitForText(identifier: "settings-folder-sync-note-\(syncedKey)", containing: "同期アプリ（Dropbox）のフォルダの中です。", in: window)
        waitForText(identifier: "settings-folder-sync-note-\(syncedKey)", containing: "ショートカットメニュー", in: window)
        XCTAssertFalse(anyElement("settings-folders-message", in: window).exists, "追加できたのに注意が出ている")

        add.click()
        XCTAssertTrue(anyElement("settings-folder-\(plainKey)", in: window).waitForExistence(timeout: 15), "2 つ目のフォルダが一覧に出ない")
        XCTAssertFalse(anyElement("settings-folder-sync-note-\(plainKey)", in: window).exists, "同期フォルダの外なのに注意が出ている")
        XCTAssertTrue(anyElement("settings-folder-sync-note-\(syncedKey)", in: window).exists, "1 つ目の注意が消えた")
    }

    // MARK: - 設定: git の場所

    /// 実行できないファイルを選ぶと理由が出て保存されない（使用中の git は変わらない）。
    /// 正しい git を選ぶと理由が消え、その git が使われてバージョンが出る。
    func testSettingsGitLocationRejectsNonExecutableAndAcceptsGit() throws {
        let notGit = siblingURL("not-git.txt")
        try "plain text\n".write(to: notGit, atomically: true, encoding: .utf8)
        XCTAssertFalse(FileManager.default.isExecutableFile(atPath: notGit.path), "事前準備: 実行できないファイルであること")
        let gitPath = preferredGitPath
        let expectedVersion = try expectedGitVersion(gitPath)

        let app = launchAnsweringPanels(action: "settings", panelAnswers: [notGit.path, gitPath])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Terrapin 設定")
        chooseSettingsTab("Git", in: window)

        let effective = anyElement("settings-git-effective-path", in: window)
        XCTAssertTrue(effective.waitForExistence(timeout: 30), "使用中の git が出ない")
        let before = shownText(effective)
        let choose = window.buttons["settings-git-choose"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10))

        choose.click()
        waitForText(identifier: "settings-git-path-problem", containing: "は実行できません", in: window)
        XCTAssertTrue(shownText(anyElement("settings-git-path-problem", in: window)).contains(notGit.path))
        XCTAssertEqual(shownText(effective), before, "実行できないファイルが使われるようになった")

        choose.click()
        waitUntilGone(anyElement("settings-git-path-problem", in: window))
        waitForText(identifier: "settings-git-effective-path", containing: gitPath, in: window)
        let input = window.textFields["settings-git-path-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        XCTAssertEqual(input.value as? String, gitPath, "選んだ git が入力欄に入っていない")
        waitUntil("git のバージョン \(expectedVersion) が出る") {
            self.combinedText(identifier: "settings-git-version", in: window).contains(expectedVersion)
        }
    }

    /// `git --version` の数字の部分（例: 2.47.1）。アプリの表示（主・副・修正の 3 つ）と同じ形にする。
    private func expectedGitVersion(_ gitPath: String) throws -> String {
        let result = try runTool(gitPath, ["--version"])
        XCTAssertEqual(result.status, 0)
        let words = result.output.split(separator: " ").map(String.init)
        guard words.count >= 3 else {
            XCTFail("git --version の出力を読めない: \(result.output)")
            return ""
        }
        let numbers = words[2].split(separator: ".").prefix(3).map { part in String(part.prefix { character in character.isNumber }) }
        return numbers.joined(separator: ".")
    }

    // MARK: - Repository Browser の書き出し

    /// ファイルを 1 つ、選んだ保存先へ書き出す。中身は表示中のコミットのもの（作業ツリーの書きかけではない）。
    func testRepoBrowserExportsFileToChosenLocation() throws {
        try commitWorkingFile("struct PaymentView {}\n", to: "Sources/PaymentView.swift", message: "Add payment view")
        try write("struct PaymentView { let draft = true }\n", to: "Sources/PaymentView.swift")
        let destination = try makeSiblingFolder("exported").appendingPathComponent("PaymentView.swift")

        let app = launchAnsweringPanels(action: "repo-browser", panelAnswers: [destination.path])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Repository Browser — sample-shop")

        let disclosure = window.buttons["repo-browser-disclosure-Sources"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 30), "Sources がツリーに出ない")
        disclosure.click()
        let fileRow = anyElement("repo-browser-row-Sources/PaymentView.swift", in: window)
        XCTAssertTrue(fileRow.waitForExistence(timeout: 30), "フォルダを開いても中のファイルが出ない")
        fileRow.click()
        waitForText(anyElement("repo-browser-preview-path", in: window), equals: "Sources/PaymentView.swift")

        let export = window.buttons["repo-browser-export"]
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        waitUntilEnabled(export)
        export.click()
        waitForText(identifier: "repo-browser-export-result", containing: destination.path, in: window, timeout: 60)
        XCTAssertFalse(anyElement("repo-browser-export-error", in: window).exists, "エラーが出ている")

        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "struct PaymentView {}\n", "コミットの中身で書き出されていない")
        XCTAssertEqual(try statusLines(), [" M Sources/PaymentView.swift"], "作業ツリーは変わらないこと")
    }

    // MARK: - Request Pull の保存

    /// 作った依頼文を「ファイルに保存…」で選んだ場所に保存すると、保存した旨が出て、ファイルに依頼文が入る。
    func testRequestPullSavesMessageToChosenFile() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        let origin = siblingURL("sample-shop-origin.git")
        try git(["init", "--bare", "-b", "main", origin.path])
        try git(["remote", "add", "origin", origin.path])
        try git(["push", "-u", "origin", "main"])
        try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        let head = try commitFile("struct Receipt {}\n", to: "Receipt.swift", message: "Add receipt")
        try git(["push", "origin", "main"])
        XCTAssertEqual(try gitLine(["-C", origin.path, "rev-parse", "main"]), head, "事前準備: Push されていない")
        let destination = try makeSiblingFolder("requests").appendingPathComponent("request-pull.txt")

        let app = launchAnsweringPanels(action: "request-pull", panelAnswers: [destination.path])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Request Pull — sample-shop")

        let startField = window.textFields["request-pull-start"]
        XCTAssertTrue(startField.waitForExistence(timeout: 15))
        waitUntil("開始点の既定が入る") { self.shownText(startField).contains(head) }
        replaceText(first, in: startField)
        replaceText(origin.path, in: window.textFields["request-pull-url"])
        waitForText(identifier: "request-pull-end", containing: "main", in: window)

        let generate = window.buttons["request-pull-generate"]
        XCTAssertTrue(generate.waitForExistence(timeout: 10))
        waitUntilEnabled(generate)
        generate.click()
        waitForText(identifier: "request-pull-text", containing: "The following changes since commit \(first)", in: window, timeout: 60)

        let save = window.buttons["request-pull-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.click()
        waitForText(identifier: "request-pull-notice", containing: "保存しました", in: window)

        let saved = try String(contentsOf: destination, encoding: .utf8)
        XCTAssertTrue(saved.hasPrefix("The following changes since commit \(first)"), "保存した中身が依頼文でない: \(saved)")
        XCTAssertTrue(saved.contains(origin.path), "保存した依頼文に URL が無い: \(saved)")
        XCTAssertTrue(saved.contains("Add payment") && saved.contains("Add receipt"), "保存した依頼文に変更の要約が無い: \(saved)")
    }

    // MARK: - Clone の保存先

    /// 保存先の親フォルダを対話で選び直すと入力欄に入り、Clone はそのフォルダの中に作られる。
    func testCloneIntoParentFolderChosenInPanel() throws {
        let workspace = try makeSiblingFolder("workspace")
        let clones = try makeSiblingFolder("clones")
        let head = try gitLine(["rev-parse", "HEAD"])

        let app = launchAnsweringPanels(action: "clone", panelAnswers: [clones.path], target: workspace)
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Clone")

        let parentField = window.textFields["clone-parent-path"]
        XCTAssertTrue(parentField.waitForExistence(timeout: 15))
        waitUntil("保存先の既定はショートカットメニューを開いたフォルダ") { self.shownText(parentField).contains("workspace") }

        let choose = window.buttons["clone-choose-parent"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.click()
        waitUntil("選んだフォルダが保存先に入る") { self.shownText(parentField).contains(clones.path) }

        replaceFieldText(repo.path, in: window.textFields["clone-url"])
        replaceFieldText("cloned-shop", in: window.textFields["clone-folder-name"])
        let cloneButton = window.buttons["clone-button"]
        XCTAssertTrue(cloneButton.waitForExistence(timeout: 10))
        waitUntilEnabled(cloneButton)
        cloneButton.click()

        let cloned = clones.appendingPathComponent("cloned-shop")
        XCTAssertTrue(window.buttons["clone-reveal-button"].waitForExistence(timeout: 60), "Clone が終わらない")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloned.appendingPathComponent(".git").path), "選んだフォルダの中にできていない")
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("cloned-shop").path), "元の保存先に作られた")
        XCTAssertEqual(try gitLine(["-C", cloned.path, "rev-parse", "HEAD"]), head)
    }

    // MARK: - Worktree の場所

    /// 置き場所の親フォルダを対話で選んで「新しいブランチ」で作ると、そのフォルダの中にワークツリーができる。
    func testWorktreeCreatedInParentFolderChosenInPanel() throws {
        let parent = try makeSiblingFolder("worktrees")
        let folderName = "sample-shop-feature-payment"

        let app = launchAnsweringPanels(action: "worktrees", panelAnswers: [parent.path])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Worktrees — sample-shop")

        let toggle = window.buttons["worktree-create-toggle"]
        waitUntilEnabled(toggle)
        toggle.click()
        chooseSegment("新しいブランチ", in: window)
        typeText("feature/payment", into: window.textFields["worktree-new-branch"])

        let choose = window.buttons["worktree-choose-parent"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.click()
        let parentField = window.textFields["worktree-parent-path"]
        XCTAssertTrue(parentField.waitForExistence(timeout: 10))
        waitUntil("選んだフォルダが置き場所に入る") { self.shownText(parentField).contains(parent.path) }

        let createButton = window.buttons["worktree-create-button"]
        XCTAssertTrue(createButton.waitForExistence(timeout: 10))
        waitUntilEnabled(createButton)
        createButton.click()

        waitUntil("選んだフォルダの中にワークツリーが登録される") {
            guard let list = try? self.git(["worktree", "list", "--porcelain"]) else { return false }
            return list.split(separator: "\n").contains { $0.hasPrefix("worktree ") && $0.hasSuffix("/worktrees/" + folderName) }
        }
        let created = parent.appendingPathComponent(folderName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: created.appendingPathComponent("README.md").path), "選んだフォルダに展開されていない")
        XCTAssertFalse(FileManager.default.fileExists(atPath: siblingURL(folderName).path), "既定の置き場所に作られた")
        XCTAssertEqual(try gitLine(["-C", created.path, "rev-parse", "--abbrev-ref", "HEAD"]), "feature/payment")
        XCTAssertEqual(try currentBranch(), "main", "元のワークツリーのブランチは変わらないこと")
    }
}
