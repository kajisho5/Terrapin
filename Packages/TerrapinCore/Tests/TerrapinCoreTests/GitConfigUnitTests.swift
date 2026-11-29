import XCTest
@testable import TerrapinCore

/// 固定文字列だけで確かめる、設定・バージョン・bugtraq・askpass・フックのテスト。名前はすべて架空。
final class GitConfigUnitTests: XCTestCase {
    // MARK: 設定一覧の解析

    private func list(_ items: [String]) -> Data {
        Data(items.joined(separator: "\0").utf8) + Data([0])
    }

    func testParseListWithScopesOriginsAndAwkwardValues() throws {
        let data = list([
            "system", "file:/etc/gitconfig", "core.autocrlf\ninput",
            "global", "file:/Users/sample/.gitconfig", "user.name\nTest User",
            "global", "file:/Users/sample/.gitconfig", "alias.lg\nlog --format=a=b\nsecond line",
            "local", "file:/Users/sample/サンプル 店舗/.git/config", "core.flag",
            "local", "file:/Users/sample/サンプル 店舗/.git/config", "user.signingkey\n",
            "command", "command line:", "core.quotepath\nfalse",
            "worktree", "standard input:", "a.b\nc",
            "local", "blob:abc123", "x.y\nz",
        ])
        let entries = try GitConfigEntry.parseList(data)
        XCTAssertEqual(entries.count, 8)
        XCTAssertEqual(entries[0], GitConfigEntry(key: "core.autocrlf", value: "input", scope: .system, origin: .file("/etc/gitconfig")))
        XCTAssertEqual(entries[1].value, "Test User")
        XCTAssertEqual(entries[2].key, "alias.lg")
        XCTAssertEqual(entries[2].value, "log --format=a=b\nsecond line")
        XCTAssertEqual(entries[3].value, nil)
        XCTAssertEqual(entries[3].origin, .file("/Users/sample/サンプル 店舗/.git/config"))
        XCTAssertEqual(entries[4].value, "")
        XCTAssertEqual(entries[5].scope, .command)
        XCTAssertEqual(entries[5].origin, .commandLine)
        XCTAssertEqual(entries[6].scope, .worktree)
        XCTAssertEqual(entries[6].origin, .standardInput)
        XCTAssertEqual(entries[7].origin, .blob("abc123"))
    }

    func testParseListEmptyAndMalformed() throws {
        XCTAssertEqual(try GitConfigEntry.parseList(Data()), [])
        XCTAssertThrowsError(try GitConfigEntry.parseList(list(["global", "file:/x"])))
        XCTAssertThrowsError(try GitConfigEntry.parseList(list(["unknown", "file:/x", "a.b\nc"])))
        XCTAssertThrowsError(try GitConfigEntry.parseList(list(["global", "somewhere:/x", "a.b\nc"])))
    }

    func testBoolInterpretationMatchesGit() {
        for text in ["true", "yes", "on", "1", "TRUE", "Yes", "2"] { XCTAssertEqual(GitConfigBool.parse(text), true, text) }
        for text in ["false", "no", "off", "0", "", "Off"] { XCTAssertEqual(GitConfigBool.parse(text), false, text) }
        XCTAssertEqual(GitConfigBool.parse(nil), true)
        XCTAssertNil(GitConfigBool.parse("maybe"))
    }

    func testKeyValidation() {
        XCTAssertThrowsError(try GitConfigService.validate(key: ""))
        XCTAssertThrowsError(try GitConfigService.validate(key: "--global"))
        XCTAssertThrowsError(try GitConfigService.validate(key: "a.b\nc"))
        XCTAssertThrowsError(try GitConfigService.validate(key: "a.b", value: "x\0y"))
        XCTAssertNoThrow(try GitConfigService.validate(key: "branch.feature/x.remote", value: "origin"))
    }

    // MARK: バージョン

    func testVersionParsing() {
        XCTAssertEqual(GitVersion(parsing: "git version 2.43.0\n"), GitVersion(major: 2, minor: 43, patch: 0))
        XCTAssertEqual(GitVersion(parsing: "git version 2.39.5 (Apple Git-154)\n"), GitVersion(major: 2, minor: 39, patch: 5))
        XCTAssertEqual(GitVersion(parsing: "git version 2.45.1.windows.1"), GitVersion(major: 2, minor: 45, patch: 1))
        XCTAssertEqual(GitVersion(parsing: "git version 2.30"), GitVersion(major: 2, minor: 30, patch: 0))
        XCTAssertEqual(GitVersion(parsing: "git version 2.9.5"), GitVersion(major: 2, minor: 9, patch: 5))
        XCTAssertNil(GitVersion(parsing: "not git"))
        XCTAssertNil(GitVersion(parsing: ""))
    }

    func testVersionComparison() {
        XCTAssertTrue(GitVersion(major: 2, minor: 9) < GitVersion(major: 2, minor: 31))   // 文字列比較なら逆になる
        XCTAssertTrue(GitVersion(major: 2, minor: 36).isSupported)
        XCTAssertTrue(GitVersion(major: 2, minor: 39, patch: 5).isSupported)
        XCTAssertTrue(GitVersion(major: 3, minor: 0).isSupported)
        XCTAssertFalse(GitVersion(major: 2, minor: 35, patch: 9).isSupported)
        XCTAssertTrue(GitVersion(major: 2, minor: 43, patch: 1).isAtLeast(major: 2, minor: 43))
        XCTAssertFalse(GitVersion(major: 2, minor: 43, patch: 0).isAtLeast(major: 2, minor: 43, patch: 1))
        XCTAssertEqual(GitVersion(major: 2, minor: 39, patch: 5).description, "2.39.5")
    }

    // MARK: ひな形のパス

    func testTemplatePathResolution() {
        let home = "/Users/sample"
        let root = "/Users/sample/work/sample-shop"
        XCTAssertEqual(CommitTemplate.resolvePath(configValue: "~/msg.txt", repositoryRoot: root, homeDirectory: home), "/Users/sample/msg.txt")
        XCTAssertEqual(CommitTemplate.resolvePath(configValue: "~", repositoryRoot: root, homeDirectory: home), "/Users/sample")
        XCTAssertEqual(CommitTemplate.resolvePath(configValue: "/etc/template", repositoryRoot: root, homeDirectory: home), "/etc/template")
        XCTAssertEqual(CommitTemplate.resolvePath(configValue: ".gitmessage", repositoryRoot: root, homeDirectory: home), "/Users/sample/work/sample-shop/.gitmessage")
        XCTAssertEqual(CommitTemplate.resolvePath(configValue: "docs/msg.txt", repositoryRoot: root, homeDirectory: home), "/Users/sample/work/sample-shop/docs/msg.txt")
    }

    // MARK: bugtraq

    private func entries(_ pairs: [(String, String?)], scope: GitConfigScope = .local) -> [GitConfigEntry] {
        pairs.map { GitConfigEntry(key: $0.0, value: $0.1, scope: scope, origin: .file("/x")) }
    }

    func testBugtraqConfigPrecedenceAndDefaults() throws {
        let git = entries([("bugtraq.url", "https://tracker.example.invalid/git/%BUGID%"), ("bugtraq.append", "no")])
        let file = entries([
            ("bugtraq.url", "https://other.example.invalid/%BUGID%"), ("bugtraq.message", "Issue: %BUGID%"),
            ("bugtraq.label", "課題番号"), ("bugtraq.warnifnoissue", "true"), ("bugtraq.number", "false"),
        ], scope: .command)
        let config = try BugtraqConfig(gitEntries: git, fileEntries: file)
        XCTAssertEqual(config.url, "https://tracker.example.invalid/git/%BUGID%")   // git 設定が優先
        XCTAssertEqual(config.message, "Issue: %BUGID%")                            // ファイルから補う
        XCTAssertEqual(config.label, "課題番号")
        XCTAssertFalse(config.append)
        XCTAssertFalse(config.number)
        XCTAssertTrue(config.warnIfNoIssue)
        XCTAssertTrue(config.isEnabled)

        let empty = try BugtraqConfig(gitEntries: [], fileEntries: [])
        XCTAssertEqual(empty, BugtraqConfig())
        XCTAssertTrue(empty.number)
        XCTAssertTrue(empty.append)
        XCTAssertFalse(empty.warnIfNoIssue)
        XCTAssertFalse(empty.isEnabled)

        // 同じキーが複数あれば後ろが勝つ。
        let later = try BugtraqConfig(gitEntries: entries([("bugtraq.label", "古い"), ("bugtraq.label", "新しい")]), fileEntries: [])
        XCTAssertEqual(later.label, "新しい")
        XCTAssertThrowsError(try BugtraqConfig(gitEntries: entries([("bugtraq.number", "maybe")]), fileEntries: []))
    }

    func testDetectSingleRegexUsesCaptureGroup() throws {
        let config = BugtraqConfig(url: "https://tracker.example.invalid/issues/%BUGID%", logRegex: #"\[(\d+)\]"#)
        let message = "カート修正 [123] と [4567] を直した"
        let found = try config.detectIssues(in: message)
        XCTAssertEqual(found.map(\.id), ["123", "4567"])
        let characters = Array(message)
        for item in found {
            XCTAssertEqual(String(characters[item.range]), item.id)   // Character 単位の範囲
        }
        XCTAssertEqual(found[0].range, 7..<10)
        XCTAssertEqual(found[0].url?.absoluteString, "https://tracker.example.invalid/issues/123")
    }

    func testDetectRegexWithoutGroupUsesWholeMatch() throws {
        let config = BugtraqConfig(logRegex: #"SHOP-\d+"#)
        let found = try config.detectIssues(in: "fix SHOP-12 and SHOP-345")
        XCTAssertEqual(found.map(\.id), ["SHOP-12", "SHOP-345"])
        XCTAssertNil(found[0].url)
    }

    func testDetectTwoRegexes() throws {
        let config = BugtraqConfig(logRegex: "[Ii]ssues? #?(\\d+)(?:,? ?#?\\d+)*\n\\d+")
        let message = "Issue #12, #34 fixed. Issue 5 too. 99 is not an issue"
        let found = try config.detectIssues(in: message)
        XCTAssertEqual(found.map(\.id), ["12", "34", "5"])
        let characters = Array(message)
        for item in found { XCTAssertEqual(String(characters[item.range]), item.id) }
    }

    func testDetectMessageTemplate() throws {
        let config = BugtraqConfig(url: "https://tracker.example.invalid/?id=%BUGID%", message: "Issue: %BUGID%")
        let message = "題名\n\nIssue: 12, 34\n"
        let found = try config.detectIssues(in: message)
        XCTAssertEqual(found.map(\.id), ["12", "34"])
        XCTAssertEqual(found[1].url?.absoluteString, "https://tracker.example.invalid/?id=34")
        XCTAssertEqual(String(Array(message)[found[0].range]), "12")
        XCTAssertTrue(try config.detectIssues(in: "Issue: none").isEmpty)
    }

    func testDetectMessageTemplateWithSuffixAndNonNumeric() throws {
        let config = BugtraqConfig(message: "[%BUGID%]", number: false)
        let found = try config.detectIssues(in: "fix [SHOP-9] later")
        XCTAssertEqual(found.map(\.id), ["SHOP-9"])
    }

    func testDetectCombinesBothAndPrefersRegexOnOverlap() throws {
        let config = BugtraqConfig(message: "Issue: %BUGID%", logRegex: #"#(\d+)"#)
        let found = try config.detectIssues(in: "fix #7\nIssue: 12")
        XCTAssertEqual(found.map(\.id), ["7", "12"])
        let overlapping = try BugtraqConfig(message: "#%BUGID%", logRegex: #"#(\d+)"#).detectIssues(in: "fix #7")
        XCTAssertEqual(overlapping.map(\.id), ["7"])   // 同じ箇所は 1 件だけ
    }

    func testInvalidRegexIsReportedAsConfigError() {
        let config = BugtraqConfig(logRegex: #"[unclosed("#)
        XCTAssertThrowsError(try config.detectIssues(in: "x")) { error in
            guard case GitConfigError.invalidBugtraqRegex(let key, let pattern, _) = error else {
                return XCTFail("想定外のエラー: \(error)")
            }
            XCTAssertEqual(key, "bugtraq.logregex")
            XCTAssertEqual(pattern, #"[unclosed("#)
        }
        XCTAssertThrowsError(try BugtraqConfig(logRegex: "a\nb\nc").detectIssues(in: "x")) { error in
            XCTAssertEqual(error as? GitConfigError, .invalidBugtraqLogRegexLines(count: 3))
        }
        XCTAssertThrowsError(try BugtraqConfig(logRegex: String(repeating: "a", count: 2000)).detectIssues(in: "x"))
    }

    func testIssueURLIsRestrictedAndEncoded() throws {
        let config = BugtraqConfig(url: "https://tracker.example.invalid/q?id=%BUGID%")
        XCTAssertEqual(try config.issueURL(for: "a b&c")?.absoluteString, "https://tracker.example.invalid/q?id=a%20b%26c")
        XCTAssertNil(try BugtraqConfig().issueURL(for: "1"))
        for bad in ["file:///etc/passwd?%BUGID%", "javascript:alert(%BUGID%)", "terrapin://x/%BUGID%", "not a url %BUGID%"] {
            XCTAssertThrowsError(try BugtraqConfig(url: bad).issueURL(for: "1"), bad)
        }
    }

    func testAppendingIssue() throws {
        let config = BugtraqConfig(message: "Issue: %BUGID%")
        XCTAssertEqual(try config.appendingIssue("12", to: "修正\n\n本文\n"), "修正\n\n本文\nIssue: 12")
        XCTAssertEqual(try config.appendingIssue(" 12, 34 ", to: ""), "Issue: 12, 34")
        let prepend = BugtraqConfig(message: "Issue: %BUGID%", append: false)
        XCTAssertEqual(try prepend.appendingIssue("12", to: "修正"), "Issue: 12\n修正")

        XCTAssertThrowsError(try config.appendingIssue("abc", to: "x")) { XCTAssertEqual($0 as? GitConfigError, .invalidIssueNumber("abc")) }
        XCTAssertThrowsError(try config.appendingIssue("", to: "x"))
        XCTAssertThrowsError(try config.appendingIssue("1\n2", to: "x"))
        XCTAssertNoThrow(try BugtraqConfig(message: "Issue: %BUGID%", number: false).appendingIssue("SHOP-9", to: "x"))
        XCTAssertThrowsError(try BugtraqConfig().appendingIssue("1", to: "x"))
        XCTAssertThrowsError(try BugtraqConfig(message: "no placeholder").appendingIssue("1", to: "x"))
    }

    // MARK: askpass

    func testAskPassClassification() {
        XCTAssertEqual(AskPassPrompt.classify("Username for 'https://example.invalid': "), .username(target: "https://example.invalid"))
        XCTAssertEqual(
            AskPassPrompt.classify("Password for 'https://user@example.invalid': "),
            .password(target: "https://user@example.invalid")
        )
        XCTAssertEqual(
            AskPassPrompt.classify("Enter passphrase for key '/Users/sample/.ssh/id_ed25519': "),
            .sshPassphrase(keyPath: "/Users/sample/.ssh/id_ed25519")
        )
        XCTAssertEqual(
            AskPassPrompt.classify("Enter passphrase for key '/Users/sample/My Keys/id rsa': "),
            .sshPassphrase(keyPath: "/Users/sample/My Keys/id rsa")
        )
        XCTAssertEqual(
            AskPassPrompt.classify("Enter passphrase for /Users/sample/.ssh/id_rsa: "),
            .sshPassphrase(keyPath: "/Users/sample/.ssh/id_rsa")
        )
        XCTAssertEqual(AskPassPrompt.classify("user@example.invalid's password: "), .password(target: "user@example.invalid"))
    }

    func testAskPassHostKeyConfirmation() {
        let full = """
        The authenticity of host 'example.invalid (192.0.2.10)' can't be established.
        ED25519 key fingerprint is SHA256:abcDEF123+/xyz.
        This key is not known by any other names.
        Are you sure you want to continue connecting (yes/no/[fingerprint])?
        """
        XCTAssertEqual(
            AskPassPrompt.classify(full + " "),
            .hostKeyConfirmation(host: "example.invalid (192.0.2.10)", fingerprint: "SHA256:abcDEF123+/xyz", message: full)
        )
        XCTAssertEqual(
            AskPassPrompt.classify("Are you sure you want to continue connecting (yes/no)? "),
            .hostKeyConfirmation(host: nil, fingerprint: nil, message: "Are you sure you want to continue connecting (yes/no)?")
        )
    }

    func testAskPassUnknownFallsBackToOther() {
        XCTAssertEqual(AskPassPrompt.classify("Enter PIN for 'PIV_II': "), .other(text: "Enter PIN for 'PIV_II':"))
        XCTAssertEqual(AskPassPrompt.classify("'https://example.invalid' のユーザー名: "), .other(text: "'https://example.invalid' のユーザー名:"))
        XCTAssertEqual(AskPassPrompt.classify(""), .other(text: ""))
        XCTAssertEqual(AskPassPrompt.classify("Username for example.invalid"), .other(text: "Username for example.invalid"))
    }

    func testAskPassEnvironment() {
        let base = ["PATH": "/usr/bin", "GIT_TERMINAL_PROMPT": "1"]
        let env = AskPassEnvironment.environment(askPassPath: "/Applications/Terrapin.app/Contents/MacOS/terrapin-askpass", base: base)
        XCTAssertEqual(env["GIT_ASKPASS"], "/Applications/Terrapin.app/Contents/MacOS/terrapin-askpass")
        XCTAssertEqual(env["SSH_ASKPASS"], "/Applications/Terrapin.app/Contents/MacOS/terrapin-askpass")
        XCTAssertEqual(env["SSH_ASKPASS_REQUIRE"], "force")
        XCTAssertEqual(env["GIT_TERMINAL_PROMPT"], "0")
        XCTAssertEqual(env["DISPLAY"], "terrapin-askpass")
        XCTAssertEqual(env["PATH"], "/usr/bin")

        // 既にある DISPLAY は変えない。不要なら入れない。
        XCTAssertEqual(AskPassEnvironment.environment(askPassPath: "/a", base: ["DISPLAY": ":1"])["DISPLAY"], ":1")
        XCTAssertNil(AskPassEnvironment.environment(askPassPath: "/a", base: [:], fallbackDisplay: nil)["DISPLAY"])
    }

    func testAskPassPathWithSpacesIsQuotedOnlyForGit() {
        let path = "/Applications/Terrapin Beta.app/it's/askpass"
        let env = AskPassEnvironment.environment(askPassPath: path, base: [:])
        XCTAssertEqual(env["GIT_ASKPASS"], "'/Applications/Terrapin Beta.app/it'\\''s/askpass'")   // git はシェル経由で起動する
        XCTAssertEqual(env["SSH_ASKPASS"], path)                                                   // ssh は直接実行する
    }

    // MARK: フック

    private func hook(
        _ kind: ClientHookKind = .preCommit, path: String = "/Users/sample/work", enabled: Bool = true, executable: String = "/usr/bin/true"
    ) -> ClientHook {
        ClientHook(kind: kind, repositoryPath: path, executable: executable, isEnabled: enabled)
    }

    func testHookJSONRoundTrip() throws {
        let hooks = [
            ClientHook(
                id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!, kind: .startCommit,
                repositoryPath: "/Users/sample/サンプル 店舗", executable: "/usr/local/bin/lint",
                arguments: ["--strict", "引数 with space", "a'b\"c;$(x)"], waitsForCompletion: false,
                abortsOnFailure: true, isEnabled: false
            ),
            hook(.prePush),
        ]
        let data = try ClientHookStore.encode(hooks)
        XCTAssertEqual(try ClientHookStore.decode(data), hooks)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"start-commit\""))
        XCTAssertTrue(text.contains("\"version\" : 1"))
    }

    func testHookJSONRejectsBadInput() throws {
        XCTAssertThrowsError(try ClientHookStore.decode(Data("not json".utf8))) { error in
            guard case ClientHookError.invalidFormat = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try ClientHookStore.decode(Data(#"{"version":99,"hooks":[]}"#.utf8))) {
            XCTAssertEqual($0 as? ClientHookError, .unsupportedVersion(99))
        }
        let unknownKind = #"{"version":1,"hooks":[{"id":"11111111-2222-3333-4444-555555555555","kind":"pre-merge","repositoryPath":"/","executable":"/x","arguments":[],"waitsForCompletion":true,"abortsOnFailure":false,"isEnabled":true}]}"#
        XCTAssertThrowsError(try ClientHookStore.decode(Data(unknownKind.utf8)))
    }

    func testHookSelection() {
        let all = [
            hook(.preCommit, path: "/Users/sample/work"),
            hook(.preCommit, path: "/Users/sample/work/sample-shop"),
            hook(.preCommit, path: "/Users/sample/work/sample-shop/sub"),
            hook(.preCommit, path: "/Users/sample/work/sample-shop-old"),       // 名前が前方一致するだけの別フォルダ
            hook(.preCommit, path: "/Users/sample/work", enabled: false),
            hook(.postCommit, path: "/Users/sample/work"),
            hook(.preCommit, path: "/Users/other"),
        ]
        let selected = ClientHookRunner.select(from: all, kind: .preCommit, repositoryPath: "/Users/sample/work/sample-shop")
        XCTAssertEqual(selected, [all[0], all[1]])
        XCTAssertEqual(ClientHookRunner.select(from: all, kind: .postCommit, repositoryPath: "/Users/sample/work/sample-shop"), [all[5]])
        XCTAssertEqual(ClientHookRunner.select(from: all, kind: .preRebase, repositoryPath: "/Users/sample/work/sample-shop"), [])
        XCTAssertEqual(ClientHookRunner.select(from: all, kind: .preCommit, repositoryPath: "/Users/sample/work/sample-shop/"), [all[0], all[1]])
    }
}
