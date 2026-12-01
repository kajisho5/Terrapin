import XCTest

/// アプリを起動するときの画面の言語（Issue #27）。起動引数で、その起動だけの言語を決める（macOS の NSArgumentDomain）。
/// 既存のテストは日本語の文言や窓の題で部品を探すので、日本語で起動する（CI の実行機の Mac は英語なので、指定しないと英語になる）。
enum UITestLanguage {
    static let japanese = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
    static let english = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
}

/// 画面操作のテストで共通に使う準備（一時リポジトリの作成、git の実行、アプリの起動、待ち合わせ）。
/// 書き方は `CommitFlowUITests` と同じ。名前はすべて架空。
class TerrapinUITestCase: XCTestCase {
    var base: URL!
    var repo: URL!

    /// 毎回、一時フォルダに新しいリポジトリ（main にコミットが 1 つ）を作る。
    override func setUpWithError() throws {
        continueAfterFailure = false
        base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-uitest-\(UUID().uuidString)")
        repo = base.appendingPathComponent("sample-shop")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try git(["init", "-b", "main"])
        try write("v1\n", to: "README.md")
        try git(["add", "-A"])
        try git(["commit", "-m", "first"])
    }

    override func tearDownWithError() throws {
        if let base { try? FileManager.default.removeItem(at: base) }
    }

    /// macOS がほかのアプリの上に出す対話（ローカルネットワークの許可など。`com.apple.UserNotificationCenter` が出す）
    /// が出ていれば、その文言。無ければ nil。この対話は画面テストのクリックを覆う（Issue #98）。
    /// 画面一覧（撮った画像に重なると一覧が役に立たない）と、認証の画面テスト（テスト用サーバーが窓を出させていないか）が使う。
    func systemDialogText() -> String? {
        let center = XCUIApplication(bundleIdentifier: "com.apple.UserNotificationCenter")
        guard center.state != .notRunning else { return nil }
        let dialog = center.dialogs.firstMatch
        guard dialog.exists else { return nil }
        let texts = dialog.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
        return texts.isEmpty ? "（文言を読めない対話）" : texts.joined(separator: " / ")
    }

    /// 起動するときの言語の引数。英語の画面を確かめるテストは `UITestLanguage.english` に変える。
    var launchLanguage: [String] { UITestLanguage.japanese }

    var gitEnvironment: [String: String] {
        [
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test User", "GIT_AUTHOR_EMAIL": "test@example.invalid",
            "GIT_COMMITTER_NAME": "Test User", "GIT_COMMITTER_EMAIL": "test@example.invalid",
        ]
    }

    // MARK: - git

    /// git を実行する。失敗したらテストを失敗にする。
    @discardableResult
    func git(_ arguments: [String]) throws -> String {
        let result = try runGit(arguments)
        XCTAssertEqual(result.status, 0, "git \(arguments.joined(separator: " ")): \(result.errors)")
        return result.output
    }

    /// git を実行して、前後の空白と改行を除いた出力を返す。
    func gitLine(_ arguments: [String]) throws -> String {
        try git(arguments).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// git を実行して、終了コードだけを返す（失敗してもテストは失敗にしない。待ち合わせの条件に使う）。
    func gitSucceeds(_ arguments: [String]) -> Bool {
        (try? runGit(arguments))?.status == 0
    }

    /// git を 1 回だけ実行して、成功したときの出力（前後の空白と改行を除く）を返す。失敗したら nil（テストは失敗にしない）。
    /// 「あるか確かめる」と「読む」を 2 回に分けると、そのあいだにアプリが変えたときに食い違うので、1 回で済ませる。
    func gitLineIfSucceeds(_ arguments: [String]) -> String? {
        guard let result = try? runGit(arguments), result.status == 0 else { return nil }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runGit(_ arguments: [String]) throws -> (status: Int32, output: String, errors: String) {
        let process = Process()
        // Mac 付属の git は Xcode 経由の起動役で、環境によっては使えないため、Homebrew のものがあれば優先する。
        let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        let gitPath = candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/git"
        process.executableURL = URL(fileURLWithPath: gitPath)
        process.arguments = arguments
        process.currentDirectoryURL = repo
        var environment = ProcessInfo.processInfo.environment.merging(gitEnvironment) { _, new in new }
        // 実行役（xctrunner）の PATH には Homebrew のフォルダが入っていない。git は `git lfs` の git-lfs を
        // PATH からしか探さないので、GitHub の実行機（git も git-lfs も Homebrew で入っている）で、
        // `swift test` では動く git-lfs が、画面テストでは「入っていない」と判断されていた。
        // アプリ（`LoginEnvironment.addingDirectory(ofGit:to:)`）と同じく、使う git のフォルダを PATH の末尾に足す。
        let gitFolder = (gitPath as NSString).deletingLastPathComponent
        let path = environment["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        if !path.split(separator: ":").contains(Substring(gitFolder)) {
            environment["PATH"] = path + ":" + gitFolder
        }
        process.environment = environment
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self), String(decoding: errorData, as: UTF8.self))
    }

    /// リポジトリの中のファイルに書く。
    func write(_ text: String, to relativePath: String) throws {
        let url = repo.appendingPathComponent(relativePath)
        // 途中のフォルダがまだ無いパス（Sources/Cart/… など）にも書けるようにする。
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// 手元のブランチ名の一覧。
    func localBranches() throws -> [String] {
        try git(["branch", "--list", "--format=%(refname:short)"])
            .split(separator: "\n").map(String.init)
    }

    func currentBranch() throws -> String {
        try gitLine(["rev-parse", "--abbrev-ref", "HEAD"])
    }

    // MARK: - アプリ

    /// `--ui-test --action <名前> --target <リポジトリ>` で起動する（操作名は MenuAction の rawValue）。
    func launch(action: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test", "--action", action, "--target", repo.path] + launchLanguage
        app.launchEnvironment = gitEnvironment
        app.launch()
        return app
    }

    /// ファイル・フォルダを選ぶ対話の答えを渡して起動する。対話は出ず、開かれるたびに `panelAnswers` を先頭から 1 つずつ使う
    /// （アプリの `PanelChooser`。空文字は「キャンセル」、使い切った後もキャンセル）。
    /// - Parameters:
    ///   - target: `--target` に渡すフォルダ。nil ならテスト用のリポジトリ。
    ///   - selecting: `--selected` に渡す、リポジトリの中の相対パス。
    ///   - extraEnvironment: 足す環境変数。
    func launchAnsweringPanels(
        action: String, panelAnswers: [String], target: URL? = nil, selecting relativePaths: [String] = [],
        extraEnvironment: [String: String] = [:]
    ) -> XCUIApplication {
        XCTAssertFalse(panelAnswers.contains { $0.contains("|") }, "答えのパスに | は使えない（区切りに使う）")
        let app = XCUIApplication()
        var arguments = ["--ui-test", "--action", action, "--target", (target ?? repo).path]
        for path in relativePaths { arguments += ["--selected", repo.appendingPathComponent(path).path] }
        app.launchArguments = arguments + launchLanguage
        app.launchEnvironment = gitEnvironment.merging(
            extraEnvironment.merging(["TERRAPIN_UITEST_PANEL_ANSWERS": panelAnswers.joined(separator: "|")]) { _, new in new }
        ) { _, new in new }
        app.launch()
        return app
    }

    /// タイトルの画面が開くまで待つ。
    func waitForWindow(_ app: XCUIApplication, title: String, timeout: TimeInterval = 30) -> XCUIElement {
        let window = app.windows[title]
        XCTAssertTrue(window.waitForExistence(timeout: timeout), "「\(title)」の画面が開かない")
        return window
    }

    /// 部品が押せる状態になるまで待つ。
    func waitUntilEnabled(_ element: XCUIElement, timeout: TimeInterval = 15) {
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: element)
        wait(for: [enabled], timeout: timeout)
    }

    /// 部品（画面を含む）が消えるまで待つ。
    func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 30) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        wait(for: [gone], timeout: timeout)
    }

    /// 条件（git で確かめる結果など）が成り立つまで待つ。
    func waitUntil(_ description: String, timeout: TimeInterval = 30, _ condition: @escaping () -> Bool) {
        let predicate = NSPredicate { _, _ in condition() }
        let met = expectation(for: predicate, evaluatedWith: nil)
        met.expectationDescription = description
        wait(for: [met], timeout: timeout)
    }

    /// 入力欄をクリックして文字を打つ。
    func typeText(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 10), "入力欄が見つからない")
        field.click()
        field.typeText(text)
    }
}
