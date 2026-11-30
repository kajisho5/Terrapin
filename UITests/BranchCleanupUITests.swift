import XCTest

// MARK: - 掃除の窓のテストで使うリポジトリ（名前はすべて架空）

extension TerrapinUITestCase {
    /// 取り込み済み・上流が消えた・squash・別の作業ツリー・未取り込み、のブランチがそろったリポジトリを作る。
    ///
    /// - `feature/payment`: origin/main に取り込み済み（上流あり）。
    /// - `fix/tax-rounding`: 取り込み済みで、上流は削除済み。
    /// - `feature/receipt`: まとめて 1 個のコミットにして取り込み済み（squash）で、上流は削除済み。origin/main からは辿れない。
    /// - `release/1.x`: 取り込み済みだが、別の作業ツリーで使用中。
    /// - `wip/cart`: 取り込まれていないコミットが 2 個。
    /// - Returns: bare の origin の場所。
    @discardableResult
    func prepareBranchCleanupRepository() throws -> URL {
        let origin = siblingURL("origin-shop.git")
        try git(["init", "--bare", "-b", "main", origin.path])
        try git(["remote", "add", "origin", origin.path])
        try git(["push", "-u", "origin", "main"])

        try makeCleanupBranch("feature/payment", files: ["Payment.swift"], push: true)
        try git(["merge", "--no-ff", "-m", "Merge feature/payment", "feature/payment"])
        try makeCleanupBranch("fix/tax-rounding", files: ["Tax.swift"], push: true)
        try git(["merge", "--no-ff", "-m", "Merge fix/tax-rounding", "fix/tax-rounding"])
        try makeCleanupBranch("feature/receipt", files: ["Receipt.swift", "ReceiptRow.swift"], push: true)
        try git(["merge", "--squash", "feature/receipt"])
        try git(["commit", "-m", "Add receipt (squashed)"])
        try makeCleanupBranch("release/1.x", files: ["Release.swift"], push: false)
        try git(["merge", "--no-ff", "-m", "Merge release/1.x", "release/1.x"])
        try git(["push", "origin", "main"])
        try git(["push", "origin", "--delete", "fix/tax-rounding", "feature/receipt"])
        try git(["fetch", "--prune", "origin"])
        try git(["worktree", "add", siblingURL("release-worktree").path, "release/1.x"])
        try makeCleanupBranch("wip/cart", files: ["Cart.swift", "CartRow.swift"], push: false)
        return origin
    }

    /// main から枝を作り、ファイルごとにコミットを 1 つのせて、main に戻る。
    func makeCleanupBranch(_ name: String, files: [String], push: Bool) throws {
        try git(["checkout", "-b", name, "main"])
        for file in files {
            try write("// \(name)\n", to: file)
            try git(["add", "-A"])
            try git(["commit", "-m", "Add \(file)"])
        }
        if push { try git(["push", "-u", "origin", name]) }
        try git(["checkout", "main"])
    }

    /// 手元のブランチの先端（完全なハッシュ）。無ければ nil。
    func branchTip(_ name: String) -> String? {
        guard gitSucceeds(["rev-parse", "--verify", "-q", "refs/heads/" + name]) else { return nil }
        return try? gitLine(["rev-parse", "--verify", "refs/heads/" + name])
    }

    /// Terrapin が控えのために結んだ参照（`refs/terrapin/`）の名前。
    func undoRefNames() throws -> [String] {
        try git(["for-each-ref", "--format=%(refname)", "refs/terrapin"]).split(separator: "\n").map(String.init)
    }
}

/// Clean Up Branches の窓（Issue #86）を実際に操作して確かめるテスト。結果は git の状態で確かめる。
final class BranchCleanupUITests: TerrapinUITestCase {
    private let windowTitle = "Clean Up Branches — sample-shop"

    /// 候補が理由つきで出て、初めのチェックは「確実に取り込み済み」のものだけに入る。現在のブランチなどは選べない。
    func testListsCandidatesWithReasonsAndInitialChecks() throws {
        try prepareBranchCleanupRepository()
        let app = launch(action: "branch-cleanup")
        let window = waitForWindow(app, title: windowTitle)

        let payment = window.checkBoxes["branch-cleanup-check-feature/payment"]
        XCTAssertTrue(payment.waitForExistence(timeout: 20), "feature/payment が候補に出ない")
        XCTAssertEqual(payment.value as? Int, 1, "取り込み済みのブランチには初めからチェックが入ること")
        XCTAssertEqual(window.checkBoxes["branch-cleanup-check-fix/tax-rounding"].value as? Int, 1)
        let receipt = window.checkBoxes["branch-cleanup-check-feature/receipt"]
        XCTAssertTrue(receipt.exists, "上流が消えたブランチも候補に出ること")
        XCTAssertEqual(receipt.value as? Int, 0, "取り込み先から辿れないブランチには、初めはチェックを入れないこと")

        waitForText(identifier: "branch-cleanup-reason-feature/payment", containing: "origin/main に取り込み済み", in: window)
        waitForText(identifier: "branch-cleanup-reason-fix/tax-rounding", containing: "取り込み済み・上流は削除済み", in: window)
        waitForText(identifier: "branch-cleanup-reason-feature/receipt", containing: "origin/main からは辿れません", in: window)
        waitForText(identifier: "branch-cleanup-skipped-main", containing: "現在のブランチ", in: window)
        waitForText(identifier: "branch-cleanup-skipped-release/1.x", containing: "別の作業ツリーで使用中", in: window)
        waitForText(identifier: "branch-cleanup-skipped-wip/cart", containing: "取り込まれていないコミットが 2 個", in: window)

        // 候補から外したものは選べない。消せる側には出ない。
        for name in ["main", "release/1.x", "wip/cart"] {
            let box = window.checkBoxes["branch-cleanup-skipped-check-\(name)"]
            XCTAssertTrue(box.exists, "\(name) が「候補から外したもの」に出ない")
            XCTAssertFalse(box.isEnabled, "\(name) は選べないこと")
            XCTAssertFalse(window.checkBoxes["branch-cleanup-check-\(name)"].exists, "\(name) が消せるブランチに出ている")
        }

        let deleteButton = window.buttons["branch-cleanup-delete"]
        XCTAssertTrue(shownText(deleteButton).contains("選んだ 2 個を削除"), shownText(deleteButton))
        XCTAssertTrue(deleteButton.isEnabled)

        // 要確認のブランチの行を選ぶと、説明と、確かめるための入口が出る。
        anyElement("branch-cleanup-reason-feature/receipt", in: window).click()
        waitForText(identifier: "branch-cleanup-review-text", containing: "squash", in: window)
        XCTAssertTrue(window.buttons["branch-cleanup-review-log"].exists)
        XCTAssertTrue(window.buttons["branch-cleanup-review-diff"].exists)

        // 「上流が消えたブランチも候補にする」を切ると、辿れないものは候補から外れる。
        window.checkBoxes["branch-cleanup-include-gone"].click()
        waitForText(identifier: "branch-cleanup-skipped-feature/receipt", containing: "取り込まれていないコミットが 2 個", in: window)
        XCTAssertFalse(window.checkBoxes["branch-cleanup-check-feature/receipt"].exists)
        XCTAssertEqual(window.checkBoxes["branch-cleanup-check-feature/payment"].value as? Int, 1)

        // 開いて眺めただけでは、何も変わらない。
        XCTAssertEqual(
            Set(try localBranches()), ["main", "feature/payment", "fix/tax-rounding", "feature/receipt", "release/1.x", "wip/cart"]
        )
        XCTAssertEqual(try undoRefNames(), [])
        app.terminate()
    }

    /// 選んだブランチを消すと、手元からだけ消える。「元に戻す」で、先端と上流の設定が元どおりになる。
    func testDeleteSelectedThenRestore() throws {
        let origin = try prepareBranchCleanupRepository()
        let paymentTip = try XCTUnwrap(branchTip("feature/payment"))
        let taxTip = try XCTUnwrap(branchTip("fix/tax-rounding"))
        let remoteBefore = try git(["--git-dir", origin.path, "for-each-ref", "--format=%(refname) %(objectname)"])

        let app = launch(action: "branch-cleanup")
        let window = waitForWindow(app, title: windowTitle)
        let deleteButton = window.buttons["branch-cleanup-delete"]
        XCTAssertTrue(window.checkBoxes["branch-cleanup-check-feature/payment"].waitForExistence(timeout: 20))
        waitUntilEnabled(deleteButton)
        deleteButton.click()
        // 確認を出す前には消さない。
        XCTAssertTrue(app.buttons["削除"].firstMatch.waitForExistence(timeout: 10), "確認のダイアログが出ない")
        XCTAssertNotNil(branchTip("feature/payment"))
        pressAlertButton(app, title: "削除")

        waitUntil("選んだ 2 個が手元から消える") {
            self.branchTip("feature/payment") == nil && self.branchTip("fix/tax-rounding") == nil
        }
        waitForText(identifier: "branch-cleanup-done", containing: "2 個のブランチを削除しました", in: window)
        waitForText(identifier: "branch-cleanup-result-feature/payment", containing: paymentTip, in: window)
        waitForText(identifier: "branch-cleanup-result-fix/tax-rounding", containing: taxTip, in: window)
        // 選んでいないものは残る。リモート側は変わらない。
        XCTAssertEqual(Set(try localBranches()), ["main", "feature/receipt", "release/1.x", "wip/cart"])
        XCTAssertEqual(try git(["--git-dir", origin.path, "for-each-ref", "--format=%(refname) %(objectname)"]), remoteBefore)
        // 先端は、ブランチの一覧に出ない参照に結んで残してある。Push の「すべてのブランチ」にも出ない。
        XCTAssertEqual(try undoRefNames().count, 2)
        XCTAssertFalse(try git(["branch", "--all", "--format=%(refname)"]).contains("refs/terrapin"))
        XCTAssertFalse(try git(["push", "--all", "--dry-run", "--porcelain", "origin"]).contains("refs/terrapin"))

        // 1 個だけ戻す。
        window.buttons["branch-cleanup-restore-feature/payment"].click()
        waitUntil("feature/payment が戻る") { self.branchTip("feature/payment") == paymentTip }
        XCTAssertTrue(anyElement("branch-cleanup-restored-feature/payment", in: window).waitForExistence(timeout: 10))
        XCTAssertEqual(try gitLine(["config", "--get", "branch.feature/payment.remote"]), "origin")
        XCTAssertEqual(try gitLine(["config", "--get", "branch.feature/payment.merge"]), "refs/heads/feature/payment")
        XCTAssertNil(branchTip("fix/tax-rounding"))

        // 残りは「すべて元に戻す」で戻す。
        let restoreAll = window.buttons["branch-cleanup-restore-all"]
        waitUntilEnabled(restoreAll)
        restoreAll.click()
        waitUntil("fix/tax-rounding が戻る") { self.branchTip("fix/tax-rounding") == taxTip }
        XCTAssertEqual(try gitLine(["config", "--get", "branch.fix/tax-rounding.merge"]), "refs/heads/fix/tax-rounding")
        waitUntil("控えの参照が片付く") { (try? self.undoRefNames()) == [] }
        let disabled = expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: restoreAll)
        wait(for: [disabled], timeout: 10)

        window.buttons["branch-cleanup-close"].click()
        waitUntilGone(window)
        app.terminate()
    }

    /// 取り込み先から辿れないブランチは、自分でチェックを入れ、2 段目の確認にも答えたときだけ消える。消したあとも戻せる。
    func testUnreachableBranchNeedsSecondConfirmation() throws {
        try prepareBranchCleanupRepository()
        let receiptTip = try XCTUnwrap(branchTip("feature/receipt"))
        let app = launch(action: "branch-cleanup")
        let window = waitForWindow(app, title: windowTitle)

        let receipt = window.checkBoxes["branch-cleanup-check-feature/receipt"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 20))
        // ほかのチェックを外し、要確認の 1 個だけにする。
        window.checkBoxes["branch-cleanup-check-feature/payment"].click()
        window.checkBoxes["branch-cleanup-check-fix/tax-rounding"].click()
        receipt.click()
        let deleteButton = window.buttons["branch-cleanup-delete"]
        waitUntil("選んだ数が 1 個になる") { self.shownText(deleteButton).contains("選んだ 1 個を削除") }
        deleteButton.click()
        pressAlertButton(app, title: "削除")
        // 2 段目の確認が出るまでは消さない。
        XCTAssertTrue(app.buttons["強制的に削除"].firstMatch.waitForExistence(timeout: 10), "2 段目の確認が出ない")
        XCTAssertEqual(branchTip("feature/receipt"), receiptTip)
        pressAlertButton(app, title: "強制的に削除")

        waitUntil("feature/receipt が消える") { self.branchTip("feature/receipt") == nil }
        XCTAssertNotNil(branchTip("feature/payment"), "チェックを外したブランチは残ること")
        XCTAssertNotNil(branchTip("fix/tax-rounding"))

        // どのブランチからも辿れないコミットでも、戻せる。上流の設定（消えた上流の名前）も戻る。
        window.buttons["branch-cleanup-restore-feature/receipt"].click()
        waitUntil("feature/receipt が戻る") { self.branchTip("feature/receipt") == receiptTip }
        XCTAssertEqual(try gitLine(["config", "--get", "branch.feature/receipt.merge"]), "refs/heads/feature/receipt")
        app.terminate()
    }

    /// 2 段目の確認でキャンセルすると、何も消えない。
    func testCancellingSecondConfirmationDeletesNothing() throws {
        try prepareBranchCleanupRepository()
        let before = Set(try localBranches())
        let app = launch(action: "branch-cleanup")
        let window = waitForWindow(app, title: windowTitle)
        let all = window.checkBoxes["branch-cleanup-check-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        all.click()
        let deleteButton = window.buttons["branch-cleanup-delete"]
        waitUntil("3 個とも選ばれる") { self.shownText(deleteButton).contains("選んだ 3 個を削除") }
        deleteButton.click()
        pressAlertButton(app, title: "削除")
        XCTAssertTrue(app.buttons["強制的に削除"].firstMatch.waitForExistence(timeout: 10), "2 段目の確認が出ない")
        pressAlertButton(app, title: "キャンセル")

        waitUntilEnabled(deleteButton)
        XCTAssertEqual(Set(try localBranches()), before)
        XCTAssertEqual(try undoRefNames(), [])
        app.terminate()
    }

    /// 濁点つきの日本語の名前のブランチも、消して戻せる。
    func testJapaneseBranchNameCanBeDeletedAndRestored() throws {
        try prepareBranchCleanupRepository()
        let name = "機能/ガード追加"
        try makeCleanupBranch(name, files: ["Guard.swift"], push: true)
        try git(["merge", "--no-ff", "-m", "Merge guard", name])
        try git(["push", "origin", "main"])
        let tip = try XCTUnwrap(branchTip(name))

        let app = launch(action: "branch-cleanup")
        let window = waitForWindow(app, title: windowTitle)
        let box = window.checkBoxes["branch-cleanup-check-\(name)"]
        XCTAssertTrue(box.waitForExistence(timeout: 20), "日本語の名前のブランチが候補に出ない")
        XCTAssertEqual(box.value as? Int, 1)
        // ほかのチェックを外し、このブランチだけを消す。
        window.checkBoxes["branch-cleanup-check-feature/payment"].click()
        window.checkBoxes["branch-cleanup-check-fix/tax-rounding"].click()
        let deleteButton = window.buttons["branch-cleanup-delete"]
        waitUntil("選んだ数が 1 個になる") { self.shownText(deleteButton).contains("選んだ 1 個を削除") }
        deleteButton.click()
        pressAlertButton(app, title: "削除")
        waitUntil("日本語の名前のブランチが消える") { self.branchTip(name) == nil }

        window.buttons["branch-cleanup-restore-\(name)"].click()
        waitUntil("日本語の名前のブランチが戻る") { self.branchTip(name) == tip }
        XCTAssertEqual(try gitLine(["config", "--get", "branch.\(name).remote"]), "origin")
        app.terminate()
    }

    /// mirror のリモートがあるリポジトリでは、控えの参照を作らず、あとで戻せないことがあると知らせる。
    func testMirrorRemoteShowsNoticeAndKeepsNoUndoRefs() throws {
        try prepareBranchCleanupRepository()
        let mirror = siblingURL("mirror-shop.git")
        try git(["init", "--bare", "-b", "main", mirror.path])
        try git(["remote", "add", "--mirror=push", "backup", mirror.path])
        let paymentTip = try XCTUnwrap(branchTip("feature/payment"))

        let app = launch(action: "branch-cleanup")
        let window = waitForWindow(app, title: windowTitle)
        XCTAssertTrue(window.checkBoxes["branch-cleanup-check-feature/payment"].waitForExistence(timeout: 20))
        waitForText(identifier: "branch-cleanup-footnote", containing: "mirror のリモートがあるため", in: window)
        let deleteButton = window.buttons["branch-cleanup-delete"]
        waitUntilEnabled(deleteButton)
        deleteButton.click()
        pressAlertButton(app, title: "削除")
        waitUntil("選んだ 2 個が手元から消える") {
            self.branchTip("feature/payment") == nil && self.branchTip("fix/tax-rounding") == nil
        }
        waitForText(identifier: "branch-cleanup-mirror-notice", containing: "backup", in: window)
        XCTAssertEqual(try undoRefNames(), [], "mirror のリモートがあるのに、控えの参照を作っている")

        // 掃除の前なら、参照が無くても戻せる。
        window.buttons["branch-cleanup-restore-feature/payment"].click()
        waitUntil("feature/payment が戻る") { self.branchTip("feature/payment") == paymentTip }
        app.terminate()
    }

    /// Browse All Refs の上の帯のボタンから開ける。
    func testOpensFromRefBrowser() throws {
        try prepareBranchCleanupRepository()
        let app = launch(action: "refs")
        let browser = waitForWindow(app, title: "Browse All Refs — sample-shop")
        let button = browser.buttons["ref-browser-cleanup"]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "Browse All Refs に Clean Up Branches のボタンが無い")
        button.click()
        let window = waitForWindow(app, title: windowTitle)
        XCTAssertTrue(window.checkBoxes["branch-cleanup-check-feature/payment"].waitForExistence(timeout: 20))
        app.terminate()
    }
}

/// 英語の画面で、主な文言が英語で出ること。
final class BranchCleanupEnglishUITests: TerrapinUITestCase {
    override var launchLanguage: [String] { UITestLanguage.english }

    func testWindowIsShownInEnglish() throws {
        try prepareBranchCleanupRepository()
        let app = launch(action: "branch-cleanup")
        let window = waitForWindow(app, title: "Clean Up Branches — sample-shop")
        XCTAssertTrue(window.checkBoxes["branch-cleanup-check-feature/payment"].waitForExistence(timeout: 20))
        waitForText(identifier: "branch-cleanup-reason-feature/payment", containing: "Merged into origin/main", in: window)
        waitForText(identifier: "branch-cleanup-reason-feature/receipt", containing: "Not reachable from origin/main", in: window)
        waitForText(identifier: "branch-cleanup-skipped-wip/cart", containing: "2 commits are not merged", in: window)
        let deleteButton = window.buttons["branch-cleanup-delete"]
        XCTAssertTrue(shownText(deleteButton).contains("Delete 2 Selected"), shownText(deleteButton))
        app.terminate()
    }
}
