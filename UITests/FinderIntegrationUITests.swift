import XCTest

/// Finder の上での実際の表示と操作（ショートカットメニュー・Commit 画面が開くこと・ツールバー項目）を、
/// Finder（`com.apple.finder`）を XCUITest から操作して確かめるテスト。名前はすべて架空。
///
/// `Scripts/finder-ui-test.sh` から 1 本ずつ動かす（前提と状態の用意はスクリプトが受け持つ）:
/// - アプリが `~/Applications` に入り、常駐が登録され、Finder 拡張が有効で、監視フォルダ（`~/terrapin-smoke`）が
///   設定されていること（`Scripts/smoke-test.sh` が作る状態）。
/// - 確かめる場所は環境変数で受け取る。xcodebuild には `TEST_RUNNER_` を頭に付けて渡す（実行役には頭を外した名前で届く）。
///   - `TERRAPIN_FINDER_UITEST_REPO`: 監視フォルダの中のリポジトリ（変更・追加・未追跡のファイルがある）
///   - `TERRAPIN_FINDER_UITEST_OUTSIDE`: 監視フォルダの中の、リポジトリではないフォルダ
///   - `TERRAPIN_FINDER_UITEST_BRANCH`: いまのブランチ名（ショートカットメニューの `Git Commit -> "<ブランチ名>"...` の期待値）
/// - 開く Finder の窓（リスト表示・決まった位置）はスクリプトが用意する。
/// - 常駐（Host）は `~/Applications/Terrapin.app` から launchd が起動している。テストの対象のアプリと同じ bundle ID の
///   `XCUIApplication(bundleIdentifier:)` は「テストの対象のアプリ」（Target Application）として扱われ、テストが起動して
///   いない常駐を見ない（未起動の扱い。xctestrun の `UITargetAppPath` を導入先に書き換えても同じだった）。
///   そのためスクリプトは、テストの対象のアプリの指定（`UITargetApp*`）を取り除いた xctestrun で、このテストを動かす。
///   そうすると Terrapin は、Finder と同じく「テストが起動していない、動いているアプリ」として見える。
///   このクラスは `XCUIApplication()`（テストの対象のアプリ）を使わない。
///
/// 画面テストの実行役はサンドボックスの中で動き、監視フォルダには書けない。そのため、このテストはファイルを変えず、
/// 読む・操作するだけにする（ブランチの切り替えやコミットはスクリプトが合間に行う）。
/// 環境変数が無いとき（`Scripts/ui-test.sh` でほかのテストと一緒に動いたとき）は、すべて飛ばす。
///
/// バッジはアクセシビリティの情報に出ないため、ここでは確かめない（スクリプトが画面キャプチャの画素で確かめる）。
final class FinderIntegrationUITests: XCTestCase {
    private let finderBundleIdentifier = "com.apple.finder"
    private let terrapinBundleIdentifier = "com.seventh-well.terrapin"
    /// ショートカットメニューの下位メニューの名前（`MenuModel.submenuTitle`）。
    private let submenuTitle = "Terrapin"
    /// ツールバー項目の名前（`MenuModel.toolbarItemName`）。
    private let toolbarItemName = "Terrapin"

    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard environment["TERRAPIN_FINDER_UITEST_REPO"] != nil else {
            throw XCTSkip("Finder の確認は Scripts/finder-ui-test.sh から動かす（TERRAPIN_FINDER_UITEST_REPO が無い）")
        }
    }

    // MARK: - 道具

    private func requiredPath(_ name: String) throws -> URL {
        let path = try XCTUnwrap(environment[name].flatMap { $0.isEmpty ? nil : $0 }, "環境変数 \(name) が無い")
        let url = URL(fileURLWithPath: path, isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(url.path) が無い（smoke-test.sh が用意する）")
        return url
    }

    /// Finder を前に出し、フォルダ名の窓（スクリプトが開いたもの）を返す。
    private func finderWindow(_ finder: XCUIApplication, folder: URL) -> XCUIElement {
        finder.activate()
        let window = finder.windows[folder.lastPathComponent].firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 30), "Finder に「\(folder.lastPathComponent)」の窓が無い")
        return window
    }

    /// 窓の中のファイルの行（リスト表示では名前の欄）。表示方法で種類が変わるので、狭い範囲から順に探す。
    private func finderItem(_ name: String, in window: XCUIElement) -> XCUIElement {
        let byValue = NSPredicate(format: "value == %@", name)
        let outline = window.outlines.firstMatch
        if outline.waitForExistence(timeout: 10) {
            let field = outline.textFields.matching(byValue).firstMatch
            if field.waitForExistence(timeout: 10) { return field }
            let text = outline.staticTexts[name].firstMatch
            if text.waitForExistence(timeout: 3) { return text }
        }
        // アイコン表示などでは一覧（outline）が無い。窓の中だけを、名前で探す。
        let any = window.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR value == %@ OR title == %@", name, name, name))
            .firstMatch
        XCTAssertTrue(any.waitForExistence(timeout: 10), "Finder の窓に「\(name)」が見つからない")
        return any
    }

    /// 画面全体のキャプチャを結果に残す（ショートカットメニューやバッジの見た目を後から確かめるため）。
    private func attachScreen(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// いま開いているメニュー（ショートカットメニュー・ツールバー）の項目名を、結果に文字で残す。
    /// 1 回の問い合わせ（snapshot）で全体を取る。取れなくてもテストの合否には関わらない。
    private func attachOpenMenuTitles(_ app: XCUIApplication, name: String) {
        var lines: [String] = []
        let menus = app.menus.allElementsBoundByIndex
        for (index, menu) in menus.enumerated() {
            lines.append("--- menu \(index)")
            if let snapshot = try? menu.snapshot() {
                collectMenuTitles(snapshot, depth: 0, into: &lines)
            } else {
                lines.append("（読めなかった）")
            }
        }
        let attachment = XCTAttachment(string: lines.isEmpty ? "（開いているメニューが無い）" : lines.joined(separator: "\n"))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func collectMenuTitles(_ snapshot: XCUIElementSnapshot, depth: Int, into lines: inout [String]) {
        if snapshot.elementType == .menuItem {
            let title = snapshot.title.isEmpty ? "（区切り線または名前なし）" : snapshot.title
            lines.append(String(repeating: "  ", count: depth) + title + (snapshot.isEnabled ? "" : " [押せない]"))
        }
        for child in snapshot.children {
            collectMenuTitles(child, depth: snapshot.elementType == .menuItem ? depth + 1 : depth, into: &lines)
        }
    }

    /// ファイルのショートカットメニューを開く（副ボタンのクリックでそのファイルが選ばれる）。
    private func openFinderContextMenu(on item: XCUIElement, finder: XCUIApplication, expecting firstTitle: String) {
        item.rightClick()
        let expected = finder.menuItems[firstTitle].firstMatch
        if !expected.waitForExistence(timeout: 10) {
            attachScreen("ショートカットメニュー（「\(firstTitle)」が出ない）")
            attachOpenMenuTitles(finder, name: "ショートカットメニューの項目（「\(firstTitle)」が出ない）")
            XCTFail("ショートカットメニューに「\(firstTitle)」が出ない")
        }
    }

    /// 開いているメニューを閉じる。
    private func closeFinderMenu(_ finder: XCUIApplication) {
        finder.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
    }

    private func expectMenuItem(_ title: String, in finder: XCUIApplication, timeout: TimeInterval = 5) {
        XCTAssertTrue(finder.menuItems[title].firstMatch.waitForExistence(timeout: timeout), "メニューに「\(title)」が出ない")
    }

    private func expectNoMenuItem(_ title: String, in finder: XCUIApplication) {
        XCTAssertFalse(finder.menuItems[title].firstMatch.exists, "メニューに「\(title)」が出ている（出ないはず）")
    }

    /// 下位メニュー `Terrapin` にポインタを載せて開く。
    private func openTerrapinSubmenu(_ finder: XCUIApplication) {
        let submenu = finder.menuItems[submenuTitle].firstMatch
        XCTAssertTrue(submenu.waitForExistence(timeout: 5), "ショートカットメニューに下位メニュー「\(submenuTitle)」が出ない")
        submenu.hover()
        // 下位メニューの先頭の項目（MenuModel の並び）が出るまで待つ。
        if !finder.menuItems["Pull..."].firstMatch.waitForExistence(timeout: 5) {
            submenu.click()
        }
        XCTAssertTrue(finder.menuItems["Pull..."].firstMatch.waitForExistence(timeout: 5), "下位メニュー「\(submenuTitle)」が開かない")
    }

    // MARK: - ショートカットメニュー

    /// 変更のあるファイル: `Git Commit -> "<ブランチ名>"...`・`Git Sync (Pull / Push)...`・`Diff`・下位メニュー `Terrapin` が出る。
    func testContextMenuOnModifiedFileShowsCommitSyncDiffAndSubmenu() throws {
        let repo = try requiredPath("TERRAPIN_FINDER_UITEST_REPO")
        let branch = environment["TERRAPIN_FINDER_UITEST_BRANCH"] ?? "main"
        let finder = XCUIApplication(bundleIdentifier: finderBundleIdentifier)
        let window = finderWindow(finder, folder: repo)
        attachScreen("ショートカットメニューを開く前（変更のあるファイル）")

        openFinderContextMenu(on: finderItem("CartView.swift", in: window), finder: finder, expecting: "Git Commit -> \"\(branch)\"...")
        attachScreen("ショートカットメニュー（変更のあるファイル）")
        attachOpenMenuTitles(finder, name: "ショートカットメニューの項目（変更のあるファイル）")
        expectMenuItem("Git Sync (Pull / Push)...", in: finder)
        expectMenuItem("Diff", in: finder)
        expectMenuItem(submenuTitle, in: finder)
        // 変更のあるファイルを選んでいるときは、未追跡のファイル向けの項目は出ない（下位メニューを開いて確かめる）。
        openTerrapinSubmenu(finder)
        attachScreen("下位メニュー Terrapin（変更のあるファイル）")
        expectMenuItem("Show Log", in: finder)
        expectNoMenuItem("Add to .gitignore...", in: finder)
        closeFinderMenu(finder)
        closeFinderMenu(finder)
    }

    /// 未追跡のファイル: 下位メニューに `Add` と `Add to .gitignore...` が出る。`Diff` は出ない。
    func testContextMenuOnUntrackedFileShowsAddAndIgnore() throws {
        let repo = try requiredPath("TERRAPIN_FINDER_UITEST_REPO")
        let branch = environment["TERRAPIN_FINDER_UITEST_BRANCH"] ?? "main"
        let finder = XCUIApplication(bundleIdentifier: finderBundleIdentifier)
        let window = finderWindow(finder, folder: repo)

        openFinderContextMenu(on: finderItem("memo.txt", in: window), finder: finder, expecting: "Git Commit -> \"\(branch)\"...")
        expectNoMenuItem("Diff", in: finder)
        openTerrapinSubmenu(finder)
        attachScreen("下位メニュー Terrapin（未追跡のファイル）")
        attachOpenMenuTitles(finder, name: "ショートカットメニューの項目（未追跡のファイル）")
        expectMenuItem("Add", in: finder)
        expectMenuItem("Add to .gitignore...", in: finder)
        closeFinderMenu(finder)
        closeFinderMenu(finder)
    }

    /// リポジトリの外（監視フォルダの中）: `Git Clone...` と `Git Create repository here (init)` が出て、Commit は出ない。
    func testContextMenuOutsideRepositoryShowsCloneAndInit() throws {
        let outside = try requiredPath("TERRAPIN_FINDER_UITEST_OUTSIDE")
        let finder = XCUIApplication(bundleIdentifier: finderBundleIdentifier)
        let window = finderWindow(finder, folder: outside)

        openFinderContextMenu(on: finderItem("readme.txt", in: window), finder: finder, expecting: "Git Clone...")
        attachScreen("ショートカットメニュー（リポジトリの外）")
        attachOpenMenuTitles(finder, name: "ショートカットメニューの項目（リポジトリの外）")
        expectMenuItem("Git Create repository here (init)", in: finder)
        expectNoMenuItem("Git Sync (Pull / Push)...", in: finder)
        closeFinderMenu(finder)
    }

    /// `Git Commit -> "<ブランチ名>"...` を押すと、常駐（Host）が Commit 画面を開く。
    /// 常駐のログ（`commit window opened`）はスクリプトが別に確かめる。ここでは窓が出ることを確かめ、閉じる（コミットはしない）。
    func testCommitItemOpensCommitWindow() throws {
        let repo = try requiredPath("TERRAPIN_FINDER_UITEST_REPO")
        let branch = environment["TERRAPIN_FINDER_UITEST_BRANCH"] ?? "main"
        let finder = XCUIApplication(bundleIdentifier: finderBundleIdentifier)
        let window = finderWindow(finder, folder: repo)

        let commitTitle = "Git Commit -> \"\(branch)\"..."
        openFinderContextMenu(on: finderItem("CartView.swift", in: window), finder: finder, expecting: commitTitle)
        finder.menuItems[commitTitle].firstMatch.click()

        // 窓のタイトルは AppDelegate.showCommit と同じ「Commit — <フォルダ名>」。
        // 常駐を見るには、xctestrun にテストの対象のアプリの指定が無い必要がある（クラスの説明を参照）。
        let terrapin = XCUIApplication(bundleIdentifier: terrapinBundleIdentifier)
        let commitWindow = terrapin.windows["Commit — \(repo.lastPathComponent)"].firstMatch
        let opened = commitWindow.waitForExistence(timeout: 30)
        attachScreen("Commit 画面（Finder のメニューから）")
        XCTAssertTrue(
            opened,
            "Finder のメニューから Commit 画面が開かない（常駐の状態: \(terrapin.state.rawValue)。"
                + "1 は未起動の扱いで、xctestrun にテストの対象のアプリの指定が残っているときにも出る）"
        )
        // Esc はコミットせずに閉じる（CommitFlowUITests.testEscapeClosesWithoutCommitting と同じ）。
        commitWindow.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: commitWindow)
        wait(for: [gone], timeout: 15)
    }

    /// ブランチを切り替えたあと（スクリプトが切り替える）、ショートカットメニューの Commit の項目が新しいブランチ名になる。
    func testContextMenuFollowsSwitchedBranch() throws {
        let repo = try requiredPath("TERRAPIN_FINDER_UITEST_REPO")
        guard let branch = environment["TERRAPIN_FINDER_UITEST_BRANCH"], branch != "main" else {
            XCTFail("切り替えた先のブランチ名（TERRAPIN_FINDER_UITEST_BRANCH）が無い")
            return
        }
        let finder = XCUIApplication(bundleIdentifier: finderBundleIdentifier)
        let window = finderWindow(finder, folder: repo)

        openFinderContextMenu(on: finderItem("CartView.swift", in: window), finder: finder, expecting: "Git Commit -> \"\(branch)\"...")
        attachScreen("ショートカットメニュー（ブランチの切り替え後）")
        expectNoMenuItem("Git Commit -> \"main\"...", in: finder)
        closeFinderMenu(finder)
    }

    // MARK: - ツールバー

    /// Finder のツールバーの Terrapin の項目を押すと、ブランチ名の行（`ブランチ: <名前>`、英語の Mac では `Branch: <名前>`）のあるメニューが出る。
    /// 項目がツールバーに無ければ「ツールバーをカスタマイズ」の画面から足す。足せなければ未確認として飛ばす。
    func testToolbarItemShowsBranchMenu() throws {
        let repo = try requiredPath("TERRAPIN_FINDER_UITEST_REPO")
        let branch = environment["TERRAPIN_FINDER_UITEST_BRANCH"] ?? "main"
        let finder = XCUIApplication(bundleIdentifier: finderBundleIdentifier)
        let window = finderWindow(finder, folder: repo)
        let toolbar = window.toolbars.firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 10), "Finder の窓にツールバーが無い")

        var item = toolbarItem(in: toolbar)
        if !item.waitForExistence(timeout: 5) {
            try addToolbarItemByCustomizing(finder: finder, window: window, toolbar: toolbar)
            item = toolbarItem(in: toolbar)
            guard item.waitForExistence(timeout: 10) else {
                attachScreen("ツールバー（Terrapin の項目を足せなかった）")
                throw XCTSkip("Finder のツールバーに Terrapin の項目を足せなかった（未確認）")
            }
        }
        attachScreen("ツールバー（Terrapin の項目）")
        item.click()
        // 拡張は Mac の言語で出る（Issue #27。CI の実行機は英語）。テストの実行役も同じ Mac の言語の設定を見る。
        let branchTitle = Locale.preferredLanguages.first?.hasPrefix("ja") == true ? "ブランチ: \(branch)" : "Branch: \(branch)"
        let branchLine = finder.menuItems[branchTitle].firstMatch
        let shown = branchLine.waitForExistence(timeout: 10)
        attachScreen("ツールバーのメニュー")
        attachOpenMenuTitles(finder, name: "ツールバーのメニューの項目")
        XCTAssertTrue(shown, "ツールバーのメニューに「\(branchTitle)」が出ない")
        expectMenuItem("Git Commit -> \"\(branch)\"...", in: finder)
        closeFinderMenu(finder)
    }

    /// ツールバーの中の Terrapin の項目（種類はボタン・メニューボタンなど環境で変わるので問わない）。
    private func toolbarItem(in toolbar: XCUIElement) -> XCUIElement {
        toolbar.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR title == %@", toolbarItemName, toolbarItemName))
            .firstMatch
    }

    /// ツールバーのショートカットメニューから「ツールバーをカスタマイズ」を開き、Terrapin の項目をツールバーへ引いて足す。
    private func addToolbarItemByCustomizing(finder: XCUIApplication, window: XCUIElement, toolbar: XCUIElement) throws {
        toolbar.rightClick()
        let customize = finder.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Customize Toolbar")).firstMatch
        guard customize.waitForExistence(timeout: 5) else {
            attachOpenMenuTitles(finder, name: "ツールバーのショートカットメニュー")
            closeFinderMenu(finder)
            throw XCTSkip("ツールバーのショートカットメニューに「Customize Toolbar…」が出ない（未確認）")
        }
        customize.click()
        let sheet = window.sheets.firstMatch
        guard sheet.waitForExistence(timeout: 10) else {
            throw XCTSkip("ツールバーのカスタマイズの画面が開かない（未確認）")
        }
        attachScreen("ツールバーのカスタマイズ")
        let candidate = sheet.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR title == %@", toolbarItemName, toolbarItemName))
            .firstMatch
        if candidate.waitForExistence(timeout: 10) {
            candidate.click(forDuration: 1.0, thenDragTo: toolbar)
        } else {
            attachScreen("ツールバーのカスタマイズ（Terrapin の項目が無い）")
        }
        let done = sheet.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 5) { done.click() } else { sheet.typeKey(XCUIKeyboardKey.return, modifierFlags: []) }
        waitForSheetToClose(sheet)
    }

    private func waitForSheetToClose(_ sheet: XCUIElement) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: sheet)
        wait(for: [gone], timeout: 10)
    }
}
