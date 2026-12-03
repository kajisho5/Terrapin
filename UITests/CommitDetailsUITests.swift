import XCTest

/// Commit 画面の「詳細」（Sign-off・作者の指定・作者の日時の指定・署名）を、実際に操作して確かめるテスト。名前はすべて架空。
///
/// 署名は SSH の鍵で確かめる（GPG は鍵の保管の仕組みが要るため扱わない）。鍵はテストの中で ssh-keygen で作る、
/// パスフレーズの無い使い捨ての鍵で、リポジトリの設定（gpg.format=ssh・user.signingKey）にだけ書く。
/// 作者の日時の入力欄（DatePicker）は、画面テストから値を確実に打ち込む方法が無いため操作しない。
/// 「指定する」を入れると、画面を開いたときの日時が作者の日時として記録される（コミットした時刻ではない）ことで確かめる。
final class CommitDetailsUITests: TerrapinUITestCase {
    private func openCommitScreen() -> (app: XCUIApplication, window: XCUIElement, message: XCUIElement) {
        let app = launch(action: "commit")
        let window = waitForWindow(app, title: "Commit — sample-shop")
        let message = window.textViews["commit-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 30), "メッセージの入力欄が見つからない")
        return (app, window, message)
    }

    /// 「詳細」を開く（畳んである）。
    private func expandCommitDetails(in window: XCUIElement) {
        let triangle = window.disclosureTriangles.firstMatch
        if triangle.waitForExistence(timeout: 10) {
            triangle.click()
        } else {
            let label = window.staticTexts["詳細"].firstMatch
            XCTAssertTrue(label.waitForExistence(timeout: 5), "「詳細」が見つからない")
            label.click()
        }
        XCTAssertTrue(window.checkBoxes["commit-signoff"].waitForExistence(timeout: 10), "「詳細」を開いても項目が出ない")
    }

    /// チェックボックスを入れる（入るまで待つ）。
    private func turnOn(_ identifier: String, in window: XCUIElement) {
        let box = window.checkBoxes[identifier]
        XCTAssertTrue(box.waitForExistence(timeout: 10), "\(identifier) が見つからない")
        XCTAssertEqual(box.value as? Int, 0, "\(identifier) は既定で off であること")
        box.click()
        waitUntil("\(identifier) が入る") { (box.value as? Int) == 1 }
    }

    private func clickCommitAndWaitForNewHead(_ window: XCUIElement, previousHead: String) {
        let commitButton = window.buttons["commit-button"]
        waitUntilEnabled(commitButton)
        commitButton.click()
        waitUntil("コミットができる") {
            guard let head = self.gitLineIfSucceeds(["rev-parse", "HEAD"]) else { return false }
            return head != previousHead
        }
    }

    /// Sign-off・作者・作者の日時を指定してコミットすると、その内容で記録される。コミットした人（committer）は変わらない。
    func testSignOffAuthorAndAuthorDate() throws {
        try write("v2\n", to: "README.md")
        let previousHead = try gitLine(["rev-parse", "HEAD"])
        let (app, window, message) = openCommitScreen()
        defer { app.terminate() }
        // 画面（と、作者の日時の初めの値）はこの時刻より前にできている。
        let shown = Date()

        expandCommitDetails(in: window)
        turnOn("commit-signoff", in: window)
        turnOn("commit-author-toggle", in: window)
        let author = window.textFields["commit-author"]
        waitUntilEnabled(author)
        typeText("Kana Sample <kana@example.invalid>", into: author)
        turnOn("commit-author-date-toggle", in: window)

        message.click()
        message.typeText("Update readme")
        // 作者の日時（画面を開いたとき）とコミットした時刻が、秒の単位で確かに離れるまで待つ。
        waitUntil("3 秒たつ", timeout: 10) { Date().timeIntervalSince(shown) > 3 }
        clickCommitAndWaitForNewHead(window, previousHead: previousHead)

        XCTAssertEqual(try gitLine(["log", "-1", "--format=%an <%ae>"]), "Kana Sample <kana@example.invalid>", "作者が指定どおりでない")
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%cn <%ce>"]), "Test User <test@example.invalid>", "コミットした人は変わらないこと")
        let body = try git(["log", "-1", "--format=%B"])
        XCTAssertTrue(body.hasPrefix("Update readme"), "メッセージが違う: \(body)")
        XCTAssertTrue(body.contains("Signed-off-by: Test User <test@example.invalid>"), "Sign-off の行が無い: \(body)")

        let authored = try XCTUnwrap(TimeInterval(gitLine(["log", "-1", "--format=%at"])))
        let committed = try XCTUnwrap(TimeInterval(gitLine(["log", "-1", "--format=%ct"])))
        XCTAssertLessThanOrEqual(authored, shown.timeIntervalSince1970.rounded(.up), "作者の日時が、画面を開いた時刻より後になっている")
        XCTAssertGreaterThanOrEqual(committed - authored, 2, "作者の日時がコミットした時刻のまま（指定が渡っていない）")
        XCTAssertEqual(try statusLines(), [])
    }

    /// 何も指定しなければ、作者は git の設定のまま、Sign-off の行は付かず、作者の日時はコミットした時刻になる（上のテストとの比べ）。
    func testDefaultsKeepAuthorAndAddNoSignOff() throws {
        try write("v2\n", to: "README.md")
        let previousHead = try gitLine(["rev-parse", "HEAD"])
        let (app, window, message) = openCommitScreen()
        defer { app.terminate() }
        let shown = Date()

        message.click()
        message.typeText("Update readme")
        waitUntil("3 秒たつ", timeout: 10) { Date().timeIntervalSince(shown) > 3 }
        clickCommitAndWaitForNewHead(window, previousHead: previousHead)

        XCTAssertEqual(try gitLine(["log", "-1", "--format=%an <%ae>"]), "Test User <test@example.invalid>")
        XCTAssertFalse(try git(["log", "-1", "--format=%B"]).contains("Signed-off-by:"), "指定していないのに Sign-off の行が付いた")
        XCTAssertEqual(try gitLine(["log", "-1", "--format=%at"]), try gitLine(["log", "-1", "--format=%ct"]), "作者の日時はコミットした時刻であること")
    }

    /// 「署名する」を入れてコミットすると、リポジトリの設定の SSH の鍵で署名され、その鍵で確かめられる。
    func testSignWithSSHKey() throws {
        let keygen = "/usr/bin/ssh-keygen"
        guard FileManager.default.isExecutableFile(atPath: keygen) else {
            throw XCTSkip("この Mac には ssh-keygen が無いため、署名の画面テストは行わない")
        }
        let key = siblingURL("signing-key")
        let made = try runTool(keygen, ["-q", "-t", "ed25519", "-N", "", "-C", "test@example.invalid", "-f", key.path])
        XCTAssertEqual(made.status, 0, "事前準備: 鍵が作れない")
        let publicKey = try String(contentsOf: siblingURL("signing-key.pub"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let allowedSigners = siblingURL("allowed-signers")
        try "test@example.invalid \(publicKey)\n".write(to: allowedSigners, atomically: true, encoding: .utf8)
        try git(["config", "gpg.format", "ssh"])
        try git(["config", "gpg.ssh.program", keygen])
        try git(["config", "user.signingKey", key.path])
        try git(["config", "gpg.ssh.allowedSignersFile", allowedSigners.path])

        try write("v2\n", to: "README.md")
        let previousHead = try gitLine(["rev-parse", "HEAD"])
        let (app, window, message) = openCommitScreen()
        defer { app.terminate() }

        expandCommitDetails(in: window)
        turnOn("commit-sign", in: window)
        message.click()
        message.typeText("Update readme")
        clickCommitAndWaitForNewHead(window, previousHead: previousHead)

        let object = try git(["cat-file", "commit", "HEAD"])
        XCTAssertTrue(object.contains("-----BEGIN SSH SIGNATURE-----"), "コミットに SSH の署名が無い:\n\(object)")
        XCTAssertTrue(gitSucceeds(["verify-commit", "HEAD"]), "署名をリポジトリの鍵で確かめられない")
        XCTAssertEqual(try statusLines(), [])
    }
}
