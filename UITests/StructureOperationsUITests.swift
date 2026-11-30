import XCTest

/// Submodule（Update・Sync・削除）、Worktree（ロック・掃除）、Git LFS（追跡パターン・ファイル一覧）の画面を
/// 実際に操作して確かめるテスト。追加・作成は StructureUITests で確かめている。名前はすべて架空。
///
/// Git LFS のロック（Lock・解除・一覧）は、ロックを扱えるサーバーが要るのでここでは確かめない。
final class StructureOperationsUITests: TerrapinUITestCase {
    // MARK: - Submodule

    private let submodulePath = "vendor/sample-lib"

    /// ローカルのリポジトリをサブモジュールにするため、clone の子プロセスにも `protocol.file.allow=always` を渡す
    /// （StructureUITests と同じ。git 2.38.1 以降、既定ではローカルパスの取得が断られる）。
    private let allowFileProtocol = [
        "GIT_CONFIG_COUNT": "1",
        "GIT_CONFIG_KEY_0": "protocol.file.allow",
        "GIT_CONFIG_VALUE_0": "always",
    ]

    /// コミットが 2 つある sample-lib を作り、親リポジトリに vendor/sample-lib として組み込んでコミットする。
    /// - Returns: sample-lib の場所と、1 つ目・2 つ目（記録されている方）のコミット。
    private func makeCommittedSubmodule() throws -> (library: URL, first: String, second: String) {
        let library = siblingURL("sample-lib")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try git(["-C", library.path, "init", "-b", "main"])
        try "struct Money {}\n".write(to: library.appendingPathComponent("Money.swift"), atomically: true, encoding: .utf8)
        try git(["-C", library.path, "add", "-A"])
        try git(["-C", library.path, "commit", "-m", "Add money"])
        let first = try gitLine(["-C", library.path, "rev-parse", "HEAD"])
        try "struct Money { let yen: Int }\n".write(to: library.appendingPathComponent("Money.swift"), atomically: true, encoding: .utf8)
        try git(["-C", library.path, "commit", "-am", "Add yen"])
        let second = try gitLine(["-C", library.path, "rev-parse", "HEAD"])

        try git(["-c", "protocol.file.allow=always", "submodule", "add", "--", library.path, submodulePath])
        try git(["commit", "-m", "Add sample-lib"])
        return (library, first, second)
    }

    private var submoduleURL: URL { repo.appendingPathComponent(submodulePath) }

    private func openSubmodules() -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "submodules", extraEnvironment: allowFileProtocol)
        let window = waitForWindow(app, title: "Submodules — sample-shop")
        XCTAssertTrue(window.staticTexts["submodule-row-\(submodulePath)"].waitForExistence(timeout: 30), "一覧に行が出ない")
        return (app, window)
    }

    private func clickWhenEnabled(_ identifier: String, in window: XCUIElement) {
        let button = window.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "ボタン \(identifier) が見つからない")
        waitUntilEnabled(button)
        button.click()
    }

    /// サブモジュールの中で別のコミットに移ったあと「すべて Update」を押すと、記録されているコミットに戻る。
    func testSubmoduleUpdateReturnsToRecordedCommit() throws {
        let (_, first, second) = try makeCommittedSubmodule()
        try git(["-C", submoduleURL.path, "checkout", "--detach", first])
        XCTAssertEqual(try gitLine(["-C", submoduleURL.path, "rev-parse", "HEAD"]), first, "事前準備")

        let (app, window) = openSubmodules()
        defer { app.terminate() }
        waitForText(identifier: "submodule-state-\(submodulePath)", containing: "記録と違うコミット", in: window)

        clickWhenEnabled("submodule-update-all", in: window)
        waitUntil("記録されたコミットに戻る") {
            (try? self.gitLine(["-C", self.submoduleURL.path, "rev-parse", "HEAD"])) == second
        }
        waitForText(identifier: "submodule-state-\(submodulePath)", containing: "最新", in: window)
        XCTAssertEqual(try statusLines(), [], "親リポジトリに変更が残らないこと")
    }

    /// 未初期化（deinit 済み）のサブモジュールは、「未初期化なら初期化（--init）」が入った Update で中身が戻る。
    func testSubmoduleUpdateInitializesUninitializedSubmodule() throws {
        let (_, _, second) = try makeCommittedSubmodule()
        try git(["submodule", "deinit", "--force", "--", submodulePath])
        XCTAssertFalse(FileManager.default.fileExists(atPath: submoduleURL.appendingPathComponent("Money.swift").path), "事前準備: 中身が無い")

        let (app, window) = openSubmodules()
        defer { app.terminate() }
        waitForText(identifier: "submodule-state-\(submodulePath)", containing: "未初期化", in: window)
        let initialize = window.checkBoxes["submodule-option-init"]
        XCTAssertTrue(initialize.waitForExistence(timeout: 10))
        XCTAssertEqual(initialize.value as? Int, 1, "--init は既定で入っている")

        clickWhenEnabled("submodule-update-all", in: window)
        waitUntil("中身が展開される") {
            FileManager.default.fileExists(atPath: self.submoduleURL.appendingPathComponent("Money.swift").path)
        }
        XCTAssertEqual(try gitLine(["-C", submoduleURL.path, "rev-parse", "HEAD"]), second)
        waitForText(identifier: "submodule-state-\(submodulePath)", containing: "最新", in: window)
    }

    /// .gitmodules の URL を変えて「すべて Sync」を押すと、.git/config とサブモジュールの origin に反映される。
    func testSubmoduleSyncCopiesURLFromGitmodules() throws {
        let (library, _, _) = try makeCommittedSubmodule()
        let key = "submodule.\(submodulePath).url"
        XCTAssertEqual(try gitLine(["config", key]), library.path, "事前準備")
        let moved = siblingURL("sample-lib-moved").path
        try git(["config", "-f", ".gitmodules", key, moved])

        let (app, window) = openSubmodules()
        defer { app.terminate() }
        clickWhenEnabled("submodule-sync-all", in: window)

        waitUntil(".git/config に新しい URL が入る") { (try? self.gitLine(["config", key])) == moved }
        XCTAssertEqual(try gitLine(["-C", submoduleURL.path, "config", "remote.origin.url"]), moved, "サブモジュールの origin にも反映される")
    }

    /// ショートカットメニューの「削除...」で取り除く。確認のチェックボックスの有無で、.git/modules に残る本体を消すかが変わる。
    private func removeSubmodule(cleaningModules: Bool) throws {
        _ = try makeCommittedSubmodule()
        let modules = repo.appendingPathComponent(".git/modules/\(submodulePath)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: modules.path), "事前準備: .git/modules に本体がある")

        let (app, window) = openSubmodules()
        defer { app.terminate() }
        chooseContextMenu(app, on: window.staticTexts["submodule-row-\(submodulePath)"], item: "削除...")
        let checkbox = app.checkBoxes[".git/modules に残る本体も削除する（取り消せません）"].firstMatch
        XCTAssertTrue(checkbox.waitForExistence(timeout: 10), "確認に .git/modules のチェックボックスが出ない")
        XCTAssertEqual(checkbox.value as? Int, 0, "既定では消さない")
        if cleaningModules { checkbox.click() }
        pressAlertButton(app, title: "削除")

        waitUntil("索引から消える") { (try? self.gitLine(["ls-files", "-s", "--", self.submodulePath])) == "" }
        XCTAssertFalse(gitSucceeds(["config", "-f", ".gitmodules", "--get", "submodule.\(submodulePath).path"]), ".gitmodules から消えること")
        XCTAssertFalse(FileManager.default.fileExists(atPath: submoduleURL.path), "展開されていたフォルダが残っている")
        XCTAssertEqual(FileManager.default.fileExists(atPath: modules.path), !cleaningModules, ".git/modules の後始末")
        XCTAssertTrue(anyElement("structure-hint", in: window).waitForExistence(timeout: 15), "コミットの案内が出ない")
        waitUntilGone(window.staticTexts["submodule-row-\(submodulePath)"])
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%s"]), "Add sample-lib", "コミットはしない")
    }

    func testSubmoduleRemoveKeepsModulesDirectoryByDefault() throws {
        try removeSubmodule(cleaningModules: false)
    }

    func testSubmoduleRemoveAlsoDeletesModulesDirectoryWhenChecked() throws {
        try removeSubmodule(cleaningModules: true)
    }

    // MARK: - Worktree

    /// `git worktree list --porcelain` のうち、フォルダ名が `folderName` のワークツリーの行。登録が無ければ nil。
    private func worktreeEntry(_ folderName: String) -> [String]? {
        guard let list = try? git(["worktree", "list", "--porcelain"]) else { return nil }
        return list.components(separatedBy: "\n\n")
            .map { $0.split(separator: "\n").map(String.init) }
            .first { $0.first?.hasPrefix("worktree ") == true && $0.first?.hasSuffix("/" + folderName) == true }
    }

    /// 親リポジトリと同じフォルダに、新しいブランチでワークツリーを作る。
    private func addWorktree(_ folderName: String, branch: String) throws -> URL {
        let url = siblingURL(folderName)
        try git(["worktree", "add", "-b", branch, url.path])
        return url
    }

    private func openWorktrees() -> (app: XCUIApplication, window: XCUIElement) {
        let app = launch(action: "worktrees")
        return (app, waitForWindow(app, title: "Worktrees — sample-shop"))
    }

    /// ショートカットメニューの「ロック...」で理由を入れてロックし、「ロックを解除」で外す。
    func testWorktreeLockWithReasonAndUnlock() throws {
        let folderName = "sample-shop-feature-payment"
        _ = try addWorktree(folderName, branch: "feature/payment")

        let (app, window) = openWorktrees()
        defer { app.terminate() }
        let row = window.staticTexts["worktree-row-\(folderName)"]
        XCTAssertTrue(row.waitForExistence(timeout: 30), "ワークツリーが一覧に出ない")

        chooseContextMenu(app, on: row, item: "ロック...")
        // 理由の入力欄は、確認の小窓の中で最初から入力できる状態になっている。
        let dialogField = app.dialogs.textFields.firstMatch
        let reasonField = dialogField.waitForExistence(timeout: 5) ? dialogField : app.textFields.firstMatch
        XCTAssertTrue(reasonField.waitForExistence(timeout: 10), "ロックの理由の入力欄が出ない")
        reasonField.typeText("usb-disk")
        pressAlertButton(app, title: "ロック")

        waitUntil("理由つきでロックされる") { self.worktreeEntry(folderName)?.contains("locked usb-disk") == true }
        XCTAssertTrue(anyElement("worktree-locked-\(folderName)", in: window).waitForExistence(timeout: 15), "ロック中の印が出ない")

        chooseContextMenu(app, on: row, item: "ロックを解除")
        waitUntil("ロックが外れる") {
            guard let entry = self.worktreeEntry(folderName) else { return false }
            return !entry.contains { $0.hasPrefix("locked") }
        }
        waitUntilGone(anyElement("worktree-locked-\(folderName)", in: window))
    }

    /// フォルダを手で消したワークツリーは「実体なし」と出て、「不要な登録を掃除」で一覧から消える。
    /// ロックしてあるワークツリーは、フォルダが無くても登録が残る。
    func testWorktreePruneRemovesMissingFolderButKeepsLocked() throws {
        let gone = "sample-shop-feature-payment"
        let kept = "sample-shop-feature-cart"
        try FileManager.default.removeItem(at: try addWorktree(gone, branch: "feature/payment"))
        let keptURL = try addWorktree(kept, branch: "feature/cart")
        try git(["worktree", "lock", "--reason", "usb-disk", keptURL.path])
        try FileManager.default.removeItem(at: keptURL)
        XCTAssertNotNil(worktreeEntry(gone), "事前準備: フォルダを消しても登録は残っている")

        let (app, window) = openWorktrees()
        defer { app.terminate() }
        let goneRow = window.staticTexts["worktree-row-\(gone)"]
        XCTAssertTrue(goneRow.waitForExistence(timeout: 30), "フォルダを消したワークツリーが一覧に出ない")
        XCTAssertTrue(anyElement("worktree-prunable-\(gone)", in: window).waitForExistence(timeout: 10), "実体なしの印が出ない")

        let prune = window.buttons["worktree-prune"]
        XCTAssertTrue(prune.waitForExistence(timeout: 10))
        waitUntilEnabled(prune)
        prune.click()
        pressAlertButton(app, title: "掃除")

        waitUntil("登録が消える") { self.worktreeEntry(gone) == nil }
        waitUntilGone(goneRow)
        XCTAssertNotNil(worktreeEntry(kept), "ロックしてあるワークツリーは掃除で消えないこと")
        XCTAssertTrue(window.staticTexts["worktree-row-\(kept)"].exists, "ロックしてあるワークツリーは一覧に残ること")
        XCTAssertTrue(try localBranches().contains("feature/payment"), "ブランチは残ること")
    }

    // MARK: - Git LFS

    /// git-lfs が入っていなければ理由を出して飛ばす。入っていれば、このリポジトリで使えるようにする。
    private func prepareLFS() throws {
        guard gitSucceeds(["lfs", "version"]) else {
            throw XCTSkip("この Mac には git-lfs が入っていないため、Git LFS の画面テストは行わない（brew install git-lfs で入る）")
        }
        try git(["lfs", "install", "--local"])
    }

    /// 追跡パターンを追加すると .gitattributes に入り、一覧に出る。そのパターンのファイルをコミットすると、
    /// 「再読み込み」で LFS のファイル一覧に出る。
    func testLFSTrackPatternAndListFiles() throws {
        try prepareLFS()
        let app = launch(action: "lfs")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Git LFS — sample-shop")
        let tabs = anyElement("lfs-tab", in: window)
        if !tabs.waitForExistence(timeout: 30) {
            let unavailable = anyElement("lfs-unavailable", in: window).exists
            XCTFail(unavailable ? "テストからは git-lfs が使えるのに、アプリからは使えないと表示された（PATH の違いの可能性）" : "Git LFS の画面が読み込まれない")
            return
        }

        chooseSegment("追跡パターン", in: window)
        typeText("*.bin", into: window.textFields["lfs-pattern-field"])
        let track = window.buttons["lfs-track-button"]
        waitUntilEnabled(track)
        track.click()

        XCTAssertTrue(anyElement("structure-hint", in: window).waitForExistence(timeout: 30), "追加の案内が出ない")
        XCTAssertTrue(anyElement("lfs-pattern-row-*.bin", in: window).waitForExistence(timeout: 15), "追跡パターンの一覧に出ない")
        let attributes = try read(".gitattributes")
        XCTAssertTrue(attributes.contains("*.bin filter=lfs diff=lfs merge=lfs -text"), ".gitattributes: \(attributes)")

        // パターンに当たるファイルをコミットすると、LFS で管理されるファイルになる。
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 2048).write(to: repo.appendingPathComponent("assets/sample.bin"))
        try git(["add", ".gitattributes", "assets/sample.bin"])
        try git(["commit", "-m", "Add sample asset"])
        XCTAssertTrue(try git(["lfs", "ls-files", "--name-only"]).contains("assets/sample.bin"), "事前準備: LFS で管理されている")

        chooseSegment("ファイル", in: window)
        let reload = window.buttons["lfs-reload"]
        waitUntilEnabled(reload)
        reload.click()
        XCTAssertTrue(anyElement("lfs-file-row-assets/sample.bin", in: window).waitForExistence(timeout: 30), "LFS のファイル一覧に出ない")
        waitForText(identifier: "lfs-file-count", containing: "1 ファイル（ポインタのまま 0）", in: window)
    }
}
