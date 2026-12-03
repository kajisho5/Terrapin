import XCTest

/// Pull / Push / Fetch を途中で「中止」したときと、Sync 画面の送受信の予定（入ってくる・出ていくコミットの一覧と「予定を更新」）を、
/// ローカルの bare リポジトリを origin にして実際に操作して確かめるテスト。名前はすべて架空。
///
/// ローカルの送受信はすぐ終わって中止が間に合わないので、相手側のプログラム（upload-pack・receive-pack）を、
/// しばらく待ってから動くスクリプトに差し替える（`TransferOptionsUITests.testCancelButtonOnlyWhileRunning` と同じ作り）。
/// 実行役（サンドボックスの中）が書いたスクリプトには隔離の印が付き、アプリから動く git はそれを直接実行できないので、
/// `/bin/sh <パス>` の形で設定に書く。通信はしない（相手は手元のフォルダ）。
final class TransferFollowUpUITests: TerrapinUITestCase {
    // MARK: - 準備

    /// ローカルの bare リポジトリ（origin-shop.git）を origin にし、main を送って上流にする。
    @discardableResult
    private func makeOriginWithUpstream() throws -> URL {
        let bare = siblingURL("origin-shop.git")
        try git(["init", "--bare", "-b", "main", bare.path])
        try git(["remote", "add", "origin", bare.path])
        try git(["push", "-u", "origin", "main"])
        return bare
    }

    /// origin を clone した、別の人の作業場所（teammate）。
    private func cloneTeammate(from bare: URL) throws -> URL {
        let teammate = siblingURL("teammate")
        try git(["clone", bare.path, teammate.path])
        return teammate
    }

    /// teammate でファイルを書いてコミットし、origin に送る。
    @discardableResult
    private func teammatePushes(_ teammate: URL, file: String, text: String, message: String) throws -> String {
        try text.write(to: teammate.appendingPathComponent(file), atomically: true, encoding: .utf8)
        try git(["-C", teammate.path, "add", "-A"])
        try git(["-C", teammate.path, "commit", "-m", message])
        try git(["-C", teammate.path, "push", "origin", "main"])
        return try gitLine(["-C", teammate.path, "rev-parse", "HEAD"])
    }

    /// 手元でファイルを書いてコミットする。
    @discardableResult
    private func localCommit(file: String, text: String, message: String) throws -> String {
        try write(text, to: file)
        try git(["add", "-A"])
        try git(["commit", "-m", message])
        return try gitLine(["rev-parse", "HEAD"])
    }

    /// origin の相手側のプログラム（`uploadpack` か `receivepack`）を、`seconds` 秒待ってから動くものに差し替える。
    /// 中止のあとも待っているスクリプトは残るが、呼んだ git が終わっているので、相手側は何も受け取らずに終わる。
    private func slowDownOrigin(_ key: String, program: String, seconds: Int) throws {
        let gitPath = preferredGitPath
        let script = siblingURL("slow-\(program).sh")
        try "#!/bin/sh\nsleep \(seconds)\nexec '\(gitPath)' \(program) \"$@\"\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try git(["config", "remote.origin.\(key)", "/bin/sh '\(script.path)'"])
    }

    /// 実行を押し、実行中に出る「中止」を押して、「中止しました」の表示を待つ。
    /// 終わったあとは「中止」が消え、実行ボタンが「もう一度実行」に変わる。
    private func runThenCancel(in window: XCUIElement) {
        let runButton = window.buttons["operation-run-button"]
        let cancel = window.buttons["operation-cancel-button"]
        XCTAssertTrue(runButton.waitForExistence(timeout: 15))
        waitUntilEnabled(runButton)
        runButton.click()

        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "実行中に「中止」が出ない")
        cancel.click()

        let cancelled = anyElement("operation-cancelled", in: window)
        XCTAssertTrue(cancelled.waitForExistence(timeout: 30), "中止しても「中止しました」と出ない:\n\(operationLines(in: window))")
        XCTAssertFalse(anyElement("operation-succeeded", in: window).exists, "中止したのに完了と表示された")
        XCTAssertFalse(anyElement("operation-failed", in: window).exists, "中止したのに失敗と表示された")
        waitUntilGone(cancel, timeout: 10)
        waitForText(runButton, equals: "もう一度実行", timeout: 10)
    }

    /// 出力欄の全行をつないだもの（失敗したときの手がかり）。
    private func operationLines(in window: XCUIElement) -> String {
        window.staticTexts.matching(identifier: "operation-log-line").allElementsBoundByIndex
            .map { shownText($0) }
            .joined(separator: "\n")
    }

    // MARK: - 中止

    /// Fetch を途中で中止すると「中止しました」と出て、追跡ブランチは進まない。
    func testCancelFetchLeavesRemoteTrackingBranch() throws {
        let bare = try makeOriginWithUpstream()
        let teammate = try cloneTeammate(from: bare)
        let incoming = try teammatePushes(teammate, file: "CartView.swift", text: "struct CartView {}\n", message: "Add cart")
        let before = try gitLine(["rev-parse", "refs/remotes/origin/main"])
        XCTAssertNotEqual(before, incoming, "事前準備: まだ取得していない")
        try slowDownOrigin("uploadpack", program: "upload-pack", seconds: 30)

        let app = launch(action: "fetch")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Fetch — sample-shop")
        runThenCancel(in: window)

        XCTAssertEqual(try gitLine(["rev-parse", "refs/remotes/origin/main"]), before, "中止したのに追跡ブランチが進んだ")
    }

    /// Pull を途中で中止すると「中止しました」と出て、手元のブランチと作業ツリーは変わらない。
    func testCancelPullLeavesBranchUnchanged() throws {
        let bare = try makeOriginWithUpstream()
        let teammate = try cloneTeammate(from: bare)
        try teammatePushes(teammate, file: "CartView.swift", text: "struct CartView {}\n", message: "Add cart")
        let head = try gitLine(["rev-parse", "HEAD"])
        try slowDownOrigin("uploadpack", program: "upload-pack", seconds: 30)

        let app = launch(action: "pull")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Pull — sample-shop")
        runThenCancel(in: window)

        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), head, "中止したのに手元のブランチが進んだ")
        XCTAssertEqual(try statusLines(), [], "中止したのに作業ツリーが変わった")
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent("CartView.swift").path))
    }

    /// Push を途中で中止すると「中止しました」と出て、origin のブランチは進まない。
    func testCancelPushLeavesOriginUnchanged() throws {
        let bare = try makeOriginWithUpstream()
        let sent = try gitLine(["--git-dir", bare.path, "rev-parse", "main"])
        let head = try localCommit(file: "PaymentView.swift", text: "struct PaymentView {}\n", message: "Add payment")
        try slowDownOrigin("receivepack", program: "receive-pack", seconds: 30)

        let app = launch(action: "push")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Push — sample-shop")
        waitForText(anyElement("operation-plan-outgoing", in: window), equals: "出ていく 1 件")
        runThenCancel(in: window)

        XCTAssertEqual(try gitLine(["--git-dir", bare.path, "rev-parse", "main"]), sent, "中止したのに origin のブランチが進んだ")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), head, "手元のコミットは変わらないこと")
        XCTAssertNotEqual(try gitLine(["rev-parse", "refs/remotes/origin/main"]), head, "中止したのに追跡ブランチが進んだ")
    }

    // MARK: - Sync の送受信の予定

    /// 予定の一覧（出ていく・入ってくる）の件名。
    private func planSubjects(_ direction: String, in window: XCUIElement) -> [String] {
        window.staticTexts.matching(identifier: "operation-plan-\(direction)-subject").allElementsBoundByIndex
            .map { shownText($0).trimmingCharacters(in: .whitespaces) }
    }

    /// Sync 画面に、出ていくコミットと入ってくるコミット（最後に取得した時点）が件数と件名つきで並ぶ。
    /// 取得し直してから「予定を更新」を押すと、増えた入ってくるコミットが一覧に出る。
    /// Rebase で Sync すると両方が揃い、もう一度「予定を更新」を押すと、どちらも 0 件になる。
    func testSyncPlanListsCommitsAndRefreshes() throws {
        let bare = try makeOriginWithUpstream()
        let teammate = try cloneTeammate(from: bare)
        try teammatePushes(teammate, file: "CartView.swift", text: "struct CartView {}\n", message: "Add cart")
        try git(["fetch", "origin"])
        try localCommit(file: "PaymentView.swift", text: "struct PaymentView {}\n", message: "Add payment")

        let app = launch(action: "sync")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Sync — sample-shop")

        waitForText(anyElement("operation-plan-outgoing", in: window), equals: "出ていく 1 件")
        waitForText(anyElement("operation-plan-incoming", in: window), equals: "入ってくる 1 件")
        waitUntil("出ていくコミットの件名が並ぶ") { self.planSubjects("outgoing", in: window) == ["Add payment"] }
        waitUntil("入ってくるコミットの件名が並ぶ") { self.planSubjects("incoming", in: window) == ["Add cart"] }

        // teammate がもう 1 つ送る。取得し直すまでは予定に入らない（最後に取得した時点で数える）。
        try teammatePushes(teammate, file: "Coupon.swift", text: "struct Coupon {}\n", message: "Add coupon")
        try git(["fetch", "origin"])
        XCTAssertEqual(planSubjects("incoming", in: window), ["Add cart"], "「予定を更新」を押す前に一覧が変わった")

        let reload = window.buttons["operation-plan-reload"]
        XCTAssertTrue(reload.waitForExistence(timeout: 10), "「予定を更新」が見つからない")
        reload.click()
        waitForText(anyElement("operation-plan-incoming", in: window), equals: "入ってくる 2 件")
        waitUntil("増えたコミットが新しい順に並ぶ") { self.planSubjects("incoming", in: window) == ["Add coupon", "Add cart"] }
        XCTAssertEqual(planSubjects("outgoing", in: window), ["Add payment"])

        chooseSegment("Rebase", in: window)
        let runButton = window.buttons["operation-run-button"]
        waitUntilEnabled(runButton)
        runButton.click()
        let succeeded = anyElement("operation-succeeded", in: window)
        let failed = anyElement("operation-failed", in: window)
        waitUntil("終わりの表示が出る", timeout: 60) { succeeded.exists || failed.exists }
        XCTAssertTrue(succeeded.exists, "Sync が失敗と表示された:\n\(operationLines(in: window))")

        let head = try gitLine(["rev-parse", "HEAD"])
        XCTAssertEqual(try subjects(), ["Add payment", "Add coupon", "Add cart", "first"], "取り込んだ上に手元のコミットが載ること")
        XCTAssertEqual(try gitLine(["--git-dir", bare.path, "rev-parse", "main"]), head, "Sync で送られていない")

        reload.click()
        waitForText(anyElement("operation-plan-outgoing", in: window), equals: "出ていく 0 件")
        waitForText(anyElement("operation-plan-incoming", in: window), equals: "入ってくる 0 件")
        waitUntil("一覧が空になる") {
            self.planSubjects("outgoing", in: window).isEmpty && self.planSubjects("incoming", in: window).isEmpty
        }
    }
}
