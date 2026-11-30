import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 「持ち主が違う」の断り（safe.directory。Issue #80）の見分け方と、案内の文。名前はすべて架空。
final class SafeDirectoryTests: XCTestCase {
    /// git 2.38 以降の文面（setup.c）。
    private let current = """
    fatal: detected dubious ownership in repository at '/Volumes/Shared/sample-shop'
    To add an exception for this directory, call:

    \tgit config --global --add safe.directory /Volumes/Shared/sample-shop

    """

    func testDetectsCurrentMessage() {
        XCTAssertEqual(SafeDirectory.detect(standardError: current), DubiousOwnership(path: "/Volumes/Shared/sample-shop"))
    }

    /// git 2.36〜2.37 の文面（説明の行が違うが、コマンドの行は同じ）。
    func testDetectsOlderMessage() {
        let older = """
        fatal: unsafe repository ('/Volumes/Shared/sample-shop' is owned by someone else)
        To add an exception for this directory, call:

        \tgit config --global --add safe.directory /Volumes/Shared/sample-shop
        """
        XCTAssertEqual(SafeDirectory.detect(standardError: older), DubiousOwnership(path: "/Volumes/Shared/sample-shop"))
    }

    /// 訳された文面（git 2.43.0 の po/de.po）でも、コマンドの行で見分ける。
    func testDetectsTranslatedMessageByTheCommandLine() {
        let german = """
        fatal: dubiose Besitzverhältnisse im Repository bei '/Volumes/Shared/sample-shop' entdeckt
        Um eine Ausnahme für dieses Verzeichnis hinzuzufügen, rufen Sie auf:

        \tgit config --global --add safe.directory /Volumes/Shared/sample-shop
        """
        XCTAssertEqual(SafeDirectory.detect(standardError: german), DubiousOwnership(path: "/Volumes/Shared/sample-shop"))
    }

    /// 空白・日本語・引用符・感嘆符のあるパスは、git が '…' で囲んで出す。元のパスに戻す。
    func testDetectsQuotedPath() {
        let quoted = """
        fatal: detected dubious ownership in repository at '/Volumes/共有 ディスク/sample's shop!'
        To add an exception for this directory, call:

        \tgit config --global --add safe.directory '/Volumes/共有 ディスク/sample'\\''s shop'\\!''
        """
        XCTAssertEqual(
            SafeDirectory.detect(standardError: quoted), DubiousOwnership(path: "/Volumes/共有 ディスク/sample's shop!")
        )
    }

    /// フォルダの名前に改行とコマンドの形の文字を入れて、別のフォルダを足させようとする文面は受け取らない。
    func testDoesNotDetectWhenAFolderNameInjectsACommandLine() {
        // git は 1 行目にパスをそのまま出し、最後の行では '…' で囲む。偽の行は両方に現れる。
        let injected = """
        fatal: detected dubious ownership in repository at '/Volumes/Shared/sample-shop
        \tgit config --global --add safe.directory /Users/sample/Dev/other-shop
        z'
        To add an exception for this directory, call:

        \tgit config --global --add safe.directory '/Volumes/Shared/sample-shop
        \tgit config --global --add safe.directory /Users/sample/Dev/other-shop
        z'
        """
        XCTAssertNil(SafeDirectory.detect(standardError: injected))
        let refusal = GitError(arguments: ["status"], exitCode: 128, stderr: injected)
        XCTAssertEqual(SafeDirectory.appendingAdvice(to: refusal.stderr, error: refusal), refusal.stderr, "案内を足さない")
    }

    func testUnquote() {
        XCTAssertEqual(SafeDirectory.unquote("/plain/path-1.0_a"), "/plain/path-1.0_a")
        XCTAssertEqual(SafeDirectory.unquote("'/with space'"), "/with space")
        XCTAssertEqual(SafeDirectory.unquote("'/a'\\''b'"), "/a'b")
        XCTAssertEqual(SafeDirectory.unquote("'/a'\\!'b'"), "/a!b")
        XCTAssertEqual(SafeDirectory.unquote("/a+b,c-d.e:f=g@h_i^j/0-9"), "/a+b,c-d.e:f=g@h_i^j/0-9")
        XCTAssertNil(SafeDirectory.unquote(""))
        // 引用符なしで出るのは決まった文字だけ。それ以外があれば git が作った行ではない。
        XCTAssertNil(SafeDirectory.unquote("/with space"))
        XCTAssertNil(SafeDirectory.unquote("/other-shop'"))
        XCTAssertNil(SafeDirectory.unquote("/共有"))
        XCTAssertNil(SafeDirectory.unquote("/a*"))
        XCTAssertNil(SafeDirectory.unquote("'/not closed"))
        XCTAssertNil(SafeDirectory.unquote("'/a'x'b'"), "引用の続き方が git の形でない")
        XCTAssertNil(SafeDirectory.unquote("'/a'\\nb'"))
    }

    func testDoesNotDetectOtherFailures() {
        XCTAssertNil(SafeDirectory.detect(standardError: "fatal: not a git repository (or any of the parent directories): .git"))
        XCTAssertNil(SafeDirectory.detect(standardError: ""))
        // 説明の中に名前が出てくるだけでは当てない。
        XCTAssertNil(SafeDirectory.detect(standardError: "hint: see safe.directory in git-config"))
        // 絶対パスでない値・すべてを許す値は、案内として受け取らない。
        XCTAssertNil(SafeDirectory.detect(standardError: "\tgit config --global --add safe.directory relative/path"))
        XCTAssertNil(SafeDirectory.detect(standardError: "\tgit config --global --add safe.directory '*'"))
        XCTAssertNil(SafeDirectory.detect(GitError(arguments: ["status"], exitCode: 128, stderr: "fatal: bad object")))
        XCTAssertNil(SafeDirectory.detect(ToolsInputError("x")))
    }

    func testIsSingleDirectoryRejectsWildcards() {
        XCTAssertTrue(SafeDirectory.isSingleDirectory("/Volumes/Shared/sample-shop"))
        XCTAssertTrue(SafeDirectory.isSingleDirectory("/Volumes/共有 ディスク/sample-shop"))
        XCTAssertFalse(SafeDirectory.isSingleDirectory("*"))
        XCTAssertFalse(SafeDirectory.isSingleDirectory("/*"))
        XCTAssertFalse(SafeDirectory.isSingleDirectory("/Volumes/Shared/*"))
        XCTAssertFalse(SafeDirectory.isSingleDirectory(""))
        XCTAssertFalse(SafeDirectory.isSingleDirectory("relative/sample-shop"))
        XCTAssertFalse(SafeDirectory.isSingleDirectory("~/sample-shop"))
        XCTAssertFalse(SafeDirectory.isSingleDirectory("/Volumes/Shared\n/sample-shop"))
    }

    func testCommandTextQuotesThePath() {
        XCTAssertEqual(
            SafeDirectory.commandText(path: "/Volumes/共有 ディスク/sample's shop"),
            "git config --global --add safe.directory '/Volumes/共有 ディスク/sample'\\''s shop'"
        )
    }

    func testAdviceIsAppendedOnlyForOwnershipRefusal() {
        let refusal = GitError(arguments: ["status"], exitCode: 128, stderr: current)
        let text = SafeDirectory.appendingAdvice(to: refusal.stderr, error: refusal)
        XCTAssertTrue(text.hasPrefix("fatal: detected dubious ownership"), text)
        XCTAssertTrue(text.contains("このフォルダの持ち主が今の利用者と違うため、git が操作を断りました（safe.directory）。"), text)
        XCTAssertTrue(text.contains("git config --global --add safe.directory '/Volumes/Shared/sample-shop'"), text)
        XCTAssertFalse(text.contains("safe.directory '*'"), "すべてを許す値は勧めない")
        XCTAssertFalse(text.contains("safe.directory *"), "すべてを許す値は勧めない")

        let other = GitError(arguments: ["status"], exitCode: 128, stderr: "fatal: bad object HEAD\n")
        XCTAssertEqual(SafeDirectory.appendingAdvice(to: other.stderr, error: other), "fatal: bad object HEAD\n")
    }

    func testConfirmationTextNamesExactlyTheFolder() {
        let text = SafeDirectory.confirmationText(for: DubiousOwnership(path: "/Volumes/Shared/sample-shop"))
        XCTAssertTrue(text.contains("safe.directory = /Volumes/Shared/sample-shop"), text)
        XCTAssertTrue(text.contains("--unset-all --fixed-value safe.directory '/Volumes/Shared/sample-shop'"), text)
    }
}

/// 本物の git で、持ち主が違うものとして扱わせて確かめる（`GIT_TEST_ASSUME_DIFFERENT_OWNER=1`。git の公式のテスト
/// t/t0033-safe-directory.sh と同じ方法）。利用者の設定（global）は一時ファイルに向ける。
final class SafeDirectoryIntegrationTests: XCTestCase {
    private var base = ""
    private var root = ""
    private var globalConfig = ""
    /// ふつうの持ち主として動かす実行役（準備用）。
    private var owner: GitRunner!
    /// 持ち主が違うものとして動かす実行役。
    private var stranger: GitRunner!

    override func setUp() async throws {
        guard let git = GitBinaryLocator().locate() ?? ["/usr/bin/git", "/bin/git"].first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("git が見つからない")
        }
        let baseURL = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        let repo = baseURL.appendingPathComponent("共有 ディスク/sample's shop")   // 空白・日本語・引用符を含む場所に作る
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        root = PathKey.normalize(repo)
        base = PathKey.normalize(baseURL)
        globalConfig = base + "/global-config"
        try Data().write(to: URL(fileURLWithPath: globalConfig))

        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = globalConfig
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_AUTHOR_NAME"] = "Test User"
        environment["GIT_AUTHOR_EMAIL"] = "test@example.invalid"
        environment["GIT_COMMITTER_NAME"] = "Test User"
        environment["GIT_COMMITTER_EMAIL"] = "test@example.invalid"
        environment["GIT_TEST_ASSUME_DIFFERENT_OWNER"] = nil
        owner = GitRunner(gitPath: git, environment: environment)
        environment["GIT_TEST_ASSUME_DIFFERENT_OWNER"] = "1"
        stranger = GitRunner(gitPath: git, environment: environment)

        try await owner.run(["init", "-q", "-b", "main"], in: root)
        try Data("v1\n".utf8).write(to: URL(fileURLWithPath: root + "/README.md"))
        try await owner.run(["add", "-A"], in: root)
        try await owner.run(["commit", "-q", "-m", "first"], in: root)
    }

    override func tearDown() async throws {
        if !base.isEmpty { try? FileManager.default.removeItem(atPath: base) }
    }

    private func globalConfigText() throws -> String {
        try String(contentsOfFile: globalConfig, encoding: .utf8)
    }

    /// git が自分で出す最上位のパス（持ち主の確認に使う書き方）。
    private func topLevel() async throws -> String {
        let result = try await owner.run(["rev-parse", "--show-toplevel"], in: root, readOnly: true)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// 常駐の状態の読み取り（Finder のバッジ）と同じ呼び出しが、見分けられる失敗になる。
    func testStatusReadingFailsWithDetectableRefusal() async throws {
        let expected = try await topLevel()
        do {
            _ = try await StatusService(runner: stranger, configGuard: RepositoryConfigGuard()).snapshot(root: root)
            XCTFail("持ち主が違うのに読めた")
        } catch {
            XCTAssertEqual(SafeDirectory.detect(error), DubiousOwnership(path: expected), String(describing: error))
            XCTAssertNotEqual((error as? GitError)?.kind, .notARepository, "「リポジトリでなくなった」と取り違えない")
        }
        // 利用者が開く画面の読み取り（確かめなし）でも同じ。
        do {
            _ = try await StatusService(runner: stranger).snapshot(root: root)
            XCTFail("持ち主が違うのに読めた")
        } catch {
            XCTAssertEqual(SafeDirectory.detect(error), DubiousOwnership(path: expected))
        }
    }

    func testCheckReportsTheRepositoryTopLevelFromASubfolder() async throws {
        let expected = try await topLevel()
        try FileManager.default.createDirectory(atPath: root + "/Sources/Cart", withIntermediateDirectories: true)
        let service = SafeDirectoryService(runner: stranger)
        let atRoot = try await service.check(directory: root)
        XCTAssertEqual(atRoot, DubiousOwnership(path: expected))
        let inside = try await service.check(directory: root + "/Sources/Cart")
        XCTAssertEqual(inside, DubiousOwnership(path: expected), "足すのはリポジトリの最上位")
        // 持ち主が同じなら断られない。
        let asOwner = try await SafeDirectoryService(runner: owner).check(directory: root)
        XCTAssertNil(asOwner)
    }

    func testCheckOutsideRepositoryThrowsInsteadOfReportingOwnership() async throws {
        let outside = base + "/not-a-repository"
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        // 一時フォルダの上位にリポジトリがあると結果が変わるので、探す範囲を止める。
        var environment = stranger.baseEnvironment
        environment["GIT_CEILING_DIRECTORIES"] = base
        let service = SafeDirectoryService(runner: GitRunner(gitPath: stranger.gitPath, environment: environment))
        do {
            _ = try await service.check(directory: outside)
            XCTFail("リポジトリの外なのに失敗しなかった")
        } catch let error as GitError {
            XCTAssertNil(SafeDirectory.detect(error))
        }
    }

    func testAddWritesOnlyThatFolderAndGitThenWorks() async throws {
        let service = SafeDirectoryService(runner: stranger)
        let problem = try await service.check(directory: root)
        let path = try XCTUnwrap(problem?.path)
        let before = try await service.globalValues()
        XCTAssertEqual(before, [])

        let first = try await service.add(path: path)
        XCTAssertEqual(first, .added)
        let values = try await service.globalValues()
        XCTAssertEqual(values, [path])
        // String の == は合成・分解の違いを同じとみなす。git はバイトで比べるので、ここでもバイトで比べる。
        XCTAssertEqual(values.map { Array($0.utf8) }, [Array(path.utf8)], "書いた値のバイトが、git の案内したパスと違う")
        XCTAssertFalse(try globalConfigText().contains("*"), "すべてを許す値は書かない")

        let after = try await service.check(directory: root)
        XCTAssertNil(after, "足したあとは断られない")
        let snapshot = try await StatusService(runner: stranger, configGuard: RepositoryConfigGuard()).snapshot(root: root)
        XCTAssertEqual(snapshot.branch, "main")

        // もう一度足しても、同じ行は増えない。
        let second = try await service.add(path: path)
        XCTAssertEqual(second, .alreadyListed)
        let again = try await service.globalValues()
        XCTAssertEqual(again, [path])
    }

    /// 名前に改行と「git config …」の行を入れたフォルダでは、案内を受け取らず、別のフォルダを足す流れに入らない。
    func testFolderNameWithInjectedCommandLineIsNotAccepted() async throws {
        let victim = base + "/other-shop"
        let trap = base + "/trap\n\tgit config --global --add safe.directory " + victim + "\nz"
        try FileManager.default.createDirectory(atPath: trap, withIntermediateDirectories: true)
        try await owner.run(["init", "-q", "-b", "main"], in: trap)
        let service = SafeDirectoryService(runner: stranger)
        do {
            let problem = try await service.check(directory: trap)
            XCTFail("受け取ってしまった: \(String(describing: problem))")
        } catch let error as GitError {
            XCTAssertNil(SafeDirectory.detect(error), error.stderr)
            XCTAssertTrue(error.stderr.contains(victim), "準備: 偽の行が文面に入っている")
        }
        XCTAssertEqual(try globalConfigText(), "")
    }

    func testAddRefusesWildcardsWithoutWriting() async throws {
        let service = SafeDirectoryService(runner: stranger)
        for value in ["*", "/*", base + "/*", "", "relative/sample-shop"] {
            do {
                _ = try await service.add(path: value)
                XCTFail("「\(value)」を足せてしまった")
            } catch let error as SafeDirectoryError {
                XCTAssertEqual(error, .notASingleDirectory(value))
            }
        }
        XCTAssertEqual(try globalConfigText(), "", "何も書いていない")
        let stillRefused = try await service.check(directory: root)
        XCTAssertNotNil(stillRefused)
    }

    /// 画面の書き込み操作も同じ断りになり、案内が足される。
    func testOperationErrorGetsAdvice() async throws {
        do {
            try await stranger.run(["commit", "--allow-empty", "-m", "x"], in: root)
            XCTFail("持ち主が違うのにコミットできた")
        } catch let error as GitError {
            let text = SafeDirectory.appendingAdvice(to: error.stderr, error: error)
            let expected = try await topLevel()
            XCTAssertTrue(text.contains(SafeDirectory.commandText(path: expected)), text)
        }
    }
}
