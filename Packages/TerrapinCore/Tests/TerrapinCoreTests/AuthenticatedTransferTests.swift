import XCTest
@testable import TerrapinCore

/// テストの中で立てる、Basic 認証つきの git の HTTP サーバー（`Scripts/test-git-http-server.py`）。
///
/// python3 と `git http-backend` があるときだけ使える。どちらかが無い、または 127.0.0.1 で待ち受けられないときは
/// 理由を添えて `XCTSkip` を投げる（黙って通さない）。利用者名とパスワードは架空のもの。
final class GitHTTPTestServer {
    static let user = "sample-user"
    static let password = "sample-pass-123"

    /// 公開する bare リポジトリを置くフォルダ。
    let root: String
    let port: Int
    private let process: Process
    private let logPath: String

    /// リポジトリの中にあるサーバーのスクリプト（このファイルから辿る）。
    static var scriptPath: String {
        var url = URL(fileURLWithPath: #filePath)
        // Tests/TerrapinCoreTests/<このファイル> → Packages/TerrapinCore → リポジトリの最上位。
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("Scripts/test-git-http-server.py").path
    }

    /// - Parameters:
    ///   - folder: サーバーの作業用フォルダ（中に公開用の `root`、ポート番号と認証の記録のファイルを作る）。
    ///   - gitPath: http-backend の場所を調べるのに使う git。
    init(folder: String, gitPath: String) throws {
        let python = try Self.locatePython()
        let script = Self.scriptPath
        guard FileManager.default.fileExists(atPath: script) else {
            throw XCTSkip("テスト用サーバーのスクリプトが見つからない: \(script)")
        }
        root = folder + "/root"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let portFile = folder + "/port"
        logPath = folder + "/auth.log"
        let errorPath = folder + "/server.err"
        FileManager.default.createFile(atPath: logPath, contents: nil)
        FileManager.default.createFile(atPath: errorPath, contents: nil)

        process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [
            script, "--root", root, "--user", Self.user, "--password", Self.password,
            "--port-file", portFile, "--log", logPath, "--git", gitPath, "--lifetime", "600",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = try FileHandle(forWritingTo: URL(fileURLWithPath: errorPath))
        try process.run()

        let deadline = Date().addingTimeInterval(15)
        var found: Int?
        while Date() < deadline {
            if let text = try? String(contentsOfFile: portFile, encoding: .utf8),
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
            let detail = (try? String(contentsOfFile: errorPath, encoding: .utf8)) ?? ""
            switch process.terminationStatus {
            case 3:
                throw XCTSkip("テスト用サーバーが 127.0.0.1 で待ち受けられない: \(detail)")
            case 4:
                throw XCTSkip("git http-backend が見つからない: \(detail)")
            default:
                XCTFail("テスト用サーバーが起動しない（終了コード \(process.terminationStatus)）: \(detail)")
                throw ServerFailed()
            }
        }
        port = found
    }

    struct ServerFailed: Error {}

    func stop() {
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }

    /// サーバーの URL。`user` と `password` を渡すと URL に埋め込む。
    func url(_ repository: String, user: String? = nil, password: String? = nil) -> String {
        var credentials = ""
        if let user {
            credentials = user + (password.map { ":" + $0 } ?? "") + "@"
        }
        return "http://\(credentials)127.0.0.1:\(port)/\(repository)"
    }

    /// 受け取った認証の成否（`none` / `rejected` / `accepted`）を、届いた順に並べたもの。
    func authenticationResults() -> [String] {
        let text = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { $0.split(separator: " ").first.map(String.init) }
    }

    /// 使える python3 を探す。`/usr/bin/python3`、`xcrun -f python3`、Homebrew、PATH の順。
    /// 見つかっても、標準ライブラリの http.server を読み込めないものは使わない。
    static func locatePython() throws -> String {
        var candidates = ["/usr/bin/python3"]
        if let xcrun = run("/usr/bin/xcrun", ["-f", "python3"]) { candidates.append(xcrun) }
        candidates += ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        candidates += path.split(separator: ":").map { "\($0)/python3" }
        var tried: [String] = []
        for candidate in candidates where !tried.contains(candidate) {
            tried.append(candidate)
            guard FileManager.default.isExecutableFile(atPath: candidate) else { continue }
            if run(candidate, ["-c", "import http.server, base64, subprocess; print('ok')"]) == "ok" { return candidate }
        }
        throw XCTSkip("python3 が見つからない（探した場所: \(tried.joined(separator: ", "))）")
    }

    /// 実行して、成功したときだけ標準出力の 1 行目を返す。
    private static func run(_ executable: String, _ arguments: [String]) -> String? {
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
        let line = String(decoding: data, as: UTF8.self).split(separator: "\n").first.map(String.init)
        return line?.trimmingCharacters(in: .whitespaces)
    }
}

/// 認証を求めるサーバー相手に、`RepositoryOperations` の Clone / Fetch / Pull / Push が
/// askpass（テスト用の、決まった答えを返すスクリプト）を通して認証できること。
final class AuthenticatedTransferTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var server: GitHTTPTestServer!
    /// 公開する bare リポジトリの場所。
    private var originPath: String!

    /// 利用者の credential.helper（キーチェーンなど）に答えを保存させない・そこから読ませない。
    private let noCredentialHelper = [
        "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "credential.helper", "GIT_CONFIG_VALUE_0": "",
    ]

    override func setUp() async throws {
        sandbox = try GitSandbox()
        server = try GitHTTPTestServer(folder: sandbox.path("server"), gitPath: sandbox.runner.gitPath)
        // 公開する bare リポジトリに、最初のコミットをローカルのパスで送っておく（認証なし）。
        originPath = server.root + "/origin-shop.git"
        try FileManager.default.createDirectory(atPath: originPath, withIntermediateDirectories: true)
        try await sandbox.runner.run(["init", "--bare", "-b", "main"], in: originPath)
        let seed = try await sandbox.makeRepository("seed")
        try seed.write("README.md", "v1\n")
        try await seed.add(paths: ["README.md"])
        _ = try await seed.commit(message: "first", paths: ["README.md"])
        try await seed.output(["push", originPath, "main"])
    }

    override func tearDown() {
        server?.stop()
        sandbox?.remove()
    }

    // MARK: - 道具

    /// 質問文を記録し、利用者名とパスワードに決まった答えを返す askpass。`password` が nil なら答えずに失敗する。
    private func installAskPass(password: String?) throws -> (script: String, log: String) {
        let folder = sandbox.path("askpass")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let log = folder + "/prompts.log"
        let script = folder + "/answer.sh"
        let answer = password.map { "echo '\($0)'" } ?? "exit 1"
        try writeExecutable(script, """
        #!/bin/sh
        printf '%s\\n' "$1" >> '\(log)'
        case "$1" in
          Username*) echo '\(GitHTTPTestServer.user)' ;;
          Password*) \(answer) ;;
          *) exit 1 ;;
        esac
        """)
        return (script, log)
    }

    private func runner(askPass: String?) -> GitRunner {
        GitRunner(
            gitPath: sandbox.runner.gitPath,
            environment: sandbox.runner.baseEnvironment.merging(noCredentialHelper) { _, new in new },
            askPassScriptPath: askPass
        )
    }

    private func prompts(_ log: String) -> [String] {
        ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// 別の人が origin に直接（ローカルのパスで）コミットを足す。そのコミットを返す。
    private func teammatePushes(_ file: String, _ text: String) async throws -> String {
        let teammate = RepositoryOperations(runner: sandbox.runner, root: sandbox.path("teammate"))
        if !FileManager.default.fileExists(atPath: teammate.root) {
            try await sandbox.runner.run(["clone", "-q", originPath, teammate.root], in: sandbox.base.path)
        }
        try teammate.write(file, text)
        try await teammate.add(paths: [file])
        let hash = try await teammate.commit(message: "Add \(file)", paths: [file])
        try await teammate.output(["push", "-q", "origin", "main"])
        return hash
    }

    private func originHead() async throws -> String {
        let result = try await sandbox.runner.run(["rev-parse", "main"], in: originPath)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 正しい答え

    func testCloneFetchPullPushAuthenticateThroughAskPass() async throws {
        let askPass = try installAskPass(password: GitHTTPTestServer.password)
        let runner = runner(askPass: askPass.script)
        let url = server.url("origin-shop.git")

        let cloned = try await RepositoryOperations.clone(url: url, into: sandbox.path("sample-shop"), runner: runner)
        XCTAssertEqual(try cloned.read("README.md"), "v1\n")
        XCTAssertEqual(prompts(askPass.log), [
            "Username for 'http://127.0.0.1:\(server.port)': ",
            "Password for 'http://\(GitHTTPTestServer.user)@127.0.0.1:\(server.port)': ",
        ])
        // アプリの分類が、実際の質問文に当たること。
        XCTAssertEqual(AskPassPrompt.classify(prompts(askPass.log)[0]), .username(target: "http://127.0.0.1:\(server.port)"))
        XCTAssertEqual(
            AskPassPrompt.classify(prompts(askPass.log)[1]),
            .password(target: "http://\(GitHTTPTestServer.user)@127.0.0.1:\(server.port)")
        )
        XCTAssertEqual(server.authenticationResults().first, "none", "最初は認証なしで来て、401 で聞き直すこと")
        XCTAssertTrue(server.authenticationResults().contains("accepted"))
        XCTAssertFalse(server.authenticationResults().contains("rejected"))

        // Fetch: 別の人が足したコミットが追跡ブランチに入る。
        let cart = try await teammatePushes("CartView.swift", "struct CartView {}\n")
        try await cloned.fetch()
        let tracking = try await cloned.output(["rev-parse", "refs/remotes/origin/main"])
        XCTAssertEqual(tracking, cart)

        // Pull: さらに足されたコミットまで取り込む。
        let coupon = try await teammatePushes("Coupon.swift", "struct Coupon {}\n")
        try await cloned.pull()
        let pulled = try await cloned.output(["rev-parse", "HEAD"])
        XCTAssertEqual(pulled, coupon)

        // Push: 手元のコミットがサーバー側のリポジトリに届く。
        try cloned.write("PaymentView.swift", "struct PaymentView {}\n")
        try await cloned.add(paths: ["PaymentView.swift"])
        let payment = try await cloned.commit(message: "Add payment", paths: ["PaymentView.swift"])
        try await cloned.push()
        let pushed = try await originHead()
        XCTAssertEqual(pushed, payment)

        // 4 回の通信のそれぞれで、利用者名とパスワードを 1 回ずつ聞いた。
        XCTAssertEqual(prompts(askPass.log).count, 8, prompts(askPass.log).joined(separator: "\n"))
        XCTAssertFalse(server.authenticationResults().contains("rejected"))
    }

    // MARK: - 間違った答え・答えない

    func testWrongPasswordFailsWithHTTPSAdvice() async throws {
        let askPass = try installAskPass(password: "wrong-pass-999")
        let runner = runner(askPass: askPass.script)
        let destination = sandbox.path("sample-shop")
        let lines = LineCollector()

        let error = await expectError("間違ったパスワードで Clone できてしまった") {
            try await RepositoryOperations.clone(
                url: server.url("origin-shop.git"), into: destination, runner: runner, onOutput: { lines.add($0) }
            )
        }
        let git = try XCTUnwrap(error as? GitError, String(describing: error))
        XCTAssertEqual(git.kind, .authenticationFailed, git.stderr)
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: git.stderr), .https, git.stderr)
        XCTAssertEqual(AuthenticationAdvice.text(for: git), AuthenticationAdvice.text(for: .https))
        XCTAssertTrue(server.authenticationResults().contains("rejected"))
        XCTAssertFalse(server.authenticationResults().contains("accepted"))
        XCTAssertEqual(prompts(askPass.log).count, 2, "利用者名とパスワードを 1 回ずつ聞いて、あきらめること")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination), "失敗した Clone のフォルダが残っている")
        // 答えたパスワードは、出力にもエラー文にも出ない。
        XCTAssertFalse(git.stderr.contains("wrong-pass-999"))
        XCTAssertFalse(lines.lines.contains { $0.text.contains("wrong-pass-999") })

        // すでにあるリポジトリからの Push も同じく失敗し、サーバー側は変わらない。
        let before = try await originHead()
        let local = RepositoryOperations(runner: sandbox.runner, root: sandbox.path("local"))
        try await sandbox.runner.run(["clone", "-q", originPath, local.root], in: sandbox.base.path)
        try await local.output(["remote", "set-url", "origin", server.url("origin-shop.git")])
        try local.write("PaymentView.swift", "struct PaymentView {}\n")
        try await local.add(paths: ["PaymentView.swift"])
        _ = try await local.commit(message: "Add payment", paths: ["PaymentView.swift"])
        let pushing = RepositoryOperations(runner: runner, root: local.root)
        let pushError = await expectError("間違ったパスワードで Push できてしまった") {
            try await pushing.push(setUpstream: true)
        }
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: (pushError as? GitError)?.stderr ?? ""), .https)
        let after = try await originHead()
        XCTAssertEqual(after, before, "サーバー側のリポジトリが変わってはいけない")
    }

    func testCancelledAskPassFailsWithHTTPSAdvice() async throws {
        let askPass = try installAskPass(password: nil)
        let runner = runner(askPass: askPass.script)
        let error = await expectError("答えなかったのに Clone できてしまった") {
            try await RepositoryOperations.clone(url: server.url("origin-shop.git"), into: sandbox.path("sample-shop"), runner: runner)
        }
        let git = try XCTUnwrap(error as? GitError, String(describing: error))
        XCTAssertEqual(git.kind, .authenticationFailed, git.stderr)
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: git.stderr), .https, git.stderr)
        XCTAssertFalse(server.authenticationResults().contains("accepted"))
    }

    /// askpass が無いとき（Linux のテストや、書き出しに失敗したとき）は、端末で聞くこともできないので、
    /// 待たずに「聞けない」失敗になる。
    func testWithoutAskPassFailsBecauseThereIsNoTerminal() async throws {
        let runner = runner(askPass: nil)
        let started = Date()
        let error = await expectError("askpass が無いのに Clone できてしまった") {
            try await RepositoryOperations.clone(url: server.url("origin-shop.git"), into: sandbox.path("sample-shop"), runner: runner)
        }
        let git = try XCTUnwrap(error as? GitError, String(describing: error))
        XCTAssertTrue(git.stderr.contains("terminal prompts disabled"), git.stderr)
        XCTAssertEqual(git.kind, .authenticationFailed)
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: git.stderr), .https)
        XCTAssertLessThan(Date().timeIntervalSince(started), 30, "質問で止まらずに失敗すること")
        XCTAssertEqual(server.authenticationResults(), ["none"], "認証を付けずに 1 回来て、あきらめること")
    }

    // MARK: - URL に埋めたパスワード

    func testPasswordInURLIsNotShownInOutputOrErrors() async throws {
        let askPass = try installAskPass(password: GitHTTPTestServer.password)
        let runner = runner(askPass: askPass.script)

        // 正しいパスワードを埋めた URL: 聞かずに通り、出力にパスワードが出ない。
        let lines = LineCollector()
        let cloned = try await RepositoryOperations.clone(
            url: server.url("origin-shop.git", user: GitHTTPTestServer.user, password: GitHTTPTestServer.password),
            into: sandbox.path("sample-shop"), runner: runner, onOutput: { lines.add($0) }
        )
        XCTAssertEqual(try cloned.read("README.md"), "v1\n")
        XCTAssertEqual(prompts(askPass.log), [], "URL に答えがあるので聞かないこと")
        XCTAssertFalse(lines.lines.isEmpty, "進捗が届いていない")
        XCTAssertFalse(lines.lines.contains { $0.text.contains(GitHTTPTestServer.password) })

        // Fetch の出力（取得元の URL を表示する）にも出ない。
        _ = try await teammatePushes("CartView.swift", "struct CartView {}\n")
        let fetchLines = LineCollector()
        try await cloned.fetch(onOutput: { fetchLines.add($0) })
        XCTAssertFalse(fetchLines.lines.contains { $0.text.contains(GitHTTPTestServer.password) })
        XCTAssertTrue(fetchLines.lines.contains { $0.text.contains("127.0.0.1:\(server.port)") }, "取得元の表示が無い")

        // 間違ったパスワードを埋めた URL: 失敗し、エラー文・出力・案内のどれにもパスワードが出ない。
        let failedLines = LineCollector()
        let error = await expectError("間違ったパスワードで Clone できてしまった") {
            try await RepositoryOperations.clone(
                url: server.url("origin-shop.git", user: GitHTTPTestServer.user, password: "wrong-pass-999"),
                into: sandbox.path("other-shop"), runner: runner, onOutput: { failedLines.add($0) }
            )
        }
        let git = try XCTUnwrap(error as? GitError, String(describing: error))
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: git.stderr), .https, git.stderr)
        XCTAssertFalse(git.stderr.contains("wrong-pass-999"), git.stderr)
        XCTAssertFalse(failedLines.lines.contains { $0.text.contains("wrong-pass-999") })
        XCTAssertFalse(AuthenticationAdvice.text(for: git)?.contains("wrong-pass-999") ?? false)
        // 入力欄に出す質問文も、URL のパスワードを伏せる。
        let dialog = AskPassDialog.make(
            prompt: "Password for '\(server.url("origin-shop.git", user: GitHTTPTestServer.user, password: "wrong-pass-999"))': ",
            mode: .input, credentialHelperConfigured: false
        )
        XCTAssertFalse(dialog.message.contains("wrong-pass-999"), dialog.message)
    }
}
