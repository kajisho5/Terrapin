import XCTest

// MARK: - 撮影用のリポジトリの準備（名前はすべて架空）

/// 撮影用の履歴のコミット（ハッシュ）。
struct GalleryHistory {
    let first: String
    let cart: String
    let paymentView: String
    let cardCheck: String
    let readme: String
    let merge: String
    let total: String
    let origin: URL
}

extension GalleryUITestCase {
    /// 枝分かれのある履歴を作る。
    /// main: first → Add cart view → Update readme → Merge feature/payment（Kana Sample の 2 コミット）→ Add total calculation。
    /// タグ v1.0（注釈つき）、bare の origin（main と feature/payment を送り済み。main は 1 つ先に進んでいる）。
    @discardableResult
    func prepareGalleryHistory() throws -> GalleryHistory {
        let first = try gitLine(["rev-parse", "HEAD"])
        for folder in ["Sources/Cart", "Sources/Payment"] {
            try FileManager.default.createDirectory(at: repo.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let cart = try commitFile(
            "struct CartView {\n    var items: [String] = []\n    var isEmpty: Bool { items.isEmpty }\n}\n",
            to: "Sources/Cart/CartView.swift", message: "Add cart view"
        )
        try git(["checkout", "-b", "feature/payment"])
        let kana = "Kana Sample <kana@example.com>"
        let paymentView = try commitFile(
            "struct PaymentView {}\n", to: "Sources/Payment/PaymentView.swift", message: "Add payment view", author: kana
        )
        let cardCheck = try commitFile(
            "struct PaymentView {\n    func isValid(card: String) -> Bool { card.count == 16 }\n}\n",
            to: "Sources/Payment/PaymentView.swift", message: "Validate card number", author: kana
        )
        try git(["checkout", "main"])
        let readme = try commitFile("# sample-shop\n\nv2\n", to: "README.md", message: "Update readme")
        try git(["merge", "--no-ff", "-m", "Merge feature/payment", "feature/payment"])
        let merge = try gitLine(["rev-parse", "HEAD"])
        try git(["tag", "-a", "v1.0", "-m", "First release"])

        let origin = siblingURL("origin-shop.git")
        try git(["init", "--bare", "-b", "main", origin.path])
        try git(["remote", "add", "origin", origin.path])
        try git(["push", "-u", "origin", "main"])
        try git(["push", "origin", "feature/payment", "v1.0"])
        let total = try commitFile(
            "struct Total {\n    let yen: Int\n}\n", to: "Sources/Cart/Total.swift", message: "Add total calculation"
        )
        return GalleryHistory(
            first: first, cart: cart, paymentView: paymentView, cardCheck: cardCheck, readme: readme, merge: merge,
            total: total, origin: origin
        )
    }

    /// 作業ツリーに変更を作る（変更 2 つ・索引に載せた新しいファイル 1 つ・未追跡 1 つ）。
    func makeGalleryWorkingChanges() throws {
        try write("# sample-shop\n\nv3\n\nAdded the payment screen.\n", to: "README.md")
        try write(
            "struct CartView {\n    var items: [String] = []\n    var isEmpty: Bool { items.isEmpty }\n    var count: Int { items.count }\n}\n",
            to: "Sources/Cart/CartView.swift"
        )
        try write("struct Receipt {\n    let number: String\n}\n", to: "Sources/Payment/Receipt.swift")
        try git(["add", "--", "Sources/Payment/Receipt.swift"])
        try write("memo\n", to: "notes.txt")
    }

    /// origin に別の人のコミットを 1 つ足し、手元で fetch しておく（Pull・Sync の「入ってくるコミット」用）。
    func makeGalleryIncomingCommit(_ history: GalleryHistory) throws {
        let teammate = siblingURL("teammate")
        try git(["clone", history.origin.path, teammate.path])
        try "struct Coupon {}\n".write(to: teammate.appendingPathComponent("Coupon.swift"), atomically: true, encoding: .utf8)
        try git(["-C", teammate.path, "add", "-A"])
        try git(["-C", teammate.path, "commit", "-m", "Add coupon", "--author", "Kana Sample <kana@example.com>"])
        try git(["-C", teammate.path, "push", "origin", "main"])
        try git(["fetch", "origin"])
    }

    /// 対話式の Rebase の一覧用の枝を作る: v1.0 から分かれた feature/receipt に 3 コミット（今のブランチは feature/receipt になる）。
    /// 日本語と英語の画面一覧で同じ絵柄にするため、ここにまとめている。
    /// - Returns: 足した 3 コミットのハッシュ（古い順）。
    func prepareGalleryRebaseBranch() throws -> [String] {
        try prepareGalleryHistory()
        try git(["checkout", "-b", "feature/receipt", "v1.0"])
        var hashes: [String] = []
        hashes.append(try commitFile("struct Receipt {}\n", to: "Receipt.swift", message: "Add receipt"))
        hashes.append(try commitFile("struct Receipt {\n    let number: String\n}\n", to: "Receipt.swift", message: "Add receipt number"))
        hashes.append(try commitFile("struct ReceiptView {}\n", to: "ReceiptView.swift", message: "Show receipt"))
        return hashes
    }

    /// README.md と CartView.swift が競合した Merge の途中の状態を作る（main に feature/checkout を合わせて止まったところ）。
    /// 日本語と英語の画面一覧で同じ絵柄にするため、ここにまとめている。
    func prepareGalleryConflict() throws {
        try prepareGalleryHistory()
        try git(["checkout", "-b", "feature/checkout"])
        try write("# sample-shop\n\ncheckout side\n", to: "README.md")
        try write("struct CartView {\n    var items: [String] = [\"checkout\"]\n}\n", to: "Sources/Cart/CartView.swift")
        try git(["commit", "-am", "Change readme and cart on checkout"])
        try git(["checkout", "main"])
        try write("# sample-shop\n\nmain side\n", to: "README.md")
        try write("struct CartView {\n    var items: [String] = [\"main\"]\n}\n", to: "Sources/Cart/CartView.swift")
        try git(["commit", "-am", "Change readme and cart on main"])
        XCTAssertFalse(gitSucceeds(["merge", "feature/checkout"]), "事前準備: マージが競合で止まること")
    }

    /// 窓を ⌘W で閉じ、消えるまで待つ（消えなくても撮影は続ける）。
    func galleryClose(_ window: XCUIElement) {
        guard window.exists else { return }
        window.typeKey("w", modifierFlags: .command)
        let deadline = Date().addingTimeInterval(10)
        while window.exists, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
    }

    /// どれか 1 つが出るまで待つ（読み込みの結果で出る部品が変わる画面向け）。
    @discardableResult
    func galleryWaitAny(_ elements: [XCUIElement], timeout: TimeInterval = 30, _ description: String) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if elements.contains(where: { $0.exists }) { return true }
            Thread.sleep(forTimeInterval: 0.3)
        } while Date() < deadline
        print("gallery: not found: \(description)")
        return false
    }
}

// MARK: - 日常よく使う画面（毎回撮る組）

/// 各画面を「中身の入った状態」で開き、窓だけをライトとダークで撮る。はみ出し・重なりは指摘として残す。
/// 撮った画像は `Scripts/build-gallery.py` で一覧のページにする。
final class ScreenshotGalleryUITests: GalleryUITestCase {
    // MARK: Commit・差分

    func testCommit() throws {
        try prepareGalleryHistory()
        try makeGalleryWorkingChanges()
        galleryRun(launch: { galleryLaunch(action: "commit", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Commit — sample-shop")
            let row = anyElement("commit-path-Sources/Cart/CartView.swift", in: window)
            if galleryWait(row, "Commit の行") { row.click() }
            galleryWait(anyElement("diff-content", in: window), timeout: 15, "Commit の差分")
            galleryCapture(GalleryShot(id: "commit", title: "Commit（変更のあるファイル）", order: 100), of: window, app: app)
        }
    }

    func testDiffTextAndSideBySide() throws {
        try prepareGalleryHistory()
        try makeGalleryWorkingChanges()
        galleryRun(launch: {
            galleryLaunch(action: "diff", selecting: ["README.md", "Sources/Cart/CartView.swift"], environment: $0)
        }) { app in
            let window = waitForWindow(app, title: "Diff — sample-shop")
            let file = anyElement("diff-file-Sources/Cart/CartView.swift", in: window)
            if galleryWait(file, "差分のファイル一覧") { file.click() }
            galleryWait(anyElement("diff-content", in: window), "差分の中身")
            galleryCapture(GalleryShot(id: "diff-unified", title: "差分（テキスト・Unified）", order: 110), of: window, app: app)
            chooseSegment("Side by Side", in: window)
            galleryCapture(GalleryShot(id: "diff-side-by-side", title: "差分（左右 2 列）", order: 120), of: window, app: app)
        }
    }

    func testDiffImage() throws {
        try writeGalleryPNG(red: 0.15, green: 0.45, blue: 0.85, to: "Assets/logo.png")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add logo"])
        try writeGalleryPNG(red: 0.85, green: 0.35, blue: 0.2, to: "Assets/logo.png")
        galleryRun(launch: { galleryLaunch(action: "diff", selecting: ["Assets/logo.png"], environment: $0) }) { app in
            let window = waitForWindow(app, title: "Diff — sample-shop")
            galleryWait(anyElement("image-diff-view", in: window), "画像の比較")
            galleryCapture(GalleryShot(id: "diff-image", title: "差分（画像の比較）", order: 130), of: window, app: app)
        }
    }

    // MARK: 履歴とコミットを指定して開く画面

    /// 履歴（すべてのブランチ）・詳細・統計のシートを撮り、同じ起動のままショートカットメニューから Reset・Cherry-pick・Revert Commit を開いて撮る。
    func testLogAndCommitActions() throws {
        let history = try prepareGalleryHistory()
        galleryRun(launch: { galleryLaunch(action: "log", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Log — sample-shop")
            galleryWait(anyElement("log-row-\(history.total)", in: window), "履歴の先頭の行")
            let scope = anyElement("log-scope", in: window)
            if galleryWait(scope, timeout: 10, "表示範囲のメニュー") {
                scope.click()
                let allBranches = app.menuItems["すべてのブランチ"].firstMatch
                if galleryWait(allBranches, timeout: 10, "すべてのブランチ") { allBranches.click() }
            }
            galleryWait(anyElement("log-row-\(history.cardCheck)", in: window), "feature/payment の行")
            galleryCapture(GalleryShot(id: "log", title: "履歴（すべてのブランチ・枝分かれあり）", order: 200), of: window, app: app)

            let mergeRow = anyElement("log-row-\(history.merge)", in: window)
            if galleryWait(mergeRow, timeout: 10, "マージコミットの行") { mergeRow.click() }
            galleryWait(anyElement("log-detail-message", in: window), timeout: 15, "コミットの詳細")
            galleryCapture(GalleryShot(id: "log-detail", title: "履歴（コミットの詳細）", order: 210), of: window, app: app)

            let stats = window.buttons["log-stats-button"]
            if galleryWait(stats, timeout: 10, "統計のボタン") {
                stats.click()
                galleryWait(anyElement("log-stats-author-Test User", in: app), "統計の作者の行")
                let sheet = app.sheets.firstMatch
                galleryCapture(
                    GalleryShot(id: "log-stats", title: "履歴（統計のシート）", order: 220), of: window, app: app,
                    layoutRoots: sheet.exists ? [window, sheet] : [window]
                )
                let close = anyElement("log-stats-close", in: app)
                if close.exists { close.click() }
                Thread.sleep(forTimeInterval: 0.5)
            }

            chooseContextMenu(app, on: anyElement("log-row-\(history.cart)", in: window), item: "このコミットに Reset...")
            let reset = waitForWindow(app, title: "Reset — sample-shop")
            galleryWait(reset.buttons["reset-choice-mixed"], timeout: 15, "Reset のモード")
            galleryCapture(GalleryShot(id: "reset", title: "Reset", order: 230), of: reset, app: app)
            galleryClose(reset)

            chooseContextMenu(app, on: anyElement("log-row-\(history.cardCheck)", in: window), item: "Cherry-pick")
            let pick = waitForWindow(app, title: "Cherry-pick — sample-shop")
            galleryWait(pick.buttons["pick-revert-run"], timeout: 15, "Cherry-pick の実行ボタン")
            galleryCapture(GalleryShot(id: "cherry-pick", title: "Cherry-pick", order: 240), of: pick, app: app)
            galleryClose(pick)

            chooseContextMenu(app, on: anyElement("log-row-\(history.cart)", in: window), item: "Revert Commit")
            let revert = waitForWindow(app, title: "Revert Commit — sample-shop")
            galleryWait(revert.buttons["pick-revert-run"], timeout: 15, "Revert Commit の実行ボタン")
            galleryCapture(GalleryShot(id: "revert-commit", title: "Revert Commit", order: 250), of: revert, app: app)
            galleryClose(revert)
        }
    }

    // MARK: Push・Pull・Fetch・Sync

    func testPush() throws {
        try prepareGalleryHistory()
        galleryRun(launch: { galleryLaunch(action: "push", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Push — sample-shop")
            galleryWait(anyElement("operation-plan-outgoing", in: window), "送るコミット")
            galleryCapture(GalleryShot(id: "push", title: "Push（送るコミットあり）", order: 300), of: window, app: app)
        }
    }

    /// origin の置き場所を消してから Push を実行し、失敗の表示を撮る（実行してもリポジトリは変わらない）。
    func testPushError() throws {
        let history = try prepareGalleryHistory()
        try FileManager.default.removeItem(at: history.origin)
        galleryRun(launch: { galleryLaunch(action: "push", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Push — sample-shop")
            let run = window.buttons["operation-run-button"]
            if galleryWait(run, timeout: 15, "Push の実行ボタン") {
                waitUntilEnabled(run, timeout: 30)
                run.click()
            }
            galleryWait(anyElement("operation-failed", in: window), timeout: 60, "Push の失敗の表示")
            galleryCapture(GalleryShot(id: "push-error", title: "Push（エラー表示）", order: 310), of: window, app: app)
        }
    }

    func testPullFetchSync() throws {
        let history = try prepareGalleryHistory()
        try makeGalleryIncomingCommit(history)
        let screens: [(action: String, title: String, id: String, order: Int)] = [
            ("pull", "Pull", "pull", 320), ("fetch", "Fetch", "fetch", 330), ("sync", "Sync", "sync", 340),
        ]
        for screen in screens {
            galleryRun(launch: { galleryLaunch(action: screen.action, environment: $0) }) { app in
                let window = waitForWindow(app, title: "\(screen.title) — sample-shop")
                galleryWait(window.buttons["operation-run-button"], timeout: 15, "\(screen.title) の実行ボタン")
                galleryCapture(GalleryShot(id: screen.id, title: screen.title, order: screen.order), of: window, app: app)
            }
        }
    }

    // MARK: ブランチ・タグ

    func testSwitchBranchTagRefs() throws {
        try prepareGalleryHistory()
        try git(["branch", "feature/receipt"])
        galleryRun(launch: { galleryLaunch(action: "switch", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Switch / Checkout — sample-shop")
            let row = window.staticTexts["feature/payment"].firstMatch
            if galleryWait(row, timeout: 15, "Switch の一覧") { row.click() }
            galleryCapture(GalleryShot(id: "switch", title: "Switch / Checkout", order: 400), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "branch", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Create Branch — sample-shop")
            let name = window.textFields["create-branch-name"]
            if galleryWait(name, timeout: 15, "ブランチ名の欄") { replaceText("feature/coupon", in: name) }
            galleryCapture(GalleryShot(id: "create-branch", title: "Create Branch", order: 410), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "tag", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Create Tag — sample-shop")
            let name = window.textFields["create-tag-name"]
            if galleryWait(name, timeout: 15, "タグ名の欄") { replaceText("v1.1", in: name) }
            galleryCapture(GalleryShot(id: "create-tag", title: "Create Tag", order: 420), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "refs", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Browse All Refs — sample-shop")
            galleryWait(anyElement("ref-row-feature/payment", in: window), "参照の一覧")
            galleryCapture(GalleryShot(id: "refs", title: "参照ブラウザ（Browse All Refs）", order: 430), of: window, app: app)
        }
    }

    // MARK: Merge・Rebase・進行中の操作

    func testMerge() throws {
        try prepareGalleryHistory()
        try git(["checkout", "-b", "feature/coupon"])
        try commitFile("struct Coupon {}\n", to: "Coupon.swift", message: "Add coupon")
        try git(["checkout", "main"])
        galleryRun(launch: { galleryLaunch(action: "merge", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Merge — sample-shop")
            let source = window.textFields["merge-source"]
            if galleryWait(source, timeout: 15, "マージ元の欄") { replaceText("feature/coupon", in: source) }
            galleryCapture(GalleryShot(id: "merge", title: "Merge", order: 500), of: window, app: app)
        }
    }

    /// v1.0 から分かれた feature/receipt（3 コミット）を main の上に載せ替える対話式の一覧を読み込んで撮る（実行はしない）。
    func testRebaseInteractiveList() throws {
        let hashes = try prepareGalleryRebaseBranch()
        galleryRun(launch: { galleryLaunch(action: "rebase", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Rebase — sample-shop")
            let upstream = window.textFields["rebase-upstream"]
            if galleryWait(upstream, timeout: 15, "載せ替え先の欄") { replaceText("main", in: upstream) }
            let load = window.buttons["rebase-load"]
            if galleryWait(load, timeout: 10, "読み込みのボタン") {
                waitUntilEnabled(load)
                load.click()
            }
            for hash in hashes { galleryWait(anyElement("rebase-row-\(hash)", in: window), "Rebase の行 \(hash.prefix(7))") }
            galleryCapture(GalleryShot(id: "rebase", title: "Rebase（対話式の一覧）", order: 510), of: window, app: app)
        }
    }

    /// README.md と CartView.swift が競合した Merge の途中で、進行中の操作の画面とマージエディタを撮る。
    func testConflictsAndMergeEditor() throws {
        try prepareGalleryConflict()

        galleryRun(launch: { galleryLaunch(action: "conflicts", environment: $0) }) { app in
            let window = waitForWindow(app, title: "進行中の操作 — sample-shop")
            let open = window.buttons["conflicts-merge-editor"].firstMatch
            galleryWait(open, "競合したファイルの行")
            galleryCapture(GalleryShot(id: "conflicts", title: "進行中の操作（競合あり）", order: 520), of: window, app: app)
            guard open.exists else { return }
            waitUntilEnabled(open)
            open.click()
            let editor = app.windows.matching(NSPredicate(format: "title BEGINSWITH %@", "競合の解決 — ")).firstMatch
            if galleryWait(editor, "マージエディタ") {
                galleryWait(editor.buttons["merge-editor-save"], timeout: 15, "マージエディタの保存ボタン")
                galleryCapture(GalleryShot(id: "merge-editor", title: "マージエディタ（競合の解決）", order: 530), of: editor, app: app)
                galleryClose(editor)
            }
        }
    }

    // MARK: Stash・Revert・状態の一覧

    func testStashSaveAndList() throws {
        try prepareGalleryHistory()
        try write("# sample-shop\n\nwip\n", to: "README.md")
        try git(["stash", "push", "-m", "wip readme"])
        try write("struct CartView {}\n", to: "Sources/Cart/CartView.swift")
        try git(["stash", "push", "-m", "wip cart"])
        try makeGalleryWorkingChanges()
        galleryRun(launch: { galleryLaunch(action: "stash-save", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Stash Save — sample-shop")
            let message = anyElement("stash-save-message", in: window)
            if galleryWait(message, timeout: 15, "Stash のメッセージ欄") { galleryPasteText("決済の画面の作業途中", in: message) }
            galleryCapture(GalleryShot(id: "stash-save", title: "Stash Save", order: 600), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "stash-pop", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Stash — sample-shop")
            galleryWait(window.buttons["stash-list-pop"], "Stash の一覧")
            galleryCapture(GalleryShot(id: "stash-list", title: "Stash の一覧", order: 610), of: window, app: app)
        }
    }

    func testRevertFiles() throws {
        try prepareGalleryHistory()
        try makeGalleryWorkingChanges()
        galleryRun(launch: {
            galleryLaunch(action: "revert", selecting: ["README.md", "Sources/Cart/CartView.swift"], environment: $0)
        }) { app in
            let window = waitForWindow(app, title: "Revert — sample-shop")
            galleryWait(window.buttons["revert-button"], timeout: 15, "Revert のボタン")
            galleryCapture(GalleryShot(id: "revert", title: "Revert（変更を捨てる）", order: 620), of: window, app: app)
        }
    }

    func testStatus() throws {
        try prepareGalleryHistory()
        try makeGalleryWorkingChanges()
        galleryRun(launch: { galleryLaunch(action: "status", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Check for Modifications — sample-shop")
            galleryWait(window.staticTexts["status-path-README.md"], "状態の一覧の行")
            galleryCapture(GalleryShot(id: "status", title: "状態の一覧（Check for Modifications）", order: 630), of: window, app: app)
        }
    }

    // MARK: 設定

    func testSettingsTabs() throws {
        let tabs: [(tab: String, identifier: String, id: String)] = [
            ("一般", "settings-appearance", "settings-general"),
            ("フォルダ", "settings-folders-add", "settings-folders"),
            ("バッジ", "settings-propagate-untracked", "settings-badges"),
            ("Git", "settings-git-user-name", "settings-git"),
            ("フック", "settings-hook-add", "settings-hooks"),
        ]
        galleryRun(launch: { galleryLaunch(action: "settings", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Terrapin 設定")
            for (offset, item) in tabs.enumerated() {
                chooseSettingsTab(item.tab, in: window)
                galleryWait(anyElement(item.identifier, in: window), timeout: 15, "設定の「\(item.tab)」タブ")
                galleryCapture(GalleryShot(id: item.id, title: "設定（\(item.tab)）", order: 1500 + offset * 10), of: window, app: app)
            }
            // 「一般」は窓より長いので、下の端（コマンドラインツールの欄）までスクロールしてもう 1 枚撮る。
            chooseSettingsTab("一般", in: window)
            galleryWait(anyElement("settings-appearance", in: window), timeout: 15, "設定の「一般」タブ")
            gallerySettingsScrollToBottom(in: window, until: "settings-cli-copy")
            galleryCapture(GalleryShot(id: "settings-general-bottom", title: "設定（一般・下の端）", order: 1505), of: window, app: app)
        }
    }

    /// 設定の「フック」タブの下の端にある「git が動かすフック」（Issue #88）。監視フォルダにリポジトリを足すと一覧が出る。
    /// フックは実行権あり 2 つ・なし 1 つを置くだけで、実行しない。
    func testSettingsGitHooks() throws {
        let hooksFolder = repo.appendingPathComponent(".git/hooks")
        try FileManager.default.createDirectory(at: hooksFolder, withIntermediateDirectories: true)
        for (name, mode) in [("pre-commit", 0o755), ("commit-msg", 0o644), ("pre-push", 0o755)] {
            let url = hooksFolder.appendingPathComponent(name)
            try "#!/bin/sh\nexit 0\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        }
        galleryRun(launch: {
            galleryLaunch(
                action: "settings",
                environment: $0.merging(["TERRAPIN_UITEST_PANEL_ANSWERS": repo.path]) { _, new in new }
            )
        }) { app in
            let window = waitForWindow(app, title: "Terrapin 設定")
            chooseSettingsTab("フォルダ", in: window)
            let addFolder = window.buttons["settings-folders-add"]
            guard galleryWait(addFolder, timeout: 15, "設定の「フォルダを追加…」") else { return }
            addFolder.click()
            chooseSettingsTab("フック", in: window)
            galleryWait(anyElement("settings-githook-row-pre-commit", in: window), timeout: 30, "git が動かすフックの行")
            gallerySettingsScrollToBottom(in: window, until: "settings-githook-description")
            galleryCapture(
                GalleryShot(id: "settings-githooks", title: "設定（フック・git が動かすフック）", order: 1545), of: window, app: app
            )
        }
    }

    /// 設定の Form（スクロールする範囲）を、識別子 `identifier` の部品が窓の中に見えるまで送る。
    /// macOS の `scroll(byDeltaX:deltaY:)` の向き（正の値が上か下か）は資料で確かめられなかったので、
    /// 片方で見えなければ逆も試す。見えたかは、部品の枠が窓の枠に入っているかで確かめる。
    private func gallerySettingsScrollToBottom(in window: XCUIElement, until identifier: String) {
        let scrollView = window.scrollViews.firstMatch
        guard galleryWait(scrollView, timeout: 5, "設定のスクロールする範囲") else { return }
        func visible() -> Bool {
            let target = anyElement(identifier, in: window)
            return target.exists && window.frame.contains(target.frame)
        }
        for delta in [-3000.0, 3000.0] where !visible() {
            scrollView.scroll(byDeltaX: 0, deltaY: delta)
            Thread.sleep(forTimeInterval: 0.6)
        }
        if !visible() { print("gallery: \(identifier) is not visible after scrolling") }
    }

    // MARK: 長い名前（はみ出し・重なりの確認用）

    /// 日本語と英語が混ざる長いファイル名・長いブランチ名・長いコミットメッセージを入れた状態で、主な画面を撮る。
    func testLongNames() throws {
        try prepareGalleryHistory()
        let branch = "feature/checkout-支払い方法の選択画面を新しいデザインに合わせて作り直す-and-refactor-card-validation"
        let folder = "Sources/Checkout"
        let path = "\(folder)/支払い方法の選択画面ViewController+Extensions.swift"
        let other = "\(folder)/お支払い方法の確認ダイアログ+AccessibilitySupport+PreviewProvider.swift"
        let message = "支払い方法の選択画面で、カード番号の検証とエラー表示をまとめて見直す"
            + "（Refactor payment method selection and validation messages for the checkout flow）"
        try FileManager.default.createDirectory(at: repo.appendingPathComponent(folder), withIntermediateDirectories: true)
        try git(["checkout", "-b", branch])
        let longCommit = try commitFile("extension PaymentMethodSelectionViewController {}\n", to: path, message: message)
        try write("extension PaymentMethodSelectionViewController {\n    func validateCardNumber() {}\n}\n", to: path)
        try write("struct PaymentConfirmationDialog {}\n", to: other)

        galleryRun(launch: { galleryLaunch(action: "commit", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Commit — sample-shop")
            let row = anyElement("commit-path-\(path)", in: window)
            if galleryWait(row, "長い名前の Commit の行") { row.click() }
            let field = anyElement("commit-message", in: window)
            if galleryWait(field, timeout: 10, "Commit のメッセージ欄") { galleryPasteText(message, in: field) }
            galleryCapture(GalleryShot(id: "long-commit", title: "長い名前: Commit", order: 2000), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "status", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Check for Modifications — sample-shop")
            galleryWait(window.staticTexts["status-path-\(path)"], "長い名前の状態の一覧の行")
            galleryCapture(GalleryShot(id: "long-status", title: "長い名前: 状態の一覧", order: 2010), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "log", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Log — sample-shop")
            let row = anyElement("log-row-\(longCommit)", in: window)
            if galleryWait(row, "長いメッセージの履歴の行") { row.click() }
            galleryWait(anyElement("log-detail-message", in: window), timeout: 15, "長いメッセージの詳細")
            galleryCapture(GalleryShot(id: "long-log", title: "長い名前: 履歴", order: 2020), of: window, app: app)

            // 表示範囲に長いブランチ名を選ぶ。見出しは中間を省略し、上の帯は窓からはみ出さないはず
            // （収まらない分は、表示系の部品が「ほかの項目」へ移る。`LogToolbar`）。
            let scope = anyElement("log-scope", in: window)
            if galleryWait(scope, timeout: 10, "表示範囲のメニュー") {
                scope.click()
                let longBranch = app.menuItems[branch].firstMatch
                if galleryWait(longBranch, timeout: 10, "長いブランチ名の選択肢") { longBranch.click() }
            }
            galleryWait(anyElement("log-row-\(longCommit)", in: window), "長いブランチの履歴の行")
            galleryCapture(
                GalleryShot(id: "long-log-scope", title: "長い名前: 履歴（表示範囲に長いブランチ名）", order: 2025), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "switch", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Switch / Checkout — sample-shop")
            galleryWait(window.staticTexts[branch].firstMatch, timeout: 15, "長いブランチ名の行")
            galleryCapture(GalleryShot(id: "long-switch", title: "長い名前: Switch / Checkout", order: 2030), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "diff", selecting: [path], environment: $0) }) { app in
            let window = waitForWindow(app, title: "Diff — sample-shop")
            galleryWait(anyElement("diff-content", in: window), "長い名前の差分")
            galleryCapture(GalleryShot(id: "long-diff", title: "長い名前: 差分", order: 2040), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "info", selecting: [path], environment: $0) }) { app in
            let window = waitForWindow(app, title: "情報 — sample-shop/\(path)")
            galleryWait(anyElement("info-assume-unchanged", in: window), "長い名前の情報")
            galleryCapture(GalleryShot(id: "long-info", title: "長い名前: 情報", order: 2050), of: window, app: app)
        }
    }
}

// MARK: - そのほかの画面（使う頻度の低い画面。時間がかかるときは main に入ったあとだけ撮る組）

final class ScreenshotGalleryMoreUITests: GalleryUITestCase {
    func testRemoteAndReflog() throws {
        try prepareGalleryHistory()
        let backup = siblingURL("backup-shop.git")
        try git(["init", "--bare", "-b", "main", backup.path])
        try git(["remote", "add", "backup", backup.path])
        galleryRun(launch: { galleryLaunch(action: "remotes", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Remote — sample-shop")
            let row = anyElement("remote-row-origin", in: window)
            if galleryWait(row, "Remote の一覧") { row.click() }
            galleryWait(window.textFields["remote-fetch-url"], timeout: 10, "Remote の URL 欄")
            galleryCapture(GalleryShot(id: "remote", title: "Remote", order: 440), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "reflog", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Reflog — sample-shop")
            galleryWait(anyElement("reflog-row-HEAD@{1}", in: window), "Reflog の行")
            galleryCapture(GalleryShot(id: "reflog", title: "Reflog", order: 540), of: window, app: app)
        }
    }

    func testWorkingTreeTools() throws {
        try prepareGalleryHistory()
        try commitFile("*.tmp\n", to: ".gitignore", message: "Ignore temporary files")
        try makeGalleryWorkingChanges()
        try write("debug\n", to: "debug.log")
        try write("temporary\n", to: "build-output.tmp")

        galleryRun(launch: { galleryLaunch(action: "cleanup", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Cleanup — sample-shop")
            galleryWait(window.staticTexts["notes.txt"].firstMatch, "Cleanup の一覧")
            galleryCapture(GalleryShot(id: "cleanup", title: "Cleanup", order: 640), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "ignore", selecting: ["debug.log"], environment: $0) }) { app in
            let window = waitForWindow(app, title: "Add to .gitignore — sample-shop")
            galleryWait(window.buttons["ignore-add-button"], timeout: 15, "Ignore のボタン")
            galleryCapture(GalleryShot(id: "ignore", title: "Add to .gitignore", order: 650), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "rename", selecting: ["Sources/Cart/Total.swift"], environment: $0) }) { app in
            let window = waitForWindow(app, title: "名前を変更 — sample-shop")
            let name = window.textFields["rename-name"]
            if galleryWait(name, timeout: 15, "新しい名前の欄") { replaceText("TotalCalculator.swift", in: name) }
            galleryCapture(GalleryShot(id: "rename", title: "名前を変更", order: 660), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "move", selecting: ["Sources/Cart/Total.swift"], environment: $0) }) { app in
            let window = waitForWindow(app, title: "移動 — sample-shop")
            galleryWait(anyElement("move-folder-list", in: window), "移動先のフォルダの一覧")
            let row = window.descendants(matching: .any).matching(identifier: "move-folder-list")
                .staticTexts["Sources/Payment/"].firstMatch
            if galleryWait(row, timeout: 10, "移動先の Sources/Payment") { row.click() }
            galleryCapture(GalleryShot(id: "move", title: "移動", order: 670), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "remove", selecting: ["Sources/Cart/Total.swift"], environment: $0) }) { app in
            let window = waitForWindow(app, title: "Git から削除 — sample-shop")
            galleryWait(window.buttons["remove-button"], timeout: 15, "削除のボタン")
            galleryCapture(GalleryShot(id: "remove", title: "Git から削除", order: 680), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "info", selecting: ["Sources/Cart/CartView.swift"], environment: $0) }) { app in
            let window = waitForWindow(app, title: "情報 — sample-shop/Sources/Cart/CartView.swift")
            galleryWait(anyElement("info-assume-unchanged", in: window), "情報の中身")
            galleryCapture(GalleryShot(id: "info", title: "情報", order: 690), of: window, app: app)
        }
    }

    func testInvestigationTools() throws {
        let history = try prepareGalleryHistory()
        try commitFile(
            "struct PaymentView {\n    func isValid(card: String) -> Bool { card.count == 16 }\n    func mask(card: String) -> String { String(card.suffix(4)) }\n}\n",
            to: "Sources/Payment/PaymentView.swift", message: "Mask card number"
        )
        let blamed = "Sources/Payment/PaymentView.swift"
        galleryRun(launch: { galleryLaunch(action: "blame", selecting: [blamed], environment: $0) }) { app in
            let window = waitForWindow(app, title: "Blame — sample-shop/\(blamed)")
            galleryWait(anyElement("blame-author-2", in: window), "Blame の行")
            galleryCapture(GalleryShot(id: "blame", title: "Blame", order: 700), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "bisect", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Bisect — sample-shop")
            let good = window.textFields["bisect-good-field"]
            if galleryWait(good, timeout: 15, "good の欄") { replaceText(history.first, in: good) }
            galleryCapture(GalleryShot(id: "bisect", title: "Bisect", order: 710), of: window, app: app)
        }
    }

    func testPatchAndExport() throws {
        let history = try prepareGalleryHistory()
        let patches = siblingURL("patches")
        try FileManager.default.createDirectory(at: patches, withIntermediateDirectories: true)
        let patchName = try gitLine(["format-patch", "-1", history.total, "-o", patches.path])
        let patch = patchName.hasPrefix("/") ? patchName : repo.appendingPathComponent(patchName).path
        try git(["reset", "--hard", "HEAD~1"])

        galleryRun(launch: { galleryLaunch(action: "export", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Export — sample-shop")
            galleryWait(window.buttons["export-run"], timeout: 15, "Export の実行ボタン")
            galleryCapture(GalleryShot(id: "export", title: "Export", order: 720), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "create-patch", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Create Patch — sample-shop")
            galleryWait(window.buttons["create-patch-run"], timeout: 15, "パッチの作成のボタン")
            galleryCapture(GalleryShot(id: "create-patch", title: "パッチの作成", order: 730), of: window, app: app)
        }
        galleryRun(launch: {
            galleryLaunch(
                action: "apply-patch",
                environment: $0.merging(["TERRAPIN_UITEST_PANEL_ANSWERS": patch]) { _, new in new }
            )
        }) { app in
            let window = waitForWindow(app, title: "Apply Patch — sample-shop")
            let choose = window.buttons["apply-patch-choose"]
            if galleryWait(choose, timeout: 15, "パッチを選ぶボタン") {
                waitUntilEnabled(choose)
                choose.click()
            }
            galleryWaitAny(
                [anyElement("apply-patch-check-ok", in: window), anyElement("apply-patch-check-problem", in: window)],
                "パッチの確認の結果"
            )
            galleryCapture(GalleryShot(id: "apply-patch", title: "パッチの適用", order: 740), of: window, app: app)
        }
    }

    func testClone() throws {
        let workspace = siblingURL("workspace")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        galleryRun(launch: { galleryLaunch(action: "clone", target: workspace, environment: $0) }) { app in
            let window = waitForWindow(app, title: "Clone")
            let url = window.textFields["clone-url"]
            if galleryWait(url, timeout: 15, "Clone の URL 欄") { replaceText("https://example.com/sample-shop.git", in: url) }
            galleryCapture(GalleryShot(id: "clone", title: "Clone", order: 750), of: window, app: app)
        }
    }

    func testStructure() throws {
        try prepareGalleryHistory()
        let library = siblingURL("sample-lib")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try git(["-C", library.path, "init", "-b", "main"])
        try "struct Money {}\n".write(to: library.appendingPathComponent("Money.swift"), atomically: true, encoding: .utf8)
        try git(["-C", library.path, "add", "-A"])
        try git(["-C", library.path, "commit", "-m", "Add money"])
        try git(["-c", "protocol.file.allow=always", "submodule", "add", "--", library.path, "vendor/sample-lib"])
        try git(["commit", "-m", "Add sample-lib"])
        try git(["worktree", "add", "-b", "feature/receipt", siblingURL("sample-shop-receipt").path])
        let allowFile = ["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "protocol.file.allow", "GIT_CONFIG_VALUE_0": "always"]

        galleryRun(launch: {
            galleryLaunch(action: "submodules", environment: $0.merging(allowFile) { _, new in new })
        }) { app in
            let window = waitForWindow(app, title: "Submodules — sample-shop")
            galleryWait(window.staticTexts["submodule-row-vendor/sample-lib"], "Submodule の行")
            galleryCapture(GalleryShot(id: "submodules", title: "Submodule", order: 800), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "worktrees", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Worktrees — sample-shop")
            galleryWait(anyElement("worktree-row-sample-shop-receipt", in: window), "Worktree の行")
            galleryCapture(GalleryShot(id: "worktrees", title: "Worktree", order: 810), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "lfs", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Git LFS — sample-shop")
            galleryWaitAny([anyElement("lfs-tab", in: window), anyElement("lfs-unavailable", in: window)], "LFS の中身")
            galleryCapture(GalleryShot(id: "lfs", title: "Git LFS", order: 820), of: window, app: app)
        }
    }

    func testBrowsers() throws {
        let history = try prepareGalleryHistory()
        // 長いブランチ名のラベル（feature/payment と origin/feature/payment）が並ぶ節点。識別子は画面と同じ git の %h。
        let cardCheck = try gitLine(["log", "-1", "--format=%h", history.cardCheck])
        galleryRun(launch: { galleryLaunch(action: "revision-graph", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Revision Graph — sample-shop")
            galleryWait(anyElement("revision-graph-summary", in: window), "Revision Graph の中身")
            let node = anyElement("revision-graph-node-\(cardCheck)", in: window)
            galleryWait(node, "長いブランチ名の節点")
            galleryCapture(GalleryShot(id: "revision-graph", title: "Revision Graph", order: 900), of: window, app: app)
            // 節点を選び、右の詳細と下の操作のボタン（詳細の側の幅に収まる並べ方）を撮る。
            if node.exists { node.click() }
            galleryWait(anyElement("revision-graph-show-commit", in: window), timeout: 15, "節点の操作のボタン")
            galleryCapture(
                GalleryShot(id: "revision-graph-detail", title: "Revision Graph（節点を選んだところ）", order: 902),
                of: window, app: app
            )
        }
        galleryRun(launch: { galleryLaunch(action: "repo-browser", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Repository Browser — sample-shop")
            galleryWait(anyElement("repo-browser-commit", in: window), "Repository Browser の中身")
            let disclosure = anyElement("repo-browser-disclosure-Sources", in: window)
            if galleryWait(disclosure, timeout: 15, "Sources の開閉") { disclosure.click() }
            galleryCapture(GalleryShot(id: "repo-browser", title: "Repository Browser", order: 910), of: window, app: app)
        }
    }

    /// 線の多い図。レーンの色は線ができた順に割り当てられ、7 本目が茶（`LogColors.lanes`、`Theme.graphLaneBrown`）。
    /// 先端のブランチ 6 本（レーン 0〜5）、main（先端のどれかのレーンを引き継ぐ）、マージの 2 番目の親（レーン 6）で 7 本になる。
    func testRevisionGraphManyLanes() throws {
        let history = try prepareGalleryHistory()
        let branches: [(name: String, base: String, file: String, message: String)] = [
            ("feature/coupon", "main", "Sources/Cart/Coupon.swift", "Add coupon"),
            ("feature/receipt", "main", "Sources/Payment/Receipt.swift", "Add receipt"),
            ("feature/search", "main", "Sources/Cart/Search.swift", "Add search"),
            ("feature/shipping", history.cart, "Sources/Cart/Shipping.swift", "Add shipping"),
            ("feature/profile", history.cart, "Sources/Profile.swift", "Add profile"),
            ("fix/cart-total", history.cart, "Sources/Cart/CartTotal.swift", "Fix cart total"),
        ]
        for branch in branches {
            try git(["checkout", "-b", branch.name, branch.base])
            try commitFile("struct Sample {}\n", to: branch.file, message: branch.message)
        }
        try git(["checkout", "main"])
        galleryRun(launch: { galleryLaunch(action: "revision-graph", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Revision Graph — sample-shop")
            galleryWait(anyElement("revision-graph-summary", in: window), "Revision Graph の中身")
            galleryCapture(
                GalleryShot(id: "revision-graph-lanes", title: "Revision Graph（線が 7 本・7 本目は茶）", order: 905),
                of: window, app: app
            )
        }
    }

    func testAdvanced() throws {
        let history = try prepareGalleryHistory()
        try git(["push", "origin", "main"])
        galleryRun(launch: { galleryLaunch(action: "request-pull", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Request Pull — sample-shop")
            let start = window.textFields["request-pull-start"]
            if galleryWait(start, timeout: 15, "開始点の欄") {
                waitUntil("開始点の既定が入る") { !self.shownText(start).trimmingCharacters(in: .whitespaces).isEmpty }
                replaceText(history.first, in: start)
            }
            let generate = window.buttons["request-pull-generate"]
            if galleryWait(generate, timeout: 10, "依頼文を作るボタン") {
                waitUntilEnabled(generate)
                generate.click()
                galleryWait(anyElement("request-pull-text", in: window), "依頼文")
            }
            galleryCapture(GalleryShot(id: "request-pull", title: "Request Pull", order: 1000), of: window, app: app)
        }
        // Daemon は開く前に確認の対話が出る。対話（モーダル）も 1 枚撮ってから開く。
        galleryRun(launch: { galleryLaunch(action: "daemon", environment: $0) }) { app in
            let alert = app.dialogs.firstMatch
            let open = app.buttons["開く"].firstMatch
            galleryWait(open, "Daemon の確認の対話")
            let target = alert.exists ? alert : app.windows.firstMatch
            galleryCapture(GalleryShot(id: "daemon-confirm", title: "Daemon（開く前の確認）", order: 1010), of: target, app: app)
            if open.exists { open.click() }
            let window = waitForWindow(app, title: "Daemon — sample-shop")
            galleryWait(window.buttons["daemon-start"], timeout: 15, "Daemon の起動ボタン")
            galleryCapture(GalleryShot(id: "daemon", title: "Daemon", order: 1020), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "svn", environment: $0) }) { app in
            let window = waitForWindow(app, title: "git svn — sample-shop")
            galleryWaitAny(
                ["svn-phase", "svn-guidance", "svn-not-repository", "svn-error"].map { anyElement($0, in: window) },
                "git svn の中身"
            )
            galleryCapture(GalleryShot(id: "svn", title: "git svn", order: 1030), of: window, app: app)
        }
    }

    // MARK: ブランチの掃除

    /// Clean Up Branches（Issue #86）。消す前と、消したあと。撮ったあとは「すべて元に戻す」で元の状態に戻す
    /// （明るさを変えて撮り直すとき、同じ手順をもう一度通せるように）。
    func testBranchCleanup() throws {
        try prepareBranchCleanupRepository()
        let tips = [try gitLine(["rev-parse", "feature/payment"]), try gitLine(["rev-parse", "fix/tax-rounding"])]
        galleryRun(launch: { galleryLaunch(action: "branch-cleanup", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Clean Up Branches — sample-shop")
            let row = anyElement("branch-cleanup-reason-feature/receipt", in: window)
            if galleryWait(row, timeout: 20, "要確認のブランチの行") { row.click() }
            galleryWait(anyElement("branch-cleanup-review-text", in: window), timeout: 10, "要確認の説明")
            galleryCapture(
                GalleryShot(id: "branch-cleanup", title: "Clean Up Branches（消す前）", order: 435), of: window, app: app
            )
            let deleteButton = window.buttons["branch-cleanup-delete"]
            guard galleryWait(deleteButton, timeout: 10, "削除のボタン") else { return }
            deleteButton.click()
            pressAlertButton(app, title: "削除")
            galleryWait(anyElement("branch-cleanup-done", in: window), timeout: 20, "削除の結果")
            galleryCapture(
                GalleryShot(id: "branch-cleanup-done", title: "Clean Up Branches（消したあと）", order: 436), of: window, app: app
            )
            let restoreAll = window.buttons["branch-cleanup-restore-all"]
            if galleryWait(restoreAll, timeout: 10, "すべて元に戻すボタン") { restoreAll.click() }
            waitUntil("消したブランチが元に戻る") {
                self.branchTip("feature/payment") == tips[0] && self.branchTip("fix/tax-rounding") == tips[1]
            }
        }
    }

    // MARK: 直前の操作を取り消す

    /// Undo Last Operation（Issue #89）。Reset（Hard）のあとで、コミットしていない変更がある状態。
    /// 窓を撮るだけで取り消さないので、明るさを変えて撮り直すときも同じ状態のまま。
    func testUndoLastOperation() throws {
        try prepareUndoGalleryRepository()
        galleryRun(launch: { galleryLaunch(action: "undo-last", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Undo Last Operation — sample-shop")
            galleryWait(anyElement("undo-snapshot-files", in: window), timeout: 20, "操作の前に控えたファイル")
            galleryWait(anyElement("undo-dirty-notice", in: window), timeout: 10, "いまの変更の知らせ")
            galleryCapture(GalleryShot(id: "undo-last", title: "Undo Last Operation", order: 545), of: window, app: app)
        }
    }
}

extension TerrapinUITestCase {
    /// 画面一覧の Undo の窓に出す状態を作る（確定したデザインの絵と同じ中身）。
    /// コミットしていない変更が 2 ファイルある状態で、Terrapin から「Add cart view」へ Reset（Hard）し、そのあと notes.txt を書き換える。
    func prepareUndoGalleryRepository() throws {
        let commits = try prepareUndoRepository()
        try write("v1\nlocal edit\n", to: "README.md")
        try write("struct CartView { var quantity = 2 }\n", to: "Sources/Cart/CartView.swift")
        resetThroughTerrapin(to: commits.cartView, mode: "hard")
        try write("memo\nwritten after the reset\n", to: "notes.txt")
    }
}
