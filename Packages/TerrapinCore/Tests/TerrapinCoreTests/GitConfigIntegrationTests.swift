import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 一時リポジトリで確かめる設定・ひな形・bugtraq・フックのテスト。
/// 利用者の本物の設定は読み書きしない（global は一時ファイルに向ける）。名前はすべて架空。
final class GitConfigIntegrationTests: XCTestCase {
    private var base = ""
    private var root = ""
    private var globalFile = ""
    private var runner: GitRunner!
    private var service: GitConfigService!

    override func setUp() async throws {
        guard let git = GitBinaryLocator().locate() ?? ["/usr/bin/git", "/bin/git"].first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("git が見つからない")
        }
        let baseURL = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-config-test-\(UUID().uuidString)")
        let repo = baseURL.appendingPathComponent("サンプル 店舗")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        base = PathKey.normalize(baseURL)
        root = PathKey.normalize(repo)
        globalFile = (base as NSString).appendingPathComponent("global-gitconfig")

        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = globalFile
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_AUTHOR_NAME"] = "Test User"
        environment["GIT_AUTHOR_EMAIL"] = "test@example.invalid"
        environment["GIT_COMMITTER_NAME"] = "Test User"
        environment["GIT_COMMITTER_EMAIL"] = "test@example.invalid"
        runner = GitRunner(gitPath: git, environment: environment)
        service = GitConfigService(runner: runner)
        try await runner.run(["init", "-b", "main"], in: root)
    }

    override func tearDown() async throws {
        if !base.isEmpty { try? FileManager.default.removeItem(atPath: base) }
    }

    private func write(_ relativePath: String, _ text: String) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    // MARK: 設定の読み書き

    func testSetGetUnsetAcrossScopes() async throws {
        let none = try await service.value("user.name", in: root)
        XCTAssertNil(none)

        try await service.set("user.name", "Global User", target: .global, in: root)
        var effective = try await service.value("user.name", in: root)
        XCTAssertEqual(effective, "Global User")

        try await service.set("user.name", "Local User", target: .local, in: root)
        effective = try await service.value("user.name", in: root)
        let global = try await service.value("user.name", target: .global, in: root)
        let local = try await service.value("user.name", target: .local, in: root)
        XCTAssertEqual(effective, "Local User")
        XCTAssertEqual(global, "Global User")
        XCTAssertEqual(local, "Local User")

        // global への書き込みは一時ファイルに入っている。
        let globalText = try String(contentsOfFile: globalFile, encoding: .utf8)
        XCTAssertTrue(globalText.contains("Global User"))

        let removedLocal = try await service.unset("user.name", target: .local, in: root)
        let removedAgain = try await service.unset("user.name", target: .local, in: root)
        XCTAssertTrue(removedLocal)
        XCTAssertFalse(removedAgain)
        effective = try await service.value("user.name", in: root)
        XCTAssertEqual(effective, "Global User")
    }

    func testInvalidKeyThrowsInsteadOfBeingTreatedAsMissing() async throws {
        do {
            _ = try await service.value("nosection", in: root)
            XCTFail("投げられるはず")
        } catch let error as GitError {
            XCTAssertEqual(error.exitCode, 1)
        }
        do {
            _ = try await service.value("--global", in: root)
            XCTFail("投げられるはず")
        } catch {
            XCTAssertEqual(error as? GitConfigError, .invalidKey("--global"))
        }
    }

    func testMultipleValuesAndAwkwardValues() async throws {
        try await service.add("remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*", target: .local, in: root)
        try await service.add("remote.origin.fetch", "+refs/tags/*:refs/tags/*", target: .local, in: root)
        let all = try await service.allValues("remote.origin.fetch", in: root)
        let last = try await service.value("remote.origin.fetch", in: root)
        XCTAssertEqual(all, ["+refs/heads/*:refs/remotes/origin/*", "+refs/tags/*:refs/tags/*"])
        XCTAssertEqual(last, "+refs/tags/*:refs/tags/*")
        let missing = try await service.allValues("remote.origin.nothing", in: root)
        XCTAssertEqual(missing, [])

        let tricky = "1行目 = a=b\n2行目\t\"引用\" 日本語 #hash ;semi"
        try await service.set("alias.sample", tricky, target: .local, in: root)
        let readBack = try await service.value("alias.sample", target: .local, in: root)
        XCTAssertEqual(readBack, tricky)

        // 値が複数あるキーを set すると git が失敗する（黙って書き換えない）。
        do {
            try await service.set("remote.origin.fetch", "x", target: .local, in: root)
            XCTFail("投げられるはず")
        } catch is GitError {}
        let removedAll = try await service.unset("remote.origin.fetch", target: .local, in: root)
        XCTAssertTrue(removedAll)
        let afterUnset = try await service.allValues("remote.origin.fetch", in: root)
        XCTAssertEqual(afterUnset, [])
    }

    func testBoolFollowsGitInterpretation() async throws {
        try await service.set("core.ignorecase", "yes", target: .local, in: root)
        try await service.set("commit.gpgsign", "off", target: .local, in: root)
        try await service.set("user.useconfigonly", "maybe", target: .local, in: root)
        let yes = try await service.bool("core.ignorecase", in: root)
        let off = try await service.bool("commit.gpgsign", target: .local, in: root)
        let missing = try await service.bool("pull.ff", in: root)
        XCTAssertEqual(yes, true)
        XCTAssertEqual(off, false)
        XCTAssertNil(missing)
        do {
            _ = try await service.bool("user.useconfigonly", in: root)
            XCTFail("真偽値として読めない値は投げる")
        } catch is GitError {}
    }

    func testListAllReportsScopeAndOrigin() async throws {
        try await service.set("user.name", "Global User", target: .global, in: root)
        try await service.set("sample.multi", "a=b\nc", target: .local, in: root)
        let entries = try await service.listAll(in: root)

        let global = try XCTUnwrap(entries.last { $0.key == "user.name" })
        XCTAssertEqual(global.scope, .global)
        XCTAssertEqual(global.origin, .file(globalFile))
        XCTAssertEqual(global.value, "Global User")

        let local = try XCTUnwrap(entries.last { $0.key == "sample.multi" })
        XCTAssertEqual(local.scope, .local)
        XCTAssertEqual(local.value, "a=b\nc")
        guard case .file(let path) = local.origin else { return XCTFail("出所がファイルでない") }
        XCTAssertTrue(path.hasSuffix(".git/config"), path)   // 作業フォルダからの相対で出ることがある
    }

    func testCommonSettingsRoundTripAndUnset() async throws {
        let settings = GitCommonSettings(
            userName: "Test User", userEmail: "test@example.invalid", autoCRLF: .input, ignoreCase: false,
            pullRebase: .merges, initDefaultBranch: "main", commitGPGSign: true, signingKey: "ABCD1234",
            gpgFormat: .ssh, commitTemplate: "~/.gitmessage", diffTool: "opendiff", mergeTool: "opendiff",
            credentialHelpers: ["osxkeychain", "cache --timeout=60"]
        )
        try await service.apply(settings, target: .global, in: root)
        let loaded = try await service.commonSettings(target: .global, in: root)
        XCTAssertEqual(loaded, settings)

        // local には何も無い。effective は global と同じ。
        // local には、こちらで書いたものは何も無い。ただし大文字小文字を区別しないファイルシステム（macOS の標準）では、
        // git init がリポジトリの設定に core.ignorecase を書き込むので、その値だけは環境によって入っている。
        let local = try await service.commonSettings(target: .local, in: root)
        var expectedLocal = GitCommonSettings()
        expectedLocal.ignoreCase = local.ignoreCase
        XCTAssertEqual(local, expectedLocal)
        // effective は global と同じ。local に値がある項目は local が優先される。
        let effective = try await service.commonSettings(in: root)
        var expectedEffective = settings
        if let localIgnoreCase = local.ignoreCase { expectedEffective.ignoreCase = localIgnoreCase }
        XCTAssertEqual(effective, expectedEffective)

        var changed = loaded
        changed.autoCRLF = .enabled
        changed.pullRebase = .enabled
        changed.userEmail = nil
        changed.gpgFormat = nil
        changed.credentialHelpers = ["store"]
        try await service.apply(changed, target: .global, in: root)
        let reloaded = try await service.commonSettings(target: .global, in: root)
        XCTAssertEqual(reloaded, changed)
        XCTAssertNil(reloaded.userEmail)
    }

    func testSettingsWithAlternateSpellings() async throws {
        try await service.set("core.autocrlf", "yes", target: .local, in: root)
        try await service.set("pull.rebase", "preserve", target: .local, in: root)
        try await service.set("gpg.format", "custom", target: .local, in: root)
        let settings = try await service.commonSettings(target: .local, in: root)
        XCTAssertEqual(settings.autoCRLF, .enabled)
        XCTAssertEqual(settings.pullRebase, .other("preserve"))
        XCTAssertEqual(settings.gpgFormat, .other("custom"))
    }

    func testGitVersion() async throws {
        let version = try await service.gitVersion(in: root)
        XCTAssertGreaterThanOrEqual(version.major, 2)
        XCTAssertTrue(version.isSupported, "テストに使う git が \(version) で古い")
    }

    // MARK: ひな形

    func testCommitTemplate() async throws {
        let none = try await CommitTemplate.read(using: service, repositoryRoot: root, homeDirectory: base)
        XCTAssertNil(none)

        // 相対パスはリポジトリの最上位から。
        try write("docs/コミット ひな形.txt", "題名\n\n# 本文を書く\n")
        try await service.set("commit.template", "docs/コミット ひな形.txt", target: .local, in: root)
        let relative = try await CommitTemplate.read(using: service, repositoryRoot: root, homeDirectory: base)
        XCTAssertEqual(relative, "題名\n\n# 本文を書く\n")

        // ホーム（テストでは一時フォルダ）の `~` 展開。
        try Data("home template\n".utf8).write(to: URL(fileURLWithPath: (base as NSString).appendingPathComponent("msg.txt")))
        try await service.set("commit.template", "~/msg.txt", target: .local, in: root)
        let tilde = try await CommitTemplate.read(using: service, repositoryRoot: root, homeDirectory: base)
        XCTAssertEqual(tilde, "home template\n")

        // 設定はあるがファイルが無い → nil。
        try await service.set("commit.template", "nothing-here.txt", target: .local, in: root)
        let missingFile = try await CommitTemplate.read(using: service, repositoryRoot: root, homeDirectory: base)
        XCTAssertNil(missingFile)

        // UTF-8 でないファイルは設定の誤りとして投げる。
        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: URL(fileURLWithPath: root).appendingPathComponent("bad.txt"))
        try await service.set("commit.template", "bad.txt", target: .local, in: root)
        do {
            _ = try await CommitTemplate.read(using: service, repositoryRoot: root, homeDirectory: base)
            XCTFail("投げられるはず")
        } catch GitConfigError.templateUnreadable {}
    }

    // MARK: bugtraq

    func testBugtraqFromTgitconfigOnly() async throws {
        try write(".tgitconfig", """
        [bugtraq]
            url = https://tracker.example.invalid/sample-shop/%BUGID%
            message = Issue: %BUGID%
            label = 課題番号
            number = true
            warnifnoissue = true
        """)
        let config = try await service.bugtraqConfig(repositoryRoot: root)
        XCTAssertEqual(config.url, "https://tracker.example.invalid/sample-shop/%BUGID%")
        XCTAssertEqual(config.message, "Issue: %BUGID%")
        XCTAssertEqual(config.label, "課題番号")
        XCTAssertTrue(config.warnIfNoIssue)
        XCTAssertTrue(config.append)

        let found = try config.detectIssues(in: "修正\n\nIssue: 42")
        XCTAssertEqual(found.map(\.id), ["42"])
        XCTAssertEqual(found.first?.url?.absoluteString, "https://tracker.example.invalid/sample-shop/42")
    }

    func testBugtraqGitConfigWinsOverTgitconfig() async throws {
        try write(".tgitconfig", "[bugtraq]\n\turl = https://file.example.invalid/%BUGID%\n\tmessage = Issue: %BUGID%\n\tappend = true\n")
        try await service.set("bugtraq.url", "https://git.example.invalid/%BUGID%", target: .local, in: root)
        try await service.set("bugtraq.append", "false", target: .local, in: root)
        try await service.set("bugtraq.logregex", "#(\\d+)", target: .local, in: root)
        let config = try await service.bugtraqConfig(repositoryRoot: root)
        XCTAssertEqual(config.url, "https://git.example.invalid/%BUGID%")
        XCTAssertEqual(config.message, "Issue: %BUGID%")
        XCTAssertFalse(config.append)
        XCTAssertEqual(config.logRegex, "#(\\d+)")
    }

    func testBugtraqWithoutAnyConfigIsDisabled() async throws {
        let config = try await service.bugtraqConfig(repositoryRoot: root)
        XCTAssertEqual(config, BugtraqConfig())
        XCTAssertFalse(config.isEnabled)
    }

    func testBrokenTgitconfigIsReported() async throws {
        try write(".tgitconfig", "[bugtraq\n  url = x\n")
        do {
            _ = try await service.bugtraqConfig(repositoryRoot: root)
            XCTFail("設定ファイルの誤りは投げる")
        } catch is GitError {}
    }

    // MARK: フックの実行

    private let shell = "/bin/sh"

    private func shellHook(
        _ script: String, kind: ClientHookKind = .preCommit, waits: Bool = true, aborts: Bool = false, enabled: Bool = true
    ) -> ClientHook {
        // `sh -c スクリプト hook` の後ろに「ファイル一覧・メッセージ・作業フォルダ」が $1 $2 $3 として付く。
        ClientHook(
            kind: kind, repositoryPath: base, executable: shell, arguments: ["-c", script, "hook"],
            waitsForCompletion: waits, abortsOnFailure: aborts, isEnabled: enabled
        )
    }

    func testHookReceivesFilesMessageAndWorkingDirectory() async throws {
        let hook = shellHook(#"printf '%s\n' "$3"; cat "$1"; echo ---; cat "$2""#)
        let result = try await ClientHookRunner().run(
            kind: .preCommit, repositoryPath: root, hooks: [hook],
            files: ["Sources/カート.swift", "docs/a b.md"], message: "メッセージ\n本文", workingDirectory: root
        )
        XCTAssertEqual(result.outcomes.count, 1)
        XCTAssertEqual(result.outcomes[0].result, .finished(exitCode: 0))
        XCTAssertEqual(result.outcomes[0].stdout, "\(root)\nSources/カート.swift\ndocs/a b.md\n---\nメッセージ\n本文")
        XCTAssertFalse(result.shouldAbortOperation)
    }

    func testHookRunsInWorkingDirectoryWithoutMessage() async throws {
        let hook = shellHook(#"pwd; echo "[$2]""#)
        let result = try await ClientHookRunner().run(
            kind: .preCommit, repositoryPath: root, hooks: [hook], files: [], message: nil, workingDirectory: root
        )
        let lines = result.outcomes[0].stdout.split(separator: "\n").map(String.init)
        XCTAssertEqual(PathKey.normalize(path: lines[0]), root)
        XCTAssertEqual(lines[1], "[]")
    }

    func testFailureStopsOperationOnlyWhenConfigured() async throws {
        let failing = shellHook(#"echo oops >&2; exit 3"#, aborts: true)
        let never = shellHook("echo should-not-run")
        let stopped = try await ClientHookRunner().run(
            kind: .preCommit, repositoryPath: root, hooks: [failing, never], files: [], message: nil, workingDirectory: root
        )
        XCTAssertEqual(stopped.outcomes.count, 1)
        XCTAssertEqual(stopped.outcomes[0].result, .finished(exitCode: 3))
        XCTAssertEqual(stopped.outcomes[0].stderr, "oops\n")
        XCTAssertTrue(stopped.shouldAbortOperation)
        XCTAssertEqual(stopped.abortingOutcome?.hook, failing)

        let tolerated = shellHook("exit 1", aborts: false)
        let continued = try await ClientHookRunner().run(
            kind: .preCommit, repositoryPath: root, hooks: [tolerated, never], files: [], message: nil, workingDirectory: root
        )
        XCTAssertEqual(continued.outcomes.count, 2)
        XCTAssertTrue(continued.outcomes[0].failed)
        XCTAssertFalse(continued.shouldAbortOperation)
        XCTAssertEqual(continued.outcomes[1].stdout, "should-not-run\n")
    }

    func testOnlyMatchingEnabledHooksRun() async throws {
        let hooks = [
            shellHook("echo pre"),
            shellHook("echo post", kind: .postCommit),
            shellHook("echo disabled", enabled: false),
            ClientHook(kind: .preCommit, repositoryPath: base + "-elsewhere", executable: shell, arguments: ["-c", "echo other"]),
        ]
        let result = try await ClientHookRunner().run(
            kind: .preCommit, repositoryPath: root, hooks: hooks, files: [], message: nil, workingDirectory: root
        )
        XCTAssertEqual(result.outcomes.map(\.stdout), ["pre\n"])
        let none = try await ClientHookRunner().run(
            kind: .prePush, repositoryPath: root, hooks: hooks, files: [], message: nil, workingDirectory: root
        )
        XCTAssertEqual(none.outcomes, [])
    }

    func testHookDoesNotInterpretArgumentsThroughShell() async throws {
        let marker = (base as NSString).appendingPathComponent("injected")
        let hook = ClientHook(
            kind: .preCommit, repositoryPath: base, executable: "/bin/echo",
            arguments: ["a; touch \(marker)", "$(touch \(marker))", "`touch \(marker)`"]
        )
        let result = try await ClientHookRunner().run(
            kind: .preCommit, repositoryPath: root, hooks: [hook], files: [], message: nil, workingDirectory: root
        )
        XCTAssertTrue(result.outcomes[0].stdout.hasPrefix("a; touch \(marker) $(touch \(marker)) `touch \(marker)` "))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
    }

    func testLaunchFailuresAreReported() async throws {
        let relative = ClientHook(kind: .preCommit, repositoryPath: base, executable: "scripts/check.sh", abortsOnFailure: true)
        let missing = ClientHook(kind: .preCommit, repositoryPath: base, executable: "/nonexistent/terrapin-hook")
        let result = try await ClientHookRunner().run(
            kind: .preCommit, repositoryPath: root, hooks: [missing, relative], files: [], message: nil, workingDirectory: root
        )
        XCTAssertEqual(result.outcomes.count, 2)
        for outcome in result.outcomes {
            guard case .launchFailed = outcome.result else { return XCTFail("起動失敗のはず: \(outcome.result)") }
            XCTAssertTrue(outcome.failed)
        }
        XCTAssertEqual(result.abortingOutcome?.hook, relative)
    }

    func testNonWaitingHookReturnsAtOnceAndKeepsTemporaryFilesUntilItEnds() async throws {
        let marker = (base as NSString).appendingPathComponent("copied.txt")
        let script = "sleep 0.5; cp \"$1\" \"\(marker)\"; echo \"$1\" > \"\(marker).path\""
        let hook = shellHook(script, waits: false, aborts: true)
        let started = Date()
        let result = try await ClientHookRunner().run(
            kind: .preCommit, repositoryPath: root, hooks: [hook], files: ["a.txt", "b.txt"], message: nil, workingDirectory: root
        )
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.4, "待たないはずが待っている")
        XCTAssertEqual(result.outcomes[0].result, .launched)
        XCTAssertFalse(result.outcomes[0].failed)
        XCTAssertFalse(result.shouldAbortOperation)

        // 一時ファイルが、起動したフックの終わりまで残っていること、その後に消えること。
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: marker + ".path") {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(try String(contentsOfFile: marker, encoding: .utf8), "a.txt\nb.txt\n")
        let usedPath = try String(contentsOfFile: marker + ".path", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let temporaryDirectory = (usedPath as NSString).deletingLastPathComponent
        for _ in 0..<100 where FileManager.default.fileExists(atPath: temporaryDirectory) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporaryDirectory))
    }

    func testHookTemporaryFilesAreRemovedAfterWaitingRun() async throws {
        let hook = shellHook(#"dirname "$1""#)
        let result = try await ClientHookRunner().run(
            kind: .preCommit, repositoryPath: root, hooks: [hook], files: ["a"], message: "m", workingDirectory: root
        )
        let directory = result.outcomes[0].stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(directory.contains("terrapin-hook-"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory))
    }

    func testHookStoreSaveAndLoad() throws {
        let path = (base as NSString).appendingPathComponent("nested/hooks.json")
        XCTAssertEqual(try ClientHookStore.load(from: path), [])
        let hooks = [shellHook("echo 1"), shellHook("echo 2", kind: .postPush, waits: false)]
        try ClientHookStore.save(hooks, to: path)
        XCTAssertEqual(try ClientHookStore.load(from: path), hooks)
        try Data("broken".utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertThrowsError(try ClientHookStore.load(from: path))
    }
}
