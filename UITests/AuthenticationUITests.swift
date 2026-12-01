import XCTest

/// 画面テストの中で立てる、Basic 認証つきの git の HTTP サーバー（`Scripts/test-git-http-server.py`）。
/// TerrapinCore のテストの `GitHTTPTestServer` と同じもの（テストのターゲットが別なので、ここにも置く）。
///
/// 実行役（xctrunner）はサンドボックスの中で動き、GitHub の実行機では子プロセスが 127.0.0.1 で待ち受けられない
/// （`Operation not permitted`）。そのため CI では、`LFSUITestServer` と同じく画面テストの前にサーバーを立て
/// （`Scripts/start-http-test-server.sh`）、そのフォルダを環境変数 `TERRAPIN_UITEST_HTTP_SERVER` で渡す
/// （`.github/workflows/ci.yml`）。フォルダには `port`・`auth.log`（認証の成否）・`server.err`・`root`（公開するリポジトリ）・
/// `template.git`（リポジトリの元）がある。実行役はそのフォルダに書けないので、リポジトリはサーバーが最初の認証の通った
/// 要求で `template.git` から写して作る（`--template`）。
/// - 渡されたのにサーバーが待ち受けていない（`port` が無い）ときは、飛ばさずに失敗にする（CI で黙って緑にしない）。
/// - 渡されなければ、ここで立てる（手元の Mac 向け）。待ち受けられなければ、その事実を残して `XCTSkip` にする。
/// アプリ側にサーバーを起動する口は作らない（製品に混ぜない）。
/// XCTestCase の中から libc の関数を直接呼ばないよう、クラスの外に置く。
final class AuthUITestHTTPServer {
    static let user = "sample-user"
    static let password = "sample-pass-123"
    static let folderKey = "TERRAPIN_UITEST_HTTP_SERVER"

    let root: URL
    let port: Int
    /// 外で立てたサーバーのときの、リポジトリの元（サーバーが写す）。ここで立てたときは nil。
    let template: URL?
    /// ここで立てたときだけ持つ（外で立てたものは止めない）。
    private let process: Process?
    private let logURL: URL

    /// リポジトリの中にあるサーバーのスクリプト（このファイルから辿る。`/` は読めるので、実行役からも読める）。
    static var scriptPath: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Scripts/test-git-http-server.py").path
    }

    init(folder: URL, gitPath: String) throws {
        if let given = ProcessInfo.processInfo.environment[Self.folderKey], !given.isEmpty {
            let shared = URL(fileURLWithPath: given)
            let text = (try? String(contentsOf: shared.appendingPathComponent("port"), encoding: .utf8)) ?? ""
            guard let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                // 外でサーバーを立てる手順はあったのに、待ち受けていない。飛ばさずに失敗にし、サーバーの記録を残す。
                let detail = (try? String(contentsOf: shared.appendingPathComponent("server.err"), encoding: .utf8)) ?? "（server.err を読めない）"
                print("AuthUITestHTTPServer: \(Self.folderKey)（\(given)）のサーバーが待ち受けていない。server.err:\n\(detail)")
                XCTFail("\(Self.folderKey) のサーバーが待ち受けていない（port を読めない: \"\(text)\"）。server.err: \(detail)")
                throw ServerFailed()
            }
            port = value
            root = shared.appendingPathComponent("root")
            template = shared.appendingPathComponent("template.git")
            logURL = shared.appendingPathComponent("auth.log")
            process = nil
            return
        }

        let python = try Self.locatePython()
        let script = Self.scriptPath
        guard FileManager.default.fileExists(atPath: script) else {
            throw XCTSkip("テスト用サーバーのスクリプトが見つからない: \(script)")
        }
        root = folder.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let portURL = folder.appendingPathComponent("port")
        logURL = folder.appendingPathComponent("auth.log")
        let errorURL = folder.appendingPathComponent("server.err")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        FileManager.default.createFile(atPath: errorURL.path, contents: nil)

        template = nil
        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        // スクリプトは直接実行せず、python3 に読ませる（実行役が書いたファイルではないが、作法をそろえる）。
        process.arguments = [
            script, "--root", root.path, "--user", Self.user, "--password", Self.password,
            "--port-file", portURL.path, "--log", logURL.path, "--git", gitPath, "--lifetime", "600",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = try FileHandle(forWritingTo: errorURL)
        do {
            try process.run()
        } catch {
            print("AuthUITestHTTPServer: python3 を実行役から起動できない: \(error)")
            throw XCTSkip("python3 を実行役（サンドボックスの中）から起動できない: \(error)")
        }

        let deadline = Date().addingTimeInterval(15)
        var found: Int?
        while Date() < deadline {
            if let text = try? String(contentsOf: portURL, encoding: .utf8),
               let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                found = value
                break
            }
            if !process.isRunning { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard let found else {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            let detail = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
            // 実機で何が起きたかを、テストの出力（uitest.log）に必ず残す。
            print("AuthUITestHTTPServer: サーバーが待ち受けを始めない（終了コード \(process.terminationStatus)）: \(detail)")
            switch process.terminationStatus {
            case 3:
                throw XCTSkip("実行役（サンドボックスの中）から 127.0.0.1 で待ち受けられない: \(detail)")
            case 4:
                throw XCTSkip("git http-backend が見つからない: \(detail)")
            default:
                XCTFail("テスト用サーバーが起動しない（終了コード \(process.terminationStatus)）: \(detail)")
                throw ServerFailed()
            }
        }
        port = found
        self.process = process
    }

    struct ServerFailed: Error {}

    func stop() {
        guard let process else { return }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }

    func url(_ repository: String) -> String {
        "http://127.0.0.1:\(port)/\(repository)"
    }

    /// 受け取った認証の成否（`none` / `rejected` / `accepted`）を届いた順に。外で立てたサーバーはほかのテストと
    /// 共有するので、そのリポジトリ（`/<repository>/...`）への要求の分だけを見る。記録の 1 行は「成否 方法 パス」。
    func authenticationResults(repository: String) -> [String] {
        let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { line -> String? in
            let fields = line.split(separator: " ")
            guard fields.count >= 3, fields[2].hasPrefix("/\(repository)/") else { return nil }
            return String(fields[0])
        }
    }

    /// 使える python3 を探す。`/usr/bin/python3`、`xcrun -f python3`、Homebrew の順。
    /// 見つかっても、標準ライブラリの http.server を読み込めないものは使わない。
    static func locatePython() throws -> String {
        var candidates = ["/usr/bin/python3"]
        if let xcrun = firstLine("/usr/bin/xcrun", ["-f", "python3"]) { candidates.append(xcrun) }
        candidates += ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
        var tried: [String] = []
        for candidate in candidates where !tried.contains(candidate) {
            tried.append(candidate)
            guard FileManager.default.isExecutableFile(atPath: candidate) else { continue }
            if firstLine(candidate, ["-c", "import http.server, base64, subprocess; print('ok')"]) == "ok" { return candidate }
        }
        print("AuthUITestHTTPServer: python3 が見つからない（探した場所: \(tried.joined(separator: ", "))）")
        throw XCTSkip("python3 が見つからない（探した場所: \(tried.joined(separator: ", "))）")
    }

    private static func firstLine(_ executable: String, _ arguments: [String]) -> String? {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").first
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

/// 認証を求めるサーバーへの Push で、認証の入力欄が出て、答えると Push が通ること・キャンセルすると失敗して案内が出ること。
///
/// 入力欄は、`--ui-test` のときは画面テスト中のアプリ本体のプロセスに出る（`UITestAskPassChannel`。開発用のビルドだけ）。
/// そのため、普通の `app` から識別子（`askpass-field`）で探せる。名前はすべて架空。
final class AuthenticationUITests: TerrapinUITestCase {
    private var server: AuthUITestHTTPServer!
    private var bare: URL!
    /// サーバー上のリポジトリ名。CI では 1 つのサーバーを使い回すので、そのときは毎回ちがう名前にする。
    private var repositoryName = "origin-shop.git"

    /// 実行機の credential.helper（キーチェーン）に答えを保存させない・そこから読ませない。
    private let noCredentialHelper = [
        "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "credential.helper", "GIT_CONFIG_VALUE_0": "",
    ]

    override func setUpWithError() throws {
        try super.setUpWithError()
        let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        let gitPath = candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/git"
        server = try AuthUITestHTTPServer(folder: siblingURL("http-server"), gitPath: gitPath)

        if let template = server.template {
            // 外で立てたサーバー: 実行役はサーバーのフォルダに書けない。サーバーは、認証の通った最初の要求で
            // template.git を写してリポジトリを作るので、手元の main を template.git の main にそろえ、上流にする。
            repositoryName = "origin-shop-\(UUID().uuidString.prefix(8).lowercased()).git"
            bare = server.root.appendingPathComponent(repositoryName)
            try git(["remote", "add", "origin", server.url(repositoryName)])
            try git(["fetch", template.path, "+refs/heads/main:refs/remotes/origin/main"])
            try git(["reset", "--hard", "refs/remotes/origin/main"])
            try git(["branch", "--set-upstream-to", "origin/main", "main"])
            return
        }
        // サーバーが公開する bare リポジトリに、まずローカルのパスで main を送って上流にする（認証なし）。
        bare = server.root.appendingPathComponent(repositoryName)
        try git(["init", "--bare", "-b", "main", bare.path])
        try git(["remote", "add", "origin", bare.path])
        try git(["push", "-u", "origin", "main"])
        // そのあと origin を、認証を求める HTTP の URL に替える。
        try git(["remote", "set-url", "origin", server.url(repositoryName)])
    }

    override func tearDownWithError() throws {
        // テスト用サーバーへの要求のときに macOS の許可の窓（ローカルネットワークなど）が出ていたら、
        // その文言を記録に残して失敗にする（ほかの画面テストを黙って覆わせない。Issue #98）。
        if let dialog = systemDialogText() {
            print("AuthenticationUITests: system dialog after \(name): \(dialog)")
            XCTFail("認証の画面テストのあとに、macOS の許可を求める窓が出ている: \(dialog)")
        }
        server?.stop()
        try super.tearDownWithError()
    }

    // MARK: - 道具

    /// サーバー側の main。外で立てたサーバーで、まだリポジトリが作られていない（認証の通った要求が無い）ときは、
    /// 写す元（template.git）の main。
    private func originMain() throws -> String {
        var source = bare.path
        if let template = server.template, !FileManager.default.fileExists(atPath: bare.path) {
            source = template.path
        }
        return try gitLine(["--git-dir", source, "rev-parse", "main"])
    }

    /// 手元で 1 つコミットを足す。
    private func commitPaymentForPush() throws -> String {
        try write("struct PaymentView {}\n", to: "PaymentView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add payment"])
        return try gitLine(["rev-parse", "HEAD"])
    }

    /// Push の画面を開いて実行を押す。
    private func startPush(_ app: XCUIApplication) -> XCUIElement {
        let window = waitForWindow(app, title: "Push — sample-shop")
        let runButton = window.buttons["operation-run-button"]
        XCTAssertTrue(runButton.waitForExistence(timeout: 15))
        waitUntilEnabled(runButton)
        runButton.click()
        return window
    }

    /// 認証の入力欄（NSAlert の中の欄。ユーザー名は普通の欄、パスワードは隠す欄）。
    private func askPassField(_ app: XCUIApplication, secure: Bool) -> XCUIElement {
        let field = secure ? app.secureTextFields["askpass-field"].firstMatch : app.textFields["askpass-field"].firstMatch
        XCTAssertTrue(
            field.waitForExistence(timeout: 30),
            secure ? "パスワードの入力欄が出ない" : "ユーザー名の入力欄が出ない（認証の質問が画面テスト中のアプリに届いていない）"
        )
        return field
    }

    /// 入力欄の窓のボタンを押す。窓（dialog）の中で探し、見つからなければアプリ全体から探す
    /// （Push の画面には「OK」「キャンセル」のボタンが無いので、取り違えない）。
    private func pressAskPassButton(_ app: XCUIApplication, title: String) {
        let inDialog = app.dialogs.buttons[title].firstMatch
        if inDialog.waitForExistence(timeout: 3) {
            inDialog.click()
            return
        }
        pressAlertButton(app, title: title)
    }

    private func pushLogText(in window: XCUIElement) -> String {
        window.staticTexts.matching(identifier: "operation-log-line").allElementsBoundByIndex
            .map { shownText($0) }
            .joined(separator: "\n")
    }

    // MARK: - テスト

    /// 利用者名とパスワードを入れると Push が完了し、サーバー側のリポジトリにコミットが届く。
    func testPushAsksForCredentialsAndSendsCommit() throws {
        let head = try commitPaymentForPush()
        let before = try originMain()
        XCTAssertNotEqual(before, head, "事前準備: まだ送っていない")

        let app = launch(action: "push", extraEnvironment: noCredentialHelper)
        defer { app.terminate() }
        let window = startPush(app)

        let userField = askPassField(app, secure: false)
        userField.click()
        userField.typeText(AuthUITestHTTPServer.user)
        pressAskPassButton(app, title: "OK")

        let passwordField = askPassField(app, secure: true)
        passwordField.click()
        passwordField.typeText(AuthUITestHTTPServer.password)
        pressAskPassButton(app, title: "OK")

        let succeeded = anyElement("operation-succeeded", in: window)
        if !succeeded.waitForExistence(timeout: 60) {
            XCTFail("Push が完了と表示されない:\n\(pushLogText(in: window))")
        }
        waitUntil("サーバー側のリポジトリにコミットが届く") { (try? self.originMain()) == head }
        XCTAssertTrue(server.authenticationResults(repository: repositoryName).contains("accepted"), "サーバーが認証を受け付けていない")
        XCTAssertFalse(server.authenticationResults(repository: repositoryName).contains("rejected"))
        // 入れたパスワードは、出力欄に出ない。
        XCTAssertFalse(pushLogText(in: window).contains(AuthUITestHTTPServer.password))
    }

    /// 入力欄でキャンセルすると Push は失敗し、理由（git の出力）と認証の案内が出る。サーバー側は変わらない。
    func testCancellingCredentialsFailsPushWithAdvice() throws {
        _ = try commitPaymentForPush()
        let before = try originMain()

        let app = launch(action: "push", extraEnvironment: noCredentialHelper)
        defer { app.terminate() }
        let window = startPush(app)

        _ = askPassField(app, secure: false)
        pressAskPassButton(app, title: "キャンセル")

        let failed = anyElement("operation-failed", in: window)
        XCTAssertTrue(failed.waitForExistence(timeout: 60), "Push が失敗と表示されない:\n\(pushLogText(in: window))")
        // 案内の文は製品の AuthenticationAdvice（HTTPS）のもの。
        waitForText(identifier: "operation-auth-advice", containing: "アクセストークン", in: window)
        XCTAssertFalse(pushLogText(in: window).isEmpty, "失敗の理由（git の出力）が出力欄に無い")
        XCTAssertEqual(try originMain(), before, "サーバー側のリポジトリが変わってはいけない")
        XCTAssertFalse(server.authenticationResults(repository: repositoryName).contains("accepted"))
    }
}
