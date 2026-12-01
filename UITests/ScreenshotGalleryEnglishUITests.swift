import XCTest

// MARK: - 英語の画面（ライトだけ撮る組）

/// 主な画面を英語で起動して撮る（Issue #27）。英語で長くなった文言のはみ出し・重なりを、日本語の組と同じ仕組みで指摘に残す。
/// 撮る数を抑えるため、ライトだけ（ダークの見た目は日本語の組で確かめる）。手順は ScreenshotGalleryUITests と同じで、
/// 部品は識別子で探す。窓の題は英語（Commit・Log・Push などは日本語でも英語の題）。
/// Commit と状態の一覧は、ライトとダークの両方を撮る下の組（ScreenshotGalleryEnglishReadmeUITests）にある。
final class ScreenshotGalleryEnglishUITests: GalleryUITestCase {
    override var launchLanguage: [String] { UITestLanguage.english }
    override var galleryAppearances: [GalleryAppearance] { [.light] }

    func testLogInEnglish() throws {
        let history = try prepareGalleryHistory()
        galleryRun(launch: { galleryLaunch(action: "log", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Log — sample-shop")
            let mergeRow = anyElement("log-row-\(history.merge)", in: window)
            if galleryWait(mergeRow, "マージコミットの行") { mergeRow.click() }
            galleryWait(anyElement("log-detail-message", in: window), timeout: 15, "コミットの詳細")
            galleryCapture(GalleryShot(id: "en-log", title: "英語: 履歴（コミットの詳細）", order: 5010), of: window, app: app)
        }
    }

    /// 窓を最小の幅（640）まで縮めた英語の履歴。上の帯は、使う頻度の低い部品を「ほかの項目」のメニュー
    /// （log-toolbar-more）にまとめ、部品が窓の外に出ないはず（`LogToolbar`）。
    func testLogInEnglishAtMinimumWidth() throws {
        try prepareGalleryHistory()
        galleryRun(launch: { galleryLaunch(action: "log", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Log — sample-shop")
            galleryWait(anyElement("log-table", in: window), "履歴の表")
            galleryShrinkToMinimumWidth(window)
            galleryWait(anyElement("log-toolbar-more", in: window), timeout: 10, "ほかの項目のメニュー")
            galleryCapture(GalleryShot(id: "en-log-narrow", title: "英語: 履歴（窓の最小の幅）", order: 5015), of: window, app: app)
        }
    }

    /// 窓の右の縁を左へ引いて、窓を最小の幅まで縮める（縮みすぎは窓の最小の大きさが止める）。
    /// 縮んだ幅はログに出す（縁をつかめなかったときに分かるように）。
    private func galleryShrinkToMinimumWidth(_ window: XCUIElement) {
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -1, dy: 0))
        edge.click(forDuration: 0.4, thenDragTo: edge.withOffset(CGVector(dx: -window.frame.width, dy: 0)))
        Thread.sleep(forTimeInterval: 0.6)
        print("gallery: log window width after shrinking: \(Int(window.frame.width))")
    }

    func testPushInEnglish() throws {
        try prepareGalleryHistory()
        galleryRun(launch: { galleryLaunch(action: "push", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Push — sample-shop")
            galleryWait(anyElement("operation-plan-outgoing", in: window), "送るコミット")
            galleryCapture(GalleryShot(id: "en-push", title: "英語: Push", order: 5020), of: window, app: app)
        }
    }

    func testSettingsInEnglish() throws {
        let tabs: [(tab: String, identifier: String, id: String)] = [
            ("General", "settings-appearance", "en-settings-general"),
            ("Git", "settings-git-user-name", "en-settings-git"),
            ("Hooks", "settings-hook-add", "en-settings-hooks"),
            ("Performance", "settings-fsmonitor-reload", "en-settings-performance"),
        ]
        galleryRun(launch: { galleryLaunch(action: "settings", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Terrapin Settings")
            for (offset, item) in tabs.enumerated() {
                chooseSettingsTab(item.tab, in: window)
                galleryWait(anyElement(item.identifier, in: window), timeout: 15, "設定の「\(item.tab)」タブ")
                galleryCapture(
                    GalleryShot(id: item.id, title: "英語: 設定（\(item.tab)）", order: 5100 + offset * 10), of: window, app: app
                )
            }
        }
    }

    func testBranchCleanupInEnglish() throws {
        try prepareBranchCleanupRepository()
        galleryRun(launch: { galleryLaunch(action: "branch-cleanup", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Clean Up Branches — sample-shop")
            let row = anyElement("branch-cleanup-reason-feature/receipt", in: window)
            if galleryWait(row, timeout: 20, "要確認のブランチの行") { row.click() }
            galleryWait(anyElement("branch-cleanup-review-text", in: window), timeout: 10, "要確認の説明")
            galleryCapture(
                GalleryShot(id: "en-branch-cleanup", title: "英語: Clean Up Branches", order: 5040), of: window, app: app
            )
        }
    }

    func testUndoLastOperationInEnglish() throws {
        try prepareUndoGalleryRepository()
        galleryRun(launch: { galleryLaunch(action: "undo-last", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Undo Last Operation — sample-shop")
            galleryWait(anyElement("undo-snapshot-files", in: window), timeout: 20, "操作の前に控えたファイル")
            galleryWait(anyElement("undo-dirty-notice", in: window), timeout: 10, "いまの変更の知らせ")
            galleryCapture(GalleryShot(id: "en-undo-last", title: "英語: Undo Last Operation", order: 5050), of: window, app: app)
        }
    }
}

// MARK: - 英語の README と英語のサイトに載せる画面（ライトとダークの両方を撮る組）

/// 英語の README（README.md）と英語の紹介サイトに載せる画面を、英語で起動して、ライトとダークの両方で撮る。
/// 絵柄は日本語の組（ScreenshotGalleryUITests）の同じ画面と同じにする（同じ架空のリポジトリ・同じ選択）。
/// 撮る時間を増やしすぎないよう、README とサイトで使う画面だけに絞っている。
/// 撮った絵を README とサイトの置き場所へ写すのは `Scripts/update-screenshots.py --language en`
/// （画面の名前と id の対応はそのスクリプトの `SCREENS`）。
final class ScreenshotGalleryEnglishReadmeUITests: GalleryUITestCase {
    override var launchLanguage: [String] { UITestLanguage.english }

    /// 日本語の `testCommit` と同じ絵柄。
    func testCommitInEnglish() throws {
        try prepareGalleryHistory()
        try makeGalleryWorkingChanges()
        galleryRun(launch: { galleryLaunch(action: "commit", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Commit — sample-shop")
            let row = anyElement("commit-path-Sources/Cart/CartView.swift", in: window)
            if galleryWait(row, "Commit の行") { row.click() }
            galleryWait(anyElement("diff-content", in: window), timeout: 15, "Commit の差分")
            galleryCapture(GalleryShot(id: "en-commit", title: "英語: Commit", order: 5000), of: window, app: app)
        }
    }

    /// 日本語の `testDiffTextAndSideBySide` の 1 枚目（Unified）と同じ絵柄。
    func testDiffInEnglish() throws {
        try prepareGalleryHistory()
        try makeGalleryWorkingChanges()
        galleryRun(launch: {
            galleryLaunch(action: "diff", selecting: ["README.md", "Sources/Cart/CartView.swift"], environment: $0)
        }) { app in
            let window = waitForWindow(app, title: "Diff — sample-shop")
            let file = anyElement("diff-file-Sources/Cart/CartView.swift", in: window)
            if galleryWait(file, "差分のファイル一覧") { file.click() }
            galleryWait(anyElement("diff-content", in: window), "差分の中身")
            galleryCapture(GalleryShot(id: "en-diff-unified", title: "英語: 差分（テキスト・Unified）", order: 5002), of: window, app: app)
        }
    }

    /// 日本語の `testLogAndCommitActions` の 1 枚目（すべてのブランチ・枝分かれあり）と同じ絵柄。
    /// 英語の組の `en-log`（マージコミットを選んだ詳細）とは別の絵。
    func testLogAllBranchesInEnglish() throws {
        let history = try prepareGalleryHistory()
        galleryRun(launch: { galleryLaunch(action: "log", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Log — sample-shop")
            galleryWait(anyElement("log-row-\(history.total)", in: window), "履歴の先頭の行")
            let scope = anyElement("log-scope", in: window)
            if galleryWait(scope, timeout: 10, "表示範囲のメニュー") {
                scope.click()
                let allBranches = app.menuItems["All Branches"].firstMatch
                if galleryWait(allBranches, timeout: 10, "All Branches") { allBranches.click() }
            }
            galleryWait(anyElement("log-row-\(history.cardCheck)", in: window), "feature/payment の行")
            galleryCapture(
                GalleryShot(id: "en-log-all", title: "英語: 履歴（すべてのブランチ・枝分かれあり）", order: 5005), of: window, app: app
            )
        }
    }

    /// 日本語の `testStatus` と同じ絵柄。
    func testStatusInEnglish() throws {
        try prepareGalleryHistory()
        try makeGalleryWorkingChanges()
        galleryRun(launch: { galleryLaunch(action: "status", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Check for Modifications — sample-shop")
            galleryWait(window.staticTexts["status-path-README.md"], "状態の一覧の行")
            galleryCapture(GalleryShot(id: "en-status", title: "英語: 状態の一覧", order: 5030), of: window, app: app)
        }
    }

    /// 日本語の `testRebaseInteractiveList` と同じ絵柄（読み込むだけで、実行はしない）。
    func testRebaseInEnglish() throws {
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
            galleryCapture(GalleryShot(id: "en-rebase", title: "英語: Rebase（対話式の一覧）", order: 5032), of: window, app: app)
        }
    }

    /// 日本語の `testConflictsAndMergeEditor` のマージエディタと同じ絵柄。進行中の操作の画面は、開くための通り道で、撮らない。
    func testMergeEditorInEnglish() throws {
        try prepareGalleryConflict()
        galleryRun(launch: { galleryLaunch(action: "conflicts", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Operation in Progress — sample-shop")
            let open = window.buttons["conflicts-merge-editor"].firstMatch
            guard galleryWait(open, "競合したファイルの行") else { return }
            waitUntilEnabled(open)
            open.click()
            let editor = app.windows.matching(NSPredicate(format: "title BEGINSWITH %@", "Resolve Conflicts — ")).firstMatch
            if galleryWait(editor, "マージエディタ") {
                galleryWait(editor.buttons["merge-editor-save"], timeout: 15, "マージエディタの保存ボタン")
                galleryCapture(
                    GalleryShot(id: "en-merge-editor", title: "英語: マージエディタ（競合の解決）", order: 5034), of: editor, app: app
                )
                galleryClose(editor)
            }
        }
    }

    /// 日本語の `testSettingsTabs` の「バッジ」タブと同じ絵柄。
    func testSettingsBadgesInEnglish() throws {
        galleryRun(launch: { galleryLaunch(action: "settings", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Terrapin Settings")
            chooseSettingsTab("Badges", in: window)
            galleryWait(anyElement("settings-propagate-untracked", in: window), timeout: 15, "設定の「Badges」タブ")
            galleryCapture(
                GalleryShot(id: "en-settings-badges", title: "英語: 設定（Badges）", order: 5095), of: window, app: app
            )
        }
    }
}
