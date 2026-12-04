import XCTest
@testable import TerrapinCore

// MARK: - 環境変数の組み立て

final class AskPassRunnerEnvironmentTests: XCTestCase {
    private let base = ["PATH": "/usr/bin", "HOME": "/Users/sample"]

    func testWithoutAskPassNetworkCommandsStillFailWithoutPrompt() {
        let runner = GitRunner(gitPath: "/usr/bin/git", environment: base)
        for (arguments, interactive) in [(["push"], true), (["fetch", "--all"], false), (["status"], false)] {
            let env = runner.launchEnvironment(for: arguments, interactive: interactive)
            XCTAssertEqual(env["GIT_TERMINAL_PROMPT"], "0", "\(arguments)")
            XCTAssertNil(env["GIT_ASKPASS"])
            XCTAssertNil(env["SSH_ASKPASS"])
            XCTAssertEqual(env["PATH"], "/usr/bin")
        }
    }

    func testAskPassIsAddedOnlyForNetworkOrInteractive() {
        let script = "/Users/sample/Library/Application Support/Terrapin/askpass.sh"
        let runner = GitRunner(gitPath: "/opt/sample/bin/git", environment: base, askPassScriptPath: script)

        let network = runner.launchEnvironment(for: GitRunner.fullArguments(["fetch", "origin"], readOnly: false), interactive: false)
        XCTAssertEqual(network["GIT_ASKPASS"], script)
        XCTAssertEqual(network["SSH_ASKPASS"], script)
        XCTAssertEqual(network["SSH_ASKPASS_REQUIRE"], "force")
        XCTAssertEqual(network["GIT_TERMINAL_PROMPT"], "0")
        XCTAssertEqual(network[AskPassEnvironment.gitPathKey], "/opt/sample/bin/git")
        XCTAssertEqual(network["HOME"], "/Users/sample")

        let interactive = runner.launchEnvironment(for: ["credential", "fill"], interactive: true)
        XCTAssertEqual(interactive["GIT_ASKPASS"], script)

        let local = runner.launchEnvironment(for: ["status", "--porcelain=v2"], interactive: false)
        XCTAssertNil(local["GIT_ASKPASS"])
        XCTAssertNil(local["SSH_ASKPASS"])
        XCTAssertNil(local[AskPassEnvironment.gitPathKey])
        XCTAssertEqual(local["GIT_TERMINAL_PROMPT"], "0")
    }

    func testUsesNetwork() {
        let yes: [[String]] = [
            ["push", "origin", "main"], ["pull", "--rebase"], ["fetch", "--prune"], ["clone", "--progress", "--", "https://example.com/a.git", "/tmp/a"],
            ["ls-remote", "origin"], ["remote", "update"], ["remote", "show", "origin"], ["remote", "prune", "origin"],
            ["submodule", "update", "--init"], ["submodule", "add", "--", "https://example.com/b.git", "b"],
            ["lfs", "pull"], ["lfs", "fetch"], ["lfs", "push", "origin"], ["lfs", "locks", "--json"], ["lfs", "lock", "--", "a.psd"],
            ["-c", "protocol.file.allow=always", "submodule", "update"], ["-C", "/tmp/x", "fetch"], ["--no-optional-locks", "-c", "a=b", "fetch"],
        ]
        let no: [[String]] = [
            ["status"], ["commit", "-m", "x"], ["remote", "-v"], ["remote", "add", "origin", "https://example.com/a.git"],
            ["submodule", "status"], ["submodule", "sync"], ["lfs", "track"], ["lfs", "ls-files"], ["config", "--get", "remote.origin.url"],
            ["-c", "push"], [], ["--version"],
        ]
        for arguments in yes { XCTAssertTrue(GitRunner.usesNetwork(arguments), "\(arguments)") }
        for arguments in no { XCTAssertFalse(GitRunner.usesNetwork(arguments), "\(arguments)") }
    }
}

// MARK: - スクリプト

final class AskPassScriptTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        // 空白・引用符・$ を含むフォルダ。
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("terrapin-askpass \(UUID().uuidString)/Application Support/it's $HOME \"q\"")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder.deletingLastPathComponent().deletingLastPathComponent())
    }

    func testContentsQuoteThePath() {
        XCTAssertEqual(
            AskPassScript.contents(executablePath: "/Applications/Terrapin.app/Contents/MacOS/Terrapin"),
            "#!/bin/sh\n# Terrapin が起動のたびに書き出す askpass です。git / ssh の質問をアプリの入力欄へ渡します。\n"
                + "exec /Applications/Terrapin.app/Contents/MacOS/Terrapin --askpass \"$@\"\n"
        )
        XCTAssertTrue(
            AskPassScript.contents(executablePath: "/Applications/My Terrapin.app/it's/Terrapin")
                .contains("exec '/Applications/My Terrapin.app/it'\\''s/Terrapin' --askpass \"$@\"\n")
        )
    }

    /// 書き出したスクリプトが、空白・引用符入りのパスにある実行ファイルへ、質問文をそのまま渡すこと。
    func testInstalledScriptForwardsPromptToExecutable() throws {
        let executable = folder.appendingPathComponent("Fake Terrapin 'app'").path
        try writeExecutable(executable, """
        #!/bin/sh
        for argument in "$@"; do printf '[%s]' "$argument"; done
        printf '\\n'
        """)

        let scriptDirectory = folder.appendingPathComponent("Terrapin").path
        let script = try AskPassScript.install(executablePath: executable, directory: scriptDirectory)
        XCTAssertEqual(script, scriptDirectory + "/" + AskPassScript.fileName(forExecutablePath: executable))
        XCTAssertEqual(try permissions(script), 0o700)
        XCTAssertEqual(try permissions(scriptDirectory), 0o700)

        let output = try run(script, ["Password for 'https://alice@example.com': "])
        XCTAssertEqual(output, "[--askpass][Password for 'https://alice@example.com': ]\n")

        // もう一度書き出しても同じ場所・同じ中身。
        XCTAssertEqual(try AskPassScript.install(executablePath: executable, directory: scriptDirectory), script)
        // 中身が変わっていたら書き直し、権限も戻す。
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: URL(fileURLWithPath: script))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        XCTAssertEqual(try AskPassScript.install(executablePath: executable, directory: scriptDirectory), script)
        XCTAssertEqual(try String(contentsOfFile: script, encoding: .utf8), AskPassScript.contents(executablePath: executable))
        XCTAssertEqual(try permissions(script), 0o700)
        // 別の場所の実行ファイルは別のスクリプトになる。
        let other = try AskPassScript.install(executablePath: "/Applications/Other.app/Contents/MacOS/Other", directory: scriptDirectory)
        XCTAssertNotEqual(other, script)
        XCTAssertTrue(try String(contentsOfFile: other, encoding: .utf8).contains("exec /Applications/Other.app/Contents/MacOS/Other --askpass"))
        // 一時ファイルは残らない。
        XCTAssertEqual(
            Set(try FileManager.default.contentsOfDirectory(atPath: scriptDirectory)),
            [(script as NSString).lastPathComponent, (other as NSString).lastPathComponent]
        )
    }

    func testFileNameIsStablePerExecutable() {
        let name = AskPassScript.fileName(forExecutablePath: "/Applications/Terrapin.app/Contents/MacOS/Terrapin")
        XCTAssertEqual(name, AskPassScript.fileName(forExecutablePath: "/Applications/Terrapin.app/Contents/MacOS/Terrapin"))
        XCTAssertNotEqual(name, AskPassScript.fileName(forExecutablePath: "/Users/sample/Build/Terrapin.app/Contents/MacOS/Terrapin"))
        XCTAssertTrue(name.hasPrefix("askpass-") && name.hasSuffix(".sh"))
        XCTAssertFalse(name.contains(" "))
    }

    func testInstallRejectsEmptyPath() {
        XCTAssertThrowsError(try AskPassScript.install(executablePath: "", directory: folder.path)) { error in
            XCTAssertEqual(error as? AskPassScript.InstallError, .emptyExecutablePath)
        }
    }

    private func permissions(_ path: String) throws -> Int {
        let value = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)
        return value.intValue & 0o777
    }

    private func run(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return String(decoding: data, as: UTF8.self)
    }
}

func writeExecutable(_ path: String, _ text: String) throws {
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
}

// MARK: - git が askpass に質問を渡すこと

final class AskPassGitIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!

    override func setUpWithError() throws {
        sandbox = try GitSandbox()
    }

    override func tearDown() {
        sandbox.remove()
    }

    /// アプリ本体の代わりの実行ファイル。質問文を記録し、決まった答えを返す。`cancel` なら答えずに失敗する。
    private func installFakeAskPass(cancel: Bool = false) throws -> (script: String, log: String) {
        let folder = sandbox.path("Application Support/it's Terrapin")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let log = folder + "/prompts.log"
        let executable = folder + "/Fake App"
        try writeExecutable(executable, """
        #!/bin/sh
        [ "$1" = "--askpass" ] || exit 9
        printf '%s|%s\\n' "$2" "${\(AskPassEnvironment.gitPathKey):-none}" >> "$(dirname "$0")/prompts.log"
        \(cancel ? "exit 1" : "")
        case "$2" in
          Username*) echo sample-user ;;
          *) echo sample-token ;;
        esac
        """)
        let script = try AskPassScript.install(executablePath: executable, directory: folder + "/support")
        return (script, log)
    }

    private func credentialInput() -> Data {
        Data("protocol=https\nhost=example.com\npath=sample-shop/cart.git\n\n".utf8)
    }

    func testGitAsksThroughAskPassScript() async throws {
        let fake = try installFakeAskPass()
        let runner = GitRunner(gitPath: sandbox.runner.gitPath, environment: sandbox.runner.baseEnvironment, askPassScriptPath: fake.script)
        let result = try await runner.run(
            ["-c", "credential.helper=", "credential", "fill"], in: sandbox.base.path, standardInput: credentialInput(), interactive: true
        )
        let output = String(decoding: result.stdout, as: UTF8.self)
        XCTAssertTrue(output.contains("username=sample-user\n"), output)
        XCTAssertTrue(output.contains("password=sample-token\n"), output)

        let prompts = try String(contentsOfFile: fake.log, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(prompts, [
            "Username for 'https://example.com': |\(sandbox.runner.gitPath)",
            "Password for 'https://sample-user@example.com': |\(sandbox.runner.gitPath)",
        ])
        // アプリ側の分類がこの文面に当たること。
        XCTAssertEqual(AskPassPrompt.classify(String(prompts[0].split(separator: "|")[0])), .username(target: "https://example.com"))
        XCTAssertEqual(
            AskPassPrompt.classify(String(prompts[1].split(separator: "|")[0])), .password(target: "https://sample-user@example.com")
        )
    }

    func testCancelledAskPassFailsWithAuthenticationAdvice() async throws {
        let fake = try installFakeAskPass(cancel: true)
        let runner = GitRunner(gitPath: sandbox.runner.gitPath, environment: sandbox.runner.baseEnvironment, askPassScriptPath: fake.script)
        do {
            try await runner.run(
                ["-c", "credential.helper=", "credential", "fill"], in: sandbox.base.path, standardInput: credentialInput(), interactive: true
            )
            XCTFail("キャンセルしたのに成功した")
        } catch let error as GitError {
            XCTAssertEqual(error.kind, .authenticationFailed, error.stderr)
            XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: error.stderr), .https)
            XCTAssertNotNil(AuthenticationAdvice.text(for: error))
        }
        XCTAssertEqual(try String(contentsOfFile: fake.log, encoding: .utf8).split(separator: "\n").count, 1)
    }

    func testWithoutAskPassGitFailsWithoutWaiting() async throws {
        do {
            try await sandbox.runner.run(
                ["-c", "credential.helper=", "credential", "fill"], in: sandbox.base.path, standardInput: credentialInput(), interactive: true
            )
            XCTFail("askpass が無いのに成功した")
        } catch let error as GitError {
            XCTAssertTrue(error.stderr.contains("terminal prompts disabled"), error.stderr)
        }
    }

    func testCredentialHelperCheck() async throws {
        let repository = try await sandbox.makeRepository()
        let git = sandbox.runner.gitPath
        let environment = sandbox.runner.baseEnvironment
        XCTAssertFalse(try CredentialHelperCheck.isConfigured(gitPath: git, directory: repository.root, url: nil, environment: environment))
        XCTAssertFalse(try CredentialHelperCheck.isConfigured(
            gitPath: git, directory: repository.root, url: "https://sample-user@example.com", environment: environment
        ))

        try await sandbox.runner.run(["config", "credential.https://example.com.helper", "store"], in: repository.root)
        XCTAssertTrue(try CredentialHelperCheck.isConfigured(
            gitPath: git, directory: repository.root, url: "https://sample-user@example.com", environment: environment
        ))
        XCTAssertFalse(try CredentialHelperCheck.isConfigured(
            gitPath: git, directory: repository.root, url: "https://example.org", environment: environment
        ))

        try await sandbox.runner.run(["config", "credential.helper", "cache"], in: repository.root)
        XCTAssertTrue(try CredentialHelperCheck.isConfigured(gitPath: git, directory: repository.root, url: nil, environment: environment))
    }

    func testCredentialHelperCheckReportsBrokenConfig() throws {
        var environment = sandbox.runner.baseEnvironment
        let config = sandbox.path("broken.gitconfig")
        try Data("[credential\n".utf8).write(to: URL(fileURLWithPath: config))
        environment["GIT_CONFIG_GLOBAL"] = config
        XCTAssertThrowsError(try CredentialHelperCheck.isConfigured(
            gitPath: sandbox.runner.gitPath, directory: sandbox.base.path, url: nil, environment: environment
        )) { error in
            XCTAssertNotNil(error as? CredentialHelperCheck.CheckFailed)
        }
    }
}

// MARK: - 入力欄の中身

final class AskPassDialogTests: XCTestCase {
    func testModeFromEnvironment() {
        XCTAssertEqual(AskPassMode(environment: [:]), .input)
        XCTAssertEqual(AskPassMode(environment: ["SSH_ASKPASS_PROMPT": "confirm"]), .confirm)
        XCTAssertEqual(AskPassMode(environment: ["SSH_ASKPASS_PROMPT": "none"]), .notify)
        XCTAssertEqual(AskPassMode(environment: ["SSH_ASKPASS_PROMPT": "other"]), .input)
    }

    func testUsernameIsNotHiddenAndShowsHintOnlyWhenHelperMissing() {
        let missing = AskPassDialog.make(prompt: "Username for 'https://example.com': ", mode: .input, credentialHelperConfigured: false)
        XCTAssertEqual(missing.style, .textField)
        XCTAssertEqual(missing.helperHint, AskPassDialog.helperHintText)
        XCTAssertTrue(missing.message.contains("https://example.com"))

        XCTAssertNil(AskPassDialog.make(prompt: "Username for 'https://example.com': ", mode: .input, credentialHelperConfigured: true).helperHint)
        XCTAssertNil(AskPassDialog.make(prompt: "Username for 'https://example.com': ", mode: .input, credentialHelperConfigured: nil).helperHint)
    }

    func testPasswordAndPassphraseAreHidden() {
        let password = AskPassDialog.make(prompt: "Password for 'https://alice@example.com': ", mode: .input, credentialHelperConfigured: false)
        XCTAssertEqual(password.style, .secureField)
        XCTAssertNotNil(password.helperHint)

        let ssh = AskPassDialog.make(prompt: "alice@example.com's password: ", mode: .input, credentialHelperConfigured: false)
        XCTAssertEqual(ssh.style, .secureField)
        XCTAssertNil(ssh.helperHint)   // ssh のパスワードは credential.helper では保存されない

        let passphrase = AskPassDialog.make(
            prompt: "Enter passphrase for key '/Users/sample/.ssh/id_ed25519': ", mode: .input, credentialHelperConfigured: false
        )
        XCTAssertEqual(passphrase.style, .secureField)
        XCTAssertNil(passphrase.helperHint)
        XCTAssertTrue(passphrase.message.contains("/Users/sample/.ssh/id_ed25519"))

        XCTAssertEqual(AskPassDialog.make(prompt: "Enter PIN for 'PIV_II': ", mode: .input, credentialHelperConfigured: nil).style, .secureField)
    }

    func testHostKeyConfirmationShowsFingerprintAndAnswersYes() {
        let prompt = """
        The authenticity of host 'example.com (192.0.2.10)' can't be established.
        ED25519 key fingerprint is SHA256:abcDEF123+/xyz.
        Are you sure you want to continue connecting (yes/no/[fingerprint])?
        """
        let dialog = AskPassDialog.make(prompt: prompt, mode: .input, credentialHelperConfigured: false)
        XCTAssertEqual(dialog.style, .confirmation)
        XCTAssertEqual(dialog.fingerprint, "SHA256:abcDEF123+/xyz")
        XCTAssertEqual(dialog.okTitle, "信頼する")
        XCTAssertEqual(dialog.cancelTitle, "やめる")
        XCTAssertEqual(dialog.answer(accepted: true, text: ""), "yes")
        XCTAssertNil(dialog.answer(accepted: false, text: ""))
    }

    func testSSHConfirmAndNotifyModes() {
        let confirm = AskPassDialog.make(prompt: "Allow use of key /Users/sample/.ssh/id_ed25519?", mode: .confirm, credentialHelperConfigured: nil)
        XCTAssertEqual(confirm.style, .confirmation)
        XCTAssertEqual(confirm.answer(accepted: true, text: "ignored"), "yes")

        let notice = AskPassDialog.make(prompt: "Confirm user presence for key ED25519-SK", mode: .notify, credentialHelperConfigured: nil)
        XCTAssertEqual(notice.style, .notice)
        XCTAssertNil(notice.answer(accepted: true, text: ""))
    }

    func testAnswer() {
        let dialog = AskPassDialog.make(prompt: "Password for 'https://alice@example.com': ", mode: .input, credentialHelperConfigured: true)
        XCTAssertEqual(dialog.answer(accepted: true, text: "sample token"), "sample token")
        XCTAssertEqual(dialog.answer(accepted: true, text: ""), "")
        XCTAssertNil(dialog.answer(accepted: false, text: "sample"))
        XCTAssertNil(dialog.answer(accepted: true, text: "a\nb"))
    }

    func testURLPasswordsAreRedacted() {
        XCTAssertEqual(
            AskPassPrompt.redactingURLPasswords("Password for 'https://alice:hunter2@example.com/sample.git': "),
            "Password for 'https://alice:****@example.com/sample.git': "
        )
        XCTAssertEqual(AskPassPrompt.redactingURLPasswords("Username for 'https://example.com:8443': "), "Username for 'https://example.com:8443': ")
        XCTAssertEqual(AskPassPrompt.redactingURLPasswords("https://alice@example.com"), "https://alice@example.com")
        XCTAssertEqual(AskPassPrompt.redactingURLPasswords("a ssh://bob:pw@example.com b http://c:d@example.org"), "a ssh://bob:****@example.com b http://c:****@example.org")

        let dialog = AskPassDialog.make(prompt: "Password for 'https://alice:hunter2@example.com': ", mode: .input, credentialHelperConfigured: true)
        XCTAssertFalse(dialog.message.contains("hunter2"))
        XCTAssertFalse(AskPassDialog.make(prompt: "x https://a:hunter2@example.com", mode: .input, credentialHelperConfigured: nil).message.contains("hunter2"))
    }

    func testURLOfPrompt() {
        XCTAssertEqual(AskPassPrompt.classify("Password for 'https://alice@example.com': ").url, "https://alice@example.com")
        XCTAssertNil(AskPassPrompt.classify("alice@example.com's password: ").url)
    }
}

// MARK: - 認証に失敗したときの案内

final class AuthenticationAdviceTests: XCTestCase {
    func testKinds() {
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: "git@example.com: Permission denied (publickey).\nfatal: Could not read from remote repository."), .sshKey)
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: "Host key verification failed.\nfatal: Could not read from remote repository."), .sshHostKeyUnknown)
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: "remote: Invalid username or password.\nfatal: Authentication failed for 'https://example.com/a.git/'"), .https)
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: "fatal: could not read Username for 'https://example.com': terminal prompts disabled"), .https)
        XCTAssertNil(AuthenticationAdvice.kind(forStandardError: "fatal: repository 'https://example.com/a.git/' not found"))
        XCTAssertNil(AuthenticationAdvice.kind(forStandardError: "error: failed to push some refs"))
    }

    // ssh の文面は OpenSSH（openssh-portable V_9_9_P2）のソースの書式どおりに組み立てた例。

    private static let couldNotRead = "\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.\n"

    func testSSHKeyNotRegistered() {
        // sshconnect2.c userauth: "%s@%s: Permission denied (%s)."
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: "git@git.example.com: Permission denied (publickey)." + Self.couldNotRead), .sshKey)
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: "git@git.example.com: Permission denied (publickey,keyboard-interactive)." + Self.couldNotRead), .sshKey)
    }

    func testSSHPasswordRejected() {
        // sshconnect2.c userauth_passwd: 2 回目以降の入力の前に "Permission denied, please try again."
        let stderr = "Permission denied, please try again.\nPermission denied, please try again.\n"
            + "test-user@git.example.com: Permission denied (publickey,password)." + Self.couldNotRead
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: stderr), .sshPassword)
    }

    func testSSHHostKeyUnknown() {
        // 確認で信頼しなかった: sshconnect2.c verify_host_key_callback の "Host key verification failed."
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: "Host key verification failed." + Self.couldNotRead), .sshHostKeyUnknown)
        // StrictHostKeyChecking=yes: sshconnect.c check_host_key の "No %s host key is known for %.200s and you have requested strict checking."
        let strict = "No ED25519 host key is known for git.example.com and you have requested strict checking.\nHost key verification failed." + Self.couldNotRead
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: strict), .sshHostKeyUnknown)
    }

    func testSSHHostKeyChanged() {
        // sshconnect.c warn_changed_key と check_host_key の続きの行。
        let stderr = """
            @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
            @    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
            @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
            IT IS POSSIBLE THAT SOMEONE IS DOING SOMETHING NASTY!
            Someone could be eavesdropping on you right now (man-in-the-middle attack)!
            It is also possible that a host key has just been changed.
            The fingerprint for the ED25519 key sent by the remote host is
            SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA.
            Please contact your system administrator.
            Add correct host key in /Users/test-user/.ssh/known_hosts to get rid of this message.
            Offending ED25519 key in /Users/test-user/.ssh/known_hosts:3
            Host key for git.example.com has changed and you have requested strict checking.
            Host key verification failed.
            """ + Self.couldNotRead
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: stderr), .sshHostKeyChanged)
        // 警告の枠が無くても、strict checking の行で分かる。
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: "Host key for git.example.com has changed and you have requested strict checking.\nHost key verification failed."), .sshHostKeyChanged)
    }

    func testSSHHostNotReachable() {
        // ssh.c resolve_host: "%s: Could not resolve hostname %.100s: %s"（理由は getaddrinfo の文。macOS の例）
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: "ssh: Could not resolve hostname git.example.invalid: nodename nor servname provided, or not known" + Self.couldNotRead), .sshHostNotFound)
        // sshconnect.c ssh_connect_direct: "ssh: connect to host %s port %s: %s"（理由は strerror の文）
        for reason in ["Connection refused", "Operation timed out", "Connection timed out", "No route to host", "Network is unreachable"] {
            XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: "ssh: connect to host git.example.com port 22: \(reason)" + Self.couldNotRead), .sshUnreachable, reason)
        }
    }

    func testSSHAskPassUnavailable() {
        // readpass.c ssh_askpass: fatal_f("exec(%s): %s") は関数名を前に付ける。そのあと鍵が使えず断られる。
        let stderr = "ssh_askpass: exec(/Applications/Terrapin.app/Contents/MacOS/terrapin-askpass): No such file or directory\n"
            + "git@git.example.com: Permission denied (publickey)." + Self.couldNotRead
        XCTAssertEqual(AuthenticationAdvice.kind(forStandardError: stderr), .sshAskPassUnavailable)
    }

    func testUnrecognizedFailuresKeepNoAdvice() {
        // 相手が接続を切った（原因は分からない）。
        XCTAssertNil(AuthenticationAdvice.kind(forStandardError: "kex_exchange_identification: Connection closed by remote host\nConnection closed by 192.0.2.10 port 22" + Self.couldNotRead))
        // ssh は通ったが、リポジトリが無い。
        XCTAssertNil(AuthenticationAdvice.kind(forStandardError: "fatal: 'sample-shop.git' does not appear to be a git repository" + Self.couldNotRead))
        // HTTPS の名前の引けない失敗（curl の文面）は ssh のものと取り違えない。
        XCTAssertNil(AuthenticationAdvice.kind(forStandardError: "fatal: unable to access 'https://git.example.invalid/sample-shop.git/': Could not resolve host: git.example.invalid"))
        XCTAssertNil(AuthenticationAdvice.text(for: GitError(arguments: ["fetch"], exitCode: 128, stderr: "fatal: couldn't find remote ref feature/payment")))
    }

    func testTextIsShort() {
        let kinds: [AuthenticationAdvice.Kind] = [
            .sshKey, .sshPassword, .sshHostKeyUnknown, .sshHostKeyChanged,
            .sshHostNotFound, .sshUnreachable, .sshAskPassUnavailable, .https,
        ]
        for kind in kinds {
            let text = AuthenticationAdvice.text(for: kind)
            XCTAssertFalse(text.isEmpty)
            XCTAssertFalse(text.contains("\n"))
        }
        // 原因ごとに別の文を出す。
        XCTAssertEqual(Set(kinds.map { AuthenticationAdvice.text(for: $0) }).count, kinds.count)
        XCTAssertTrue(AuthenticationAdvice.text(for: .https).contains("credential.helper"))
        XCTAssertNil(AuthenticationAdvice.text(for: CancellationError()))
        XCTAssertNotNil(AuthenticationAdvice.text(for: GitError(arguments: ["push"], exitCode: 128, stderr: "Permission denied (publickey).")))
    }

    func testGitErrorDoesNotKeepPasswordsFromURLs() {
        let error = GitError(
            arguments: ["clone", "https://sample-user:sample-pass-123@git.example.invalid/sample-shop.git", "sample-shop"],
            exitCode: 128,
            stderr: "fatal: unable to access 'https://sample-user:sample-pass-123@git.example.invalid/sample-shop.git/'"
        )
        XCTAssertFalse(String(describing: error).contains("sample-pass-123"))
        XCTAssertEqual(error.arguments[1], "https://sample-user:****@git.example.invalid/sample-shop.git")
        XCTAssertTrue(error.stderr.contains("sample-user:****@"))
    }
}
