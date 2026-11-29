import XCTest
@testable import TerrapinCore

final class SettingsSupportTests: XCTestCase {
    private func base() -> GitCommonSettings {
        GitCommonSettings(
            userName: "Test User", userEmail: "test@example.invalid", autoCRLF: .input, ignoreCase: true,
            pullRebase: .merges, initDefaultBranch: "main", commitGPGSign: true, signingKey: "ABCDEF",
            gpgFormat: .ssh, commitTemplate: "/tmp/t.txt", diffTool: "d", mergeTool: "m", credentialHelpers: ["osxkeychain"]
        )
    }

    func testUnchangedFormKeepsEverything() {
        let settings = base()
        let form = GitUserSettingsForm(from: settings)
        XCTAssertEqual(form.applied(to: settings), settings)
        XCTAssertFalse(form.hasChanges(from: settings))
        XCTAssertEqual(form.pullRebase, .other)
    }

    func testChangingOneFieldKeepsHiddenFields() {
        let settings = base()
        var form = GitUserSettingsForm(from: settings)
        form.userName = "Another User"
        let result = form.applied(to: settings)
        XCTAssertEqual(result.userName, "Another User")
        XCTAssertEqual(result.signingKey, "ABCDEF")
        XCTAssertEqual(result.gpgFormat, .ssh)
        XCTAssertEqual(result.credentialHelpers, ["osxkeychain"])
        XCTAssertEqual(result.pullRebase, .merges)   // 触っていない値は保たれる
        XCTAssertEqual(result.autoCRLF, .input)
        XCTAssertTrue(form.hasChanges(from: settings))
    }

    func testClearingFieldsBecomesNil() {
        let settings = base()
        var form = GitUserSettingsForm(from: settings)
        form.userEmail = "   "
        form.pullRebase = .unset
        form.autoCRLF = .unset
        let result = form.applied(to: settings)
        XCTAssertNil(result.userEmail)
        XCTAssertNil(result.pullRebase)
        XCTAssertNil(result.autoCRLF)
        XCTAssertEqual(result.userName, "Test User")
    }

    func testChoicesMapToValues() {
        var form = GitUserSettingsForm(from: GitCommonSettings())
        form.pullRebase = .rebase
        form.autoCRLF = .enabled
        form.defaultBranch = "  trunk "
        let result = form.applied(to: GitCommonSettings())
        XCTAssertEqual(result.pullRebase, .enabled)
        XCTAssertEqual(result.autoCRLF, .enabled)
        XCTAssertEqual(result.initDefaultBranch, "trunk")
        form.pullRebase = .merge
        form.autoCRLF = .disabled
        let second = form.applied(to: GitCommonSettings())
        XCTAssertEqual(second.pullRebase, .disabled)
        XCTAssertEqual(second.autoCRLF, .disabled)
    }

    func testWhitespaceOnlyDifferenceIsNotAChange() {
        let settings = GitCommonSettings(userName: "Test User")
        var form = GitUserSettingsForm(from: settings)
        form.userName = "Test User "
        XCTAssertFalse(form.hasChanges(from: settings))
    }

    func testFormProblems() {
        XCTAssertNil(GitUserSettingsForm(defaultBranch: "main").problem())
        XCTAssertNotNil(GitUserSettingsForm(defaultBranch: "my branch").problem())
        XCTAssertNotNil(GitUserSettingsForm(userName: "a\nb").problem())
    }

    func testGitPathCheck() {
        func check(_ path: String, exists: Bool? = false, exec: Bool = false) -> GitPathCheck {
            SettingsSupport.checkGitPath(path, exists: { _ in exists }, isExecutable: { _ in exec })
        }
        XCTAssertEqual(check("  "), .automatic)
        XCTAssertEqual(check("git"), .notAbsolute)
        XCTAssertEqual(check("/x/git", exists: nil), .notFound("/x/git"))
        XCTAssertEqual(check("/x", exists: true), .isDirectory("/x"))
        XCTAssertEqual(check("/x/git", exists: false, exec: false), .notExecutable("/x/git"))
        XCTAssertEqual(check(" /x/git ", exists: false, exec: true), .valid("/x/git"))
        XCTAssertEqual(check("/x/git", exists: false, exec: true).savedPath, "/x/git")
        XCTAssertNil(check("/x/git", exists: nil).savedPath)
        XCTAssertNotNil(check("git").problem)
        XCTAssertNil(check("").problem)
        XCTAssertTrue(check("").isAcceptable)
        XCTAssertFalse(check("git").isAcceptable)
    }

    func testGitPathCheckWithRealFileSystem() {
        XCTAssertEqual(SettingsSupport.checkGitPath("/bin/sh"), .valid("/bin/sh"))
        XCTAssertEqual(SettingsSupport.checkGitPath("/tmp"), .isDirectory("/tmp"))
        XCTAssertEqual(SettingsSupport.checkGitPath("/no/such/terrapin-git"), .notFound("/no/such/terrapin-git"))
    }

    func testVersionTexts() {
        XCTAssertEqual(SettingsSupport.versionText(GitVersion(major: 2, minor: 43, patch: 1)), "2.43.1")
        XCTAssertTrue(SettingsSupport.unsupportedVersionNotice.contains("Git 2.36 以上が必要です"))
    }

    func testHookDisplay() {
        let hook = ClientHook(kind: .prePush, repositoryPath: "/Users/test/repo", executable: "/usr/local/bin/check", arguments: ["--fast", "x y"])
        XCTAssertEqual(SettingsSupport.executableSummary(hook), "check（引数 2 件）")
        XCTAssertEqual(SettingsSupport.behaviorSummary(hook), "待つ")
        var hook2 = hook
        hook2.abortsOnFailure = true
        XCTAssertEqual(SettingsSupport.behaviorSummary(hook2), "待つ・失敗したら止める")
        hook2.waitsForCompletion = false
        XCTAssertEqual(SettingsSupport.behaviorSummary(hook2), "待たない")
        XCTAssertNotNil(SettingsSupport.problem(for: hook2))
        XCTAssertNil(SettingsSupport.problem(for: hook))
        for kind in ClientHookKind.allCases {
            XCTAssertTrue(SettingsSupport.label(for: kind).contains(kind.rawValue))
        }
    }

    func testArgumentsRoundTrip() {
        XCTAssertEqual(SettingsSupport.parseArguments("--a\n\n  b c \r\n--d"), ["--a", "  b c ", "--d"])
        XCTAssertEqual(SettingsSupport.parseArguments(""), [])
        XCTAssertEqual(SettingsSupport.argumentsText(["a", "b c"]), "a\nb c")
        XCTAssertEqual(SettingsSupport.parseArguments(SettingsSupport.argumentsText(["a", "b c"])), ["a", "b c"])
    }

    func testHookValidationPaths() {
        var hook = ClientHook(kind: .preCommit, repositoryPath: "", executable: "/bin/true")
        XCTAssertNotNil(SettingsSupport.problem(for: hook))
        hook.repositoryPath = "repo"
        XCTAssertNotNil(SettingsSupport.problem(for: hook))
        hook.repositoryPath = "/repo"
        hook.executable = "true"
        XCTAssertNotNil(SettingsSupport.problem(for: hook))
    }

    func testUpserting() {
        let a = ClientHook(kind: .preCommit, repositoryPath: "/a", executable: "/bin/true")
        var b = ClientHook(kind: .postCommit, repositoryPath: "/b", executable: "/bin/true")
        var list = SettingsSupport.upserting(a, into: [])
        list = SettingsSupport.upserting(b, into: list)
        b.isEnabled = false
        list = SettingsSupport.upserting(b, into: list)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[1].isEnabled, false)
        XCTAssertEqual(list[0], a)
    }
}
