import XCTest

/// Fetch・Pull の詳細オプション（prune・タグの取得・Rebase・Fast-forward only）と、実行中だけ押せる「中止」を、
/// ローカルの bare リポジトリを origin にして実際に操作して確かめるテスト。名前はすべて架空。
final class TransferOptionsUITests: TerrapinUITestCase {
    // MARK: - 準備

    /// ローカルの bare リポジトリ（origin-shop.git）を origin にし、main を送って上流にする。
    @discardableResult
    private func makeTrackedOrigin() throws -> URL {
        let bare = siblingURL("origin-shop.git")
        try git(["init", "--bare", "-b", "main", bare.path])
        try git(["remote", "add", "origin", bare.path])
        try git(["push", "-u", "origin", "main"])
        return bare
    }

    /// origin を clone した、別の人の作業場所（teammate）。
    private func makeTeammate(from bare: URL) throws -> URL {
        let teammate = siblingURL("teammate")
        try git(["clone", bare.path, teammate.path])
        return teammate
    }

    /// teammate でファイルを書いてコミットする。
    @discardableResult
    private func teammateCommit(_ teammate: URL, file: String, text: String, message: String) throws -> String {
        try text.write(to: teammate.appendingPathComponent(file), atomically: true, encoding: .utf8)
        try git(["-C", teammate.path, "add", "-A"])
        try git(["-C", teammate.path, "commit", "-m", message])
        return try gitLine(["-C", teammate.path, "rev-parse", "HEAD"])
    }

    private func refExists(_ ref: String) -> Bool {
        gitSucceeds(["rev-parse", "--verify", "-q", ref])
    }

    /// オプション欄の「詳細」を開く。
    private func expandOperationDetails(in window: XCUIElement) {
        let triangle = window.disclosureTriangles.firstMatch
        if triangle.waitForExistence(timeout: 10) {
            triangle.click()
            return
        }
        let label = window.staticTexts["詳細"].firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5), "「詳細」が見つからない")
        label.click()
    }

    /// タグの取得の選択肢（メニュー型の Picker）で項目を選ぶ。
    private func chooseTagFetch(_ title: String, in window: XCUIElement, app: XCUIApplication) {
        var picker = window.popUpButtons["operation-fetch-tags"].firstMatch
        if !picker.waitForExistence(timeout: 10) {
            picker = anyElement("operation-fetch-tags", in: window)
        }
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "タグの取得の選択肢が見つからない")
        picker.click()
        let item = app.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "タグの取得のメニューに「\(title)」が出ない")
        item.click()
    }

    /// 実行を押して、終わりの表示（完了または失敗）を待つ。
    /// - Returns: 完了と表示されたら true、失敗と表示されたら false。
    private func runOperation(in window: XCUIElement) -> Bool {
        let runButton = window.buttons["operation-run-button"]
        XCTAssertTrue(runButton.waitForExistence(timeout: 15))
        waitUntilEnabled(runButton)
        runButton.click()
        let succeeded = anyElement("operation-succeeded", in: window)
        let failed = anyElement("operation-failed", in: window)
        waitUntil("終わりの表示が出る", timeout: 60) { succeeded.exists || failed.exists }
        return succeeded.exists
    }

    /// 出力欄の全行をつないだもの。
    private func operationLog(in window: XCUIElement) -> String {
        window.staticTexts.matching(identifier: "operation-log-line").allElementsBoundByIndex
            .map { shownText($0) }
            .joined(separator: "\n")
    }

    // MARK: - Fetch

    /// 「prune」を入れて Fetch すると、リモートで消されたブランチの追跡ブランチが手元から消える。
    func testFetchPruneRemovesDeletedRemoteBranch() throws {
        let bare = try makeTrackedOrigin()
        try git(["push", "origin", "main:feature/payment"])
        XCTAssertTrue(refExists("refs/remotes/origin/feature/payment"), "事前準備: 追跡ブランチがある")
        try git(["--git-dir", bare.path, "branch", "-D", "feature/payment"])

        let app = launch(action: "fetch")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Fetch — sample-shop")
        let prune = window.checkBoxes["operation-prune"]
        XCTAssertTrue(prune.waitForExistence(timeout: 15))
        prune.click()
        XCTAssertTrue(runOperation(in: window), "Fetch が失敗と表示された:\n\(operationLog(in: window))")

        XCTAssertFalse(refExists("refs/remotes/origin/feature/payment"), "消されたブランチの追跡ブランチが残っている")
        XCTAssertTrue(refExists("refs/remotes/origin/main"), "残っているブランチは消えないこと")
    }

    /// prune を入れないときは、リモートで消されたブランチの追跡ブランチが残る（上のテストとの比べ）。
    func testFetchWithoutPruneKeepsDeletedRemoteBranch() throws {
        let bare = try makeTrackedOrigin()
        try git(["push", "origin", "main:feature/payment"])
        try git(["--git-dir", bare.path, "branch", "-D", "feature/payment"])

        let app = launch(action: "fetch")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Fetch — sample-shop")
        XCTAssertTrue(runOperation(in: window), "Fetch が失敗と表示された:\n\(operationLog(in: window))")
        XCTAssertTrue(refExists("refs/remotes/origin/feature/payment"))
    }

    /// 「すべて（--tags）」で Fetch すると、取得するブランチから辿れないコミットのタグも取得する。
    func testFetchAllTagsGetsUnreachableTag() throws {
        let bare = try makeTrackedOrigin()
        let teammate = try makeTeammate(from: bare)
        try git(["-C", teammate.path, "switch", "-c", "experiment"])
        try teammateCommit(teammate, file: "Coupon.swift", text: "struct Coupon {}\n", message: "Try coupon")
        try git(["-C", teammate.path, "tag", "v0.9-experiment"])
        // ブランチは送らず、タグだけを送る。
        try git(["-C", teammate.path, "push", "origin", "v0.9-experiment"])
        XCTAssertFalse(refExists("refs/tags/v0.9-experiment"), "事前準備")

        let app = launch(action: "fetch")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Fetch — sample-shop")
        expandOperationDetails(in: window)
        chooseTagFetch("すべて（--tags）", in: window, app: app)
        XCTAssertTrue(runOperation(in: window), "Fetch が失敗と表示された:\n\(operationLog(in: window))")

        XCTAssertTrue(refExists("refs/tags/v0.9-experiment"), "--tags で取得したタグが無い")
    }

    /// 「取得しない（--no-tags）」で Fetch すると、ブランチは進むが、そのコミットに付いたタグは取得しない。
    func testFetchNoTagsSkipsTagOnFetchedCommit() throws {
        let bare = try makeTrackedOrigin()
        let teammate = try makeTeammate(from: bare)
        let cart = try teammateCommit(teammate, file: "CartView.swift", text: "struct CartView {}\n", message: "Add cart")
        try git(["-C", teammate.path, "tag", "v1.0"])
        try git(["-C", teammate.path, "push", "origin", "main", "v1.0"])

        let app = launch(action: "fetch")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Fetch — sample-shop")
        expandOperationDetails(in: window)
        chooseTagFetch("取得しない（--no-tags）", in: window, app: app)
        XCTAssertTrue(runOperation(in: window), "Fetch が失敗と表示された:\n\(operationLog(in: window))")

        XCTAssertEqual(try gitLine(["rev-parse", "refs/remotes/origin/main"]), cart, "ブランチは取得すること")
        XCTAssertFalse(refExists("refs/tags/v1.0"), "--no-tags なのにタグを取得した")
    }

    /// 「中止」は実行中だけ出て押せ、終わると消える（代わりに「もう一度実行」が出る）。
    /// ローカルの取得はすぐ終わるので、取得の相手（upload-pack）を数秒待ってから動くスクリプトに差し替えて、実行中を作る。
    /// 実行役（サンドボックスの中）が書いたスクリプトには隔離の印が付き、アプリから動く git はそれを直接実行できない。
    /// git は uploadpack の設定をシェルで実行するので、`/bin/sh` にスクリプトを読ませる形で指定する。
    func testCancelButtonOnlyWhileRunning() throws {
        try makeTrackedOrigin()
        let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        let gitPath = candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/git"
        let slow = siblingURL("slow-upload-pack.sh")
        try "#!/bin/sh\nsleep 4\nexec '\(gitPath)' upload-pack \"$@\"\n".write(to: slow, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slow.path)
        try git(["config", "remote.origin.uploadpack", "/bin/sh '\(slow.path)'"])

        let app = launch(action: "fetch")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Fetch — sample-shop")
        let runButton = window.buttons["operation-run-button"]
        let cancel = window.buttons["operation-cancel-button"]
        XCTAssertTrue(runButton.waitForExistence(timeout: 15))
        XCTAssertFalse(cancel.exists, "実行前は「中止」が無いこと")
        waitUntilEnabled(runButton)
        runButton.click()

        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "実行中に「中止」が出ない")
        XCTAssertTrue(cancel.isEnabled, "実行中は「中止」を押せること")
        XCTAssertFalse(runButton.exists, "実行中は実行ボタンが無いこと")

        XCTAssertTrue(anyElement("operation-succeeded", in: window).waitForExistence(timeout: 60), "Fetch が終わらない:\n\(operationLog(in: window))")
        waitUntilGone(cancel, timeout: 10)
        waitForText(runButton, equals: "もう一度実行", timeout: 10)
        XCTAssertTrue(runButton.isEnabled, "終わったあとは、もう一度実行できること")
    }

    // MARK: - Pull

    /// 手元と origin の両方に別々のコミットがある状態を作る。
    /// - Returns: origin 側（teammate）のコミットと、手元のコミット。
    private func makeDivergedHistory() throws -> (remote: String, local: String) {
        let bare = try makeTrackedOrigin()
        let teammate = try makeTeammate(from: bare)
        let remote = try teammateCommit(teammate, file: "CartView.swift", text: "struct CartView {}\n", message: "Add cart")
        try git(["-C", teammate.path, "push", "origin", "main"])
        try write("struct PaymentView {}\n", to: "PaymentView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add payment"])
        return (remote, try gitLine(["rev-parse", "HEAD"]))
    }

    /// 取り込み方を「Rebase」にして Pull すると、手元のコミットが origin の先に付け直され、履歴が一直線になる。
    func testPullRebaseMakesLinearHistory() throws {
        let (remote, local) = try makeDivergedHistory()

        let app = launch(action: "pull")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Pull — sample-shop")
        chooseSegment("Rebase", in: window)
        XCTAssertTrue(runOperation(in: window), "Pull が失敗と表示された:\n\(operationLog(in: window))")

        XCTAssertEqual(try subjects(), ["Add payment", "Add cart", "first"])
        XCTAssertEqual(try gitLine(["rev-list", "--merges", "HEAD"]), "", "マージのコミットができてはいけない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD~1"]), remote, "origin のコミットの上に付け直されること")
        XCTAssertNotEqual(try gitLine(["rev-parse", "HEAD"]), local, "手元のコミットは作り直される")
        XCTAssertEqual(try statusLines(), [])
    }

    /// 取り込み方を「Fast-forward only」にして、早送りできない状態で Pull すると、失敗と表示され、
    /// 理由（git の出力）が出力欄に出る。手元の履歴は変わらない。
    func testPullFastForwardOnlyFailsWhenDiverged() throws {
        let (_, local) = try makeDivergedHistory()

        let app = launch(action: "pull")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Pull — sample-shop")
        chooseSegment("Fast-forward only", in: window)
        XCTAssertFalse(runOperation(in: window), "早送りできないのに完了と表示された")

        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), local, "手元の履歴が変わってはいけない")
        XCTAssertEqual(try statusLines(), [])
        // 理由は git の出力のまま見せる（英語の表示なら fast-forward という語を含む）。
        waitUntil("出力欄に理由が出る") { self.operationLog(in: window).lowercased().contains("fast-forward") }
    }
}
