import XCTest

/// 調査・受け渡しの画面（Bisect・Blame・Request Pull）を実際に操作して確かめるテスト。名前はすべて架空。
///
/// パッチの適用（Apply Patch）は、パッチのファイルをファイル選択の対話（NSOpenPanel）でしか選べないため対象外。
final class InvestigationUITests: TerrapinUITestCase {
    // MARK: - Bisect

    /// 5 つのコミットのうち 3 番目（Break total）で total.txt が壊れた履歴を作る。
    /// - Returns: 古い順のハッシュ（[0] が first、[2] が壊したコミット、[4] が先端）。
    private func makeBrokenHistory() throws -> [String] {
        var hashes = [try gitLine(["rev-parse", "HEAD"])]
        hashes.append(try commitFile("total=100\n", to: "total.txt", message: "Add total"))
        hashes.append(try commitFile("total=-1\n", to: "total.txt", message: "Break total"))
        hashes.append(try commitFile("tax is included\n", to: "notes.txt", message: "Add tax note"))
        hashes.append(try commitFile("v2\n", to: "README.md", message: "Update readme"))
        return hashes
    }

    /// 作業ツリーの total.txt が壊れているか（無ければ壊れていない）。
    private func isBroken() -> Bool {
        (try? read("total.txt"))?.contains("-1") ?? false
    }

    /// bad を HEAD、good を最初のコミットにして始め、作業ツリーの中身を見て Good / Bad を押していくと、
    /// 壊したコミットが原因として表示される。「終了して元に戻る」で元のブランチと先端に戻る。
    func testBisectFindsBreakingCommitAndFinishes() throws {
        let hashes = try makeBrokenHistory()
        let breaking = hashes[2]

        let app = launch(action: "bisect")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Bisect — sample-shop")

        // bad は既定の HEAD のまま。good に最初のコミットを入れて始める。
        let badField = window.textFields["bisect-bad-field"]
        XCTAssertTrue(badField.waitForExistence(timeout: 15))
        waitForText(badField, equals: "HEAD")
        typeText(hashes[0], into: window.textFields["bisect-good-field"])
        let start = window.buttons["bisect-start"]
        waitUntilEnabled(start)
        start.click()

        let found = anyElement("bisect-found", in: window)
        let good = window.buttons["bisect-good"]
        waitUntil("調べるコミットか、原因が出る") { found.exists || good.exists }

        // 作業ツリー（いま調べているコミット）の total.txt を見て判定する。
        var marks = 0
        while !found.exists {
            XCTAssertLessThan(marks, 4, "4 回判定しても原因が見つからない")
            let tested = try gitLine(["rev-parse", "HEAD"])
            XCTAssertTrue(hashes.contains(tested), "調べているコミットが履歴の中に無い")
            // 画面にも、いま調べているコミット（作業ツリーの HEAD）が出ている。
            XCTAssertTrue(anyElement("bisect-current-commit", in: window).staticTexts[tested].waitForExistence(timeout: 15),
                          "調べているコミット \(tested.prefix(7)) が画面に出ていない")
            let button = window.buttons[isBroken() ? "bisect-bad" : "bisect-good"]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            waitUntilEnabled(button)
            button.click()
            marks += 1
            waitUntil("次のコミットに進むか、原因が見つかる") {
                if found.exists { return true }
                guard let head = try? self.gitLine(["rev-parse", "HEAD"]), head != tested else { return false }
                return button.exists && button.isEnabled
            }
        }

        // 原因のコミット（件名と完全なハッシュ）が表示される。
        let card = anyElement("bisect-found-commit", in: window)
        XCTAssertTrue(card.waitForExistence(timeout: 15), "原因のコミットの情報が出ない")
        XCTAssertTrue(card.staticTexts[breaking].waitForExistence(timeout: 10), "原因のコミットのハッシュが違う")
        XCTAssertTrue(card.staticTexts["Break total"].exists, "原因のコミットの件名が違う")
        // git の側の記録でも同じコミットになっていること。
        // `git bisect log` の文面は git のバージョンで変わりうるので、文面ではなく bisect の参照で確かめる。
        XCTAssertEqual(try gitLine(["rev-parse", "refs/bisect/bad"]), breaking, "git の記録でも原因が一致すること")

        // 終了して元に戻る（確認のダイアログにも同じ文字のボタンがあるので、画面側のボタンを除いて押す）。
        let finish = window.buttons["bisect-finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 10))
        waitUntilEnabled(finish)
        finish.click()
        pressAlertButton(app, title: "終了して元に戻る", excluding: "bisect-finish")

        waitUntil("Bisect が終わる") { !self.gitSucceeds(["bisect", "log"]) }
        XCTAssertEqual(try currentBranch(), "main", "元のブランチに戻っていない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), hashes[4], "元の先端に戻っていない")
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
        XCTAssertTrue(window.buttons["bisect-start"].waitForExistence(timeout: 15), "開始の画面に戻らない")
    }

    // MARK: - Blame

    /// 行ごとに、最後に変えたコミット（短いハッシュ）と作者が出る。
    /// 変えた行を選んで「この行のひとつ前のコミットで Blame し直す」を押すと、調べているコミットがその親になり、
    /// その行は前のコミットと作者の表示に変わる。「戻る」で作業ツリーの表示に戻る。
    func testBlameShowsAuthorsAndBlamesParent() throws {
        let added = try commitFile("let items: [String] = []\nlet total = 0\n", to: "Cart.swift", message: "Add cart")
        let fixed = try commitFile(
            "let items: [String] = []\nlet total = 100\n", to: "Cart.swift", message: "Fix cart total",
            author: "Kana Sample <kana@example.com>"
        )

        let app = launch(action: "blame", selectedFiles: ["Cart.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Blame — sample-shop/Cart.swift")

        waitForText(identifier: "blame-revision", containing: "作業ツリー", in: window)
        waitForText(identifier: "blame-author-1", containing: "Test User", in: window)
        waitForText(identifier: "blame-hash-1", containing: String(added.prefix(8)), in: window)
        waitForText(identifier: "blame-author-2", containing: "Kana Sample", in: window)
        waitForText(identifier: "blame-hash-2", containing: String(fixed.prefix(8)), in: window)

        let parent = window.buttons["blame-parent"]
        XCTAssertTrue(parent.waitForExistence(timeout: 10))
        XCTAssertFalse(parent.isEnabled, "行を選ぶまでは押せないこと")

        // 2 行目を選ぶと、その行のコミットの件名が下に出る。
        let line2 = anyElement("blame-row-2", in: window)
        XCTAssertTrue(line2.waitForExistence(timeout: 10))
        line2.click()
        waitForText(identifier: "blame-selection-summary", containing: "Fix cart total", in: window)

        waitUntilEnabled(parent)
        parent.click()
        waitForText(identifier: "blame-revision", containing: String(fixed.prefix(8)) + "^", in: window)
        // ひとつ前では 1・2 行目とも最初のコミットになる。同じコミットが続く行は、最初の行にだけ作者とハッシュが出る。
        waitForText(identifier: "blame-author-1", containing: "Test User", in: window)
        waitForText(identifier: "blame-hash-1", containing: String(added.prefix(8)), in: window)
        waitUntilGone(anyElement("blame-author-2", in: window))

        // 戻ると、作業ツリーの表示に戻る。
        let back = window.buttons["blame-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        waitUntilEnabled(back)
        back.click()
        waitForText(identifier: "blame-revision", containing: "作業ツリー", in: window)
        waitForText(identifier: "blame-author-2", containing: "Kana Sample", in: window)

        // 調べただけなので、リポジトリは変わらない。
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), fixed)
        XCTAssertEqual(try git(["status", "--porcelain"]), "")
    }

    // MARK: - Request Pull

    /// ローカルの bare リポジトリを origin にして Push 済みのとき、開始点と URL を入れて「依頼文を作る」を押すと、
    /// git request-pull の定型文（The following changes since commit …）が出る。
    func testRequestPullGeneratesMessage() throws {
        let first = try gitLine(["rev-parse", "HEAD"])
        let origin = siblingURL("sample-shop-origin.git")
        try git(["init", "--bare", "-b", "main", origin.path])
        try git(["remote", "add", "origin", origin.path])
        try git(["push", "-u", "origin", "main"])
        try commitFile("struct PaymentView {}\n", to: "PaymentView.swift", message: "Add payment")
        let head = try commitFile("struct Receipt {}\n", to: "Receipt.swift", message: "Add receipt")
        try git(["push", "origin", "main"])
        XCTAssertEqual(try gitLine(["-C", origin.path, "rev-parse", "main"]), head, "事前準備: Push されていない")

        let app = launch(action: "request-pull")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Request Pull — sample-shop")

        // 読み込みが終わると、開始点（上流とのマージベース）と URL（origin）が入る。その後で入れ直す。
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
        let text = shownText(anyElement("request-pull-text", in: window))
        XCTAssertTrue(text.hasPrefix("The following changes since commit"), "依頼文が定型文で始まっていない: \(text)")
        XCTAssertTrue(text.contains("are available in the Git repository at:"), "取得先の案内が無い: \(text)")
        XCTAssertTrue(text.contains(origin.path), "URL が入っていない: \(text)")
        XCTAssertTrue(text.contains("Add payment") && text.contains("Add receipt"), "変更の要約にコミットが無い: \(text)")
        XCTAssertFalse(anyElement("request-pull-error", in: window).exists, "エラーが出ている")
    }
}
