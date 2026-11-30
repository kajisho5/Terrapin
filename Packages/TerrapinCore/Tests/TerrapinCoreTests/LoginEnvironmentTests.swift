import XCTest
@testable import TerrapinCore

final class LoginEnvironmentTests: XCTestCase {
    private let marker = "__TERRAPIN_ENV_TEST__"

    private func output(_ records: [String], before: String = "", after: String = "") -> Data {
        Data((before + marker + records.map { $0 + "\0" }.joined() + marker + after).utf8)
    }

    // MARK: - 解析

    func testParseBasic() {
        let parsed = LoginEnvironment.parse(
            output(["PATH=/opt/homebrew/bin:/usr/bin", "SSH_AUTH_SOCK=/tmp/agent.sock", "EMPTY="]), marker: marker
        )
        XCTAssertEqual(parsed, ["PATH": "/opt/homebrew/bin:/usr/bin", "SSH_AUTH_SOCK": "/tmp/agent.sock", "EMPTY": ""])
    }

    func testParseValuesWithEqualsAndNewlines() {
        let parsed = LoginEnvironment.parse(
            output(["OPTIONS=--color=auto -x=1", "MULTI=1 行目\n2 行目\nKEY=VALUE のような行", "名前=値"]), marker: marker
        )
        XCTAssertEqual(parsed, [
            "OPTIONS": "--color=auto -x=1",
            "MULTI": "1 行目\n2 行目\nKEY=VALUE のような行",
            "名前": "値",
        ])
    }

    func testParseIgnoresShellNoiseAroundMarkers() {
        let parsed = LoginEnvironment.parse(
            output(["PATH=/usr/bin"], before: "ようこそ!\nFAKE=1\0Last login: today\n", after: "\nlogout\nPATH=/wrong\0"),
            marker: marker
        )
        XCTAssertEqual(parsed, ["PATH": "/usr/bin"])
    }

    func testParseSkipsRecordsWithoutKey() {
        let parsed = LoginEnvironment.parse(output(["=値だけ", "イコールなし", "OK=1"]), marker: marker)
        XCTAssertEqual(parsed, ["OK": "1"])
    }

    func testParseRejectsIncompleteOutput() {
        XCTAssertNil(LoginEnvironment.parse(Data(), marker: marker))
        XCTAssertNil(LoginEnvironment.parse(Data("PATH=/usr/bin\0".utf8), marker: marker), "目印が無い")
        XCTAssertNil(LoginEnvironment.parse(Data((marker + "PATH=/usr/bin\0").utf8), marker: marker), "途中で切れている")
        XCTAssertNil(LoginEnvironment.parse(output(["PATH=/usr/bin"]), marker: ""))
        XCTAssertEqual(LoginEnvironment.parse(output([]), marker: marker), [:])
    }

    // MARK: - 合成

    func testMergeUsesCapturedPath() {
        let merged = LoginEnvironment.merge(
            current: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/Users/sample", "LANG": "ja_JP.UTF-8"],
            captured: ["PATH": "/Users/sample/bin:/opt/homebrew/bin:/usr/bin:/bin", "HOME": "/elsewhere", "EDITOR": "vi"]
        )
        XCTAssertEqual(merged, [
            "PATH": "/Users/sample/bin:/opt/homebrew/bin:/usr/bin:/bin", "HOME": "/Users/sample", "LANG": "ja_JP.UTF-8",
        ], "取り込むのは PATH と SSH_AUTH_SOCK だけ")
    }

    func testMergeFallsBackToHomebrewPrefix() {
        let current = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let expected = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        XCTAssertEqual(LoginEnvironment.merge(current: current, captured: nil)["PATH"], expected)
        XCTAssertEqual(LoginEnvironment.merge(current: current, captured: ["HOME": "/Users/sample"])["PATH"], expected)
        XCTAssertEqual(LoginEnvironment.merge(current: current, captured: ["PATH": ""])["PATH"], expected)
        XCTAssertEqual(LoginEnvironment.merge(current: [:], captured: nil)["PATH"], expected, "PATH が無ければ OS の既定に足す")
        XCTAssertEqual(
            LoginEnvironment.merge(current: ["PATH": "/usr/local/bin:/usr/bin"], captured: nil)["PATH"],
            "/opt/homebrew/bin:/usr/local/bin:/usr/bin", "すでにある場所は重ねない"
        )
    }

    /// Homebrew の git を使うのに、ログインシェルの PATH に Homebrew が無い Mac でも、同じフォルダの git-lfs が見つかること。
    func testAddingGitDirectoryAppendsOnlyWhenMissing() {
        let environment = ["PATH": "/usr/bin:/bin", "HOME": "/Users/sample"]
        let added = LoginEnvironment.addingDirectory(ofGit: "/opt/homebrew/bin/git", to: environment)
        XCTAssertEqual(added["PATH"], "/usr/bin:/bin:/opt/homebrew/bin", "末尾に足し、利用者の優先順を変えない")
        XCTAssertEqual(added["HOME"], "/Users/sample")
        XCTAssertEqual(LoginEnvironment.addingDirectory(ofGit: "/usr/bin/git", to: environment), environment, "既にあれば変えない")
        XCTAssertEqual(
            LoginEnvironment.addingDirectory(ofGit: "/opt/homebrew/bin/git", to: ["PATH": "/opt/homebrew/bin:/usr/bin"])["PATH"],
            "/opt/homebrew/bin:/usr/bin"
        )
        XCTAssertEqual(
            LoginEnvironment.addingDirectory(ofGit: "/usr/local/bin/git", to: [:])["PATH"],
            LoginEnvironment.systemPath + ":/usr/local/bin", "PATH が無ければ OS の既定に足す"
        )
        XCTAssertEqual(LoginEnvironment.addingDirectory(ofGit: "git", to: environment), environment, "相対の指定では足さない")
    }

    /// 実際の git で: PATH に無いフォルダの拡張コマンドは見つからず、git のフォルダとして足すと見つかる。
    func testAddedGitDirectoryLetsGitFindExtensionCommands() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        // 本物の git を、拡張コマンドと同じ一時フォルダに置いたことにする（シンボリックリンク）。
        let bin = sandbox.path("brew-bin")
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: bin + "/git", withDestinationPath: sandbox.runner.gitPath)
        let script = bin + "/git-terrapin-probe"
        try "#!/bin/sh\necho probe-ok\n".write(toFile: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)

        var environment = sandbox.runner.baseEnvironment
        environment["PATH"] = "/usr/bin:/bin"
        var foundWithoutFix = false
        do {
            try await GitRunner(gitPath: bin + "/git", environment: environment).run(["terrapin-probe"], in: sandbox.base.path)
            foundWithoutFix = true
        } catch let error as GitError {
            XCTAssertNotEqual(error.kind, .launchFailed, error.stderr)
        }
        // この git が自分の置き場所を自分で探す作りなら、足す前後の差を確かめられない（製品の不具合ではない）。
        try XCTSkipIf(foundWithoutFix, "この git は PATH に無い自分の置き場所の拡張コマンドも見つける。足す前後の差を確かめられないので飛ばす")
        let fixed = LoginEnvironment.addingDirectory(ofGit: bin + "/git", to: environment)
        let result = try await GitRunner(gitPath: bin + "/git", environment: fixed).run(["terrapin-probe"], in: sandbox.base.path)
        XCTAssertEqual(String(decoding: result.stdout, as: UTF8.self), "probe-ok\n")
    }

    func testMergePrefersCurrentSSHAuthSock() {
        let captured = ["PATH": "/usr/bin", "SSH_AUTH_SOCK": "/captured.sock"]
        XCTAssertEqual(
            LoginEnvironment.merge(current: ["SSH_AUTH_SOCK": "/current.sock"], captured: captured)["SSH_AUTH_SOCK"],
            "/current.sock"
        )
        XCTAssertEqual(LoginEnvironment.merge(current: [:], captured: captured)["SSH_AUTH_SOCK"], "/captured.sock")
        XCTAssertEqual(
            LoginEnvironment.merge(current: ["SSH_AUTH_SOCK": ""], captured: captured)["SSH_AUTH_SOCK"], "/captured.sock"
        )
        XCTAssertNil(LoginEnvironment.merge(current: [:], captured: nil)["SSH_AUTH_SOCK"])
        XCTAssertNil(LoginEnvironment.merge(current: [:], captured: ["PATH": "/usr/bin"])["SSH_AUTH_SOCK"])
    }

    // MARK: - 実行

    func testCaptureWithSh() async throws {
        let captured = await LoginEnvironment.capture(
            shellPath: "/bin/sh", timeout: 30,
            environment: ["PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory(), "TERRAPIN_TEST_VALUE": "a=b\n2 行目"]
        )
        let environment = try XCTUnwrap(captured)
        XCTAssertEqual(environment["TERRAPIN_TEST_VALUE"], "a=b\n2 行目")
        XCTAssertFalse((environment["PATH"] ?? "").isEmpty)
    }

    func testCaptureReturnsNilWhenShellIsMissing() async {
        let missing = await LoginEnvironment.capture(shellPath: "/nonexistent/terrapin-shell", environment: [:])
        XCTAssertNil(missing)
        let unset = await LoginEnvironment.capture(shellPath: nil, environment: [:])
        XCTAssertNil(unset)
        let empty = await LoginEnvironment.capture(shellPath: "", environment: [:])
        XCTAssertNil(empty)
    }

    func testCaptureWithFakeShells() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func makeShell(_ name: String, _ body: String) throws -> String {
            let path = folder.appendingPathComponent(name).path
            XCTAssertTrue(FileManager.default.createFile(
                atPath: path, contents: Data(("#!/bin/sh\n" + body + "\n").utf8), attributes: [.posixPermissions: 0o755]
            ))
            return path
        }
        let environment = ["PATH": "/usr/bin:/bin", "TERRAPIN_TEST_VALUE": "値"]

        // 挨拶文を出してから命令を実行するシェル（引数は -l -i -c 命令）。
        let chatty = try makeShell("chatty", "echo 'ようこそ FAKE=1'; /bin/sh -c \"$4\"; echo 'またね'")
        let noisy = await LoginEnvironment.capture(shellPath: chatty, timeout: 30, environment: environment)
        XCTAssertEqual(noisy?["TERRAPIN_TEST_VALUE"], "値")
        XCTAssertNil(noisy?["ようこそ FAKE"])

        // 命令を実行せずに失敗するシェル。
        let failing = try makeShell("failing", "echo 'PATH=/wrong'; exit 1")
        let failed = await LoginEnvironment.capture(shellPath: failing, timeout: 30, environment: environment)
        XCTAssertNil(failed)

        // 応答しないシェル。時間切れで打ち切る。
        let hanging = try makeShell("hanging", "exec sleep 60")
        let started = Date()
        let timedOut = await LoginEnvironment.capture(shellPath: hanging, timeout: 0.5, environment: environment)
        XCTAssertNil(timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(started), 30)

        // 結果を出したあとも居座るシェル。終了を待たずに結果を返す。
        let lingering = try makeShell("lingering", "/bin/sh -c \"$4\"; exec sleep 60")
        let begun = Date()
        let lingered = await LoginEnvironment.capture(shellPath: lingering, timeout: 30, environment: environment)
        XCTAssertEqual(lingered?["TERRAPIN_TEST_VALUE"], "値")
        XCTAssertLessThan(Date().timeIntervalSince(begun), 25)
    }
}
