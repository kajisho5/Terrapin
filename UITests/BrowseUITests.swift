import XCTest

/// Repository Browser と Revision Graph の画面を実際に操作して確かめるテスト。名前はすべて架空。
final class BrowseUITests: TerrapinUITestCase {
    // MARK: - Repository Browser

    /// ツリーにファイルとフォルダが出て、フォルダを開いてファイルを選ぶと、コミットされている中身が下見に出る。
    /// 作業ツリーだけの書きかけの変更は出ない（表示しているのは HEAD のコミットの中身）。
    func testRepoBrowserShowsTreeAndCommittedPreview() throws {
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        try write("struct PaymentView {}\n", to: "Sources/PaymentView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add payment view"])
        // コミットしていない書きかけの変更。
        try write("struct PaymentView { let draft = true }\n", to: "Sources/PaymentView.swift")

        let app = launch(action: "repo-browser")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Repository Browser — sample-shop")

        // 表示中のコミットとして、HEAD の件名が出る。
        let commitInfo = anyElement("repo-browser-commit", in: window)
        XCTAssertTrue(commitInfo.waitForExistence(timeout: 30), "表示中のコミットが出ない")
        XCTAssertTrue(shownText(commitInfo).contains("Add payment view"), "HEAD のコミットでない: \(shownText(commitInfo))")

        // 最上位には README.md と Sources が並び、フォルダの中身はまだ出ていない。
        XCTAssertTrue(anyElement("repo-browser-row-README.md", in: window).waitForExistence(timeout: 30), "README.md がツリーに出ない")
        XCTAssertTrue(anyElement("repo-browser-row-Sources", in: window).exists, "Sources がツリーに出ない")
        let fileRow = anyElement("repo-browser-row-Sources/PaymentView.swift", in: window)
        XCTAssertFalse(fileRow.exists, "開く前からフォルダの中身が出ている")

        let disclosure = window.buttons["repo-browser-disclosure-Sources"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 10))
        disclosure.click()
        XCTAssertTrue(fileRow.waitForExistence(timeout: 30), "フォルダを開いても中のファイルが出ない")
        fileRow.click()

        waitForText(anyElement("repo-browser-preview-path", in: window), equals: "Sources/PaymentView.swift")
        let preview = anyElement("repo-browser-preview-text", in: window)
        XCTAssertTrue(preview.waitForExistence(timeout: 30), "中身の下見が出ない")
        XCTAssertTrue(elementContaining("struct PaymentView {}", in: preview).waitForExistence(timeout: 10), "コミットされている中身が出ない")
        XCTAssertFalse(elementContaining("draft", in: preview).exists, "作業ツリーの書きかけの中身が出てはいけない")

        // 画面で見ただけなので、作業ツリーは変わらない。
        XCTAssertEqual(try read("Sources/PaymentView.swift"), "struct PaymentView { let draft = true }\n")
    }

    // MARK: - Revision Graph

    /// main と feature/payment が枝分かれし、main には 2 つのコミットが一直線に続く状態にする。
    /// 節点になるのは、最初のコミット（分岐点）・feature/payment の先端・main の先端の 3 つで、
    /// main の途中のコミット（Update cart）は省かれる。
    private func makeBranches() throws -> (payment: String, middle: String, mainTip: String) {
        try git(["checkout", "-b", "feature/payment"])
        try write("struct PaymentView {}\n", to: "PaymentView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add payment"])
        try git(["checkout", "main"])
        try write("struct CartView {}\n", to: "CartView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Update cart"])
        try write("struct CartView { let total = 0 }\n", to: "CartView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Polish cart"])
        // 節点の識別子に使う短いハッシュ（画面と同じく git の %h）。
        return (
            try gitLine(["log", "-1", "--format=%h", "feature/payment"]),
            try gitLine(["log", "-1", "--format=%h", "main~1"]),
            try gitLine(["log", "-1", "--format=%h", "main"])
        )
    }

    /// ブランチ名の付いた節点が出て、一直線の途中のコミットは省かれる。節点を選ぶと詳細が出る。
    func testRevisionGraphShowsBranchNodes() throws {
        let hashes = try makeBranches()

        let app = launch(action: "revision-graph")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Revision Graph — sample-shop")

        waitForText(anyElement("revision-graph-summary", in: window), equals: "全 4 件のコミットのうち 3 件を表示")

        let payment = anyElement("revision-graph-node-\(hashes.payment)", in: window)
        let mainTip = anyElement("revision-graph-node-\(hashes.mainTip)", in: window)
        XCTAssertTrue(payment.waitForExistence(timeout: 30), "feature/payment の節点が出ない")
        XCTAssertTrue(mainTip.exists, "main の節点が出ない")
        XCTAssertTrue(shownText(payment).contains("feature/payment"), "節点にブランチ名が出ない: \(shownText(payment))")
        XCTAssertTrue(shownText(payment).contains("Add payment"))
        XCTAssertTrue(shownText(mainTip).contains("main"), "節点にブランチ名が出ない: \(shownText(mainTip))")
        XCTAssertTrue(shownText(mainTip).contains("Polish cart"))
        XCTAssertFalse(anyElement("revision-graph-node-\(hashes.middle)", in: window).exists, "一直線の途中のコミットは節点にならない")

        // 節点を選ぶと、右に詳細（節点にした理由）と、そのコミットを見る操作が出る。
        payment.click()
        XCTAssertTrue(elementContaining("節点の理由: 参照あり・先端", in: window).waitForExistence(timeout: 10), "選んだ節点の詳細が出ない")
        XCTAssertTrue(window.buttons["revision-graph-show-commit"].waitForExistence(timeout: 10))
    }

    /// タグの付いたコミットは節点になり、「タグ」のチェックを外すとタグだけの節点は省かれる。
    func testRevisionGraphTagToggle() throws {
        let hashes = try makeBranches()
        try git(["tag", "v1.0.0", "main~1"])

        let app = launch(action: "revision-graph")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Revision Graph — sample-shop")

        // タグは既定で表示する。タグの付いた途中のコミットも節点になる。
        let summary = anyElement("revision-graph-summary", in: window)
        waitForText(summary, equals: "全 4 件のコミットのうち 4 件を表示")
        let tagged = anyElement("revision-graph-node-\(hashes.middle)", in: window)
        XCTAssertTrue(tagged.waitForExistence(timeout: 30), "タグの付いたコミットが節点にならない")
        XCTAssertTrue(shownText(tagged).contains("v1.0.0"), "節点にタグ名が出ない: \(shownText(tagged))")

        let includeTags = window.checkBoxes["revision-graph-include-tags"]
        XCTAssertTrue(includeTags.waitForExistence(timeout: 10))
        includeTags.click()

        waitForText(summary, equals: "全 4 件のコミットのうち 3 件を表示")
        waitUntilGone(tagged)
        // 画面の切り替えだけなので、タグは消えていない。
        XCTAssertEqual(try gitLine(["tag", "--list"]), "v1.0.0")
    }
}
