import XCTest

/// メニューバーのアイコンのメニューの「最近のリポジトリ」から、Commit・Sync・Log の画面を開くテスト。名前はすべて架空。
///
/// 画面テストの設定の保存先は起動のたびに空になるので、まず状態の一覧を開いて、このリポジトリを「最近のリポジトリ」に載せる
/// （画面を開く操作でリポジトリが決まると記録される。`AppDelegate.repositoryContext(for:)`）。
/// メニューバーのアイコンは、`UpdateCheckUITests` と同じく `statusItems` で押す。
final class StatusMenuUITests: TerrapinUITestCase {
    /// 部品が出て押せる状態になるまで待つ（なれなくてもテストは失敗にしない）。
    private func becomesHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: element)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }

    /// メニューバーのアイコンを押し、リポジトリの下位メニューから項目を選ぶ。
    private func chooseFromRecentRepository(_ app: XCUIApplication, item: String) {
        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 10), "メニューバーのアイコンが見つからない")
        statusItem.click()
        XCTAssertTrue(app.menuItems["最近のリポジトリ"].firstMatch.waitForExistence(timeout: 10), "メニューに「最近のリポジトリ」が出ない")

        let repository = app.menuItems["sample-shop"].firstMatch
        XCTAssertTrue(repository.waitForExistence(timeout: 5), "「最近のリポジトリ」に sample-shop が出ない")
        // 下位メニューは、ポインタを載せると開く。開くまでは項目が押せる状態にならないので、押せるまで待つ。
        repository.hover()
        let entry = app.menuItems[item].firstMatch
        if !becomesHittable(entry, timeout: 5) {
            repository.click()
        }
        XCTAssertTrue(becomesHittable(entry, timeout: 5), "sample-shop の下位メニューに「\(item)」が出ない")
        entry.click()
    }

    /// 最近のリポジトリの下位メニューから、Commit・Sync・Log の画面がそれぞれ開く。
    func testRecentRepositoryOpensCommitSyncAndLog() throws {
        try write("v2\n", to: "README.md")

        let app = launch(action: "status")
        defer { app.terminate() }
        _ = waitForWindow(app, title: "Check for Modifications — sample-shop")

        chooseFromRecentRepository(app, item: "Commit…")
        let commit = waitForWindow(app, title: "Commit — sample-shop")
        XCTAssertTrue(commit.staticTexts["commit-path-README.md"].waitForExistence(timeout: 30), "開いた Commit 画面に変更したファイルが出ない")

        chooseFromRecentRepository(app, item: "Sync…")
        let sync = waitForWindow(app, title: "Sync — sample-shop")
        XCTAssertTrue(sync.buttons["operation-run-button"].waitForExistence(timeout: 15), "開いた Sync 画面に実行ボタンが無い")

        chooseFromRecentRepository(app, item: "Show Log")
        _ = waitForWindow(app, title: "Log — sample-shop")

        // メニューから開いただけでは、何も変わらない。
        XCTAssertEqual(try statusLines(), [" M README.md"])
        XCTAssertEqual(try gitLine(["rev-list", "--count", "HEAD"]), "1")
    }
}
