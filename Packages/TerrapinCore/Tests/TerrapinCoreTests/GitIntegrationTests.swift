import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 一時フォルダに本物のリポジトリを作って確かめるテスト。名前はすべて架空。
final class GitIntegrationTests: XCTestCase {
    private var root = ""
    private var runner: GitRunner!

    override func setUp() async throws {
        guard let git = GitBinaryLocator().locate() ?? ["/usr/bin/git", "/bin/git"].first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("git が見つからない")
        }
        // 利用者の設定に左右されないよう、設定ファイルを読ませない。
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_AUTHOR_NAME"] = "Test User"
        environment["GIT_AUTHOR_EMAIL"] = "test@example.invalid"
        environment["GIT_COMMITTER_NAME"] = "Test User"
        environment["GIT_COMMITTER_EMAIL"] = "test@example.invalid"
        runner = GitRunner(gitPath: git, environment: environment)

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        let repo = base.appendingPathComponent("サンプル 店舗")   // 空白と日本語を含む場所に作る
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        root = PathKey.normalize(repo)
        try await runner.run(["init", "-b", "main"], in: root)
    }

    override func tearDown() async throws {
        if !root.isEmpty {
            try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent)
        }
    }

    private func write(_ relativePath: String, _ text: String) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func commitAll(_ message: String) async throws {
        try await runner.run(["add", "-A"], in: root)
        try await runner.run(["commit", "-m", message], in: root)
    }

    private func snapshot(propagateUntracked: Bool = true) async throws -> RepoSnapshot {
        try await StatusService(runner: runner, propagateUntracked: propagateUntracked).snapshot(root: root)
    }

    /// 変更の数（`terrapin status --json` の changes）が、`git status --porcelain` の行の数と合う。
    func testChangeCountsMatchPorcelainLines() async throws {
        try write(".gitignore", "build/\n")
        try write("README.md", "v1\n")
        try write("CartView.swift", "v1\n")
        try await commitAll("first")
        try write("CartView.swift", "v2\n")                  // 変更
        try write("BadgeLabel.swift", "new\n")               // 追加（ステージ済み）
        try await runner.run(["add", "BadgeLabel.swift"], in: root)
        try write("scratch notes.txt", "memo\n")             // 未追跡
        try write("drafts/a.md", "a\n")                      // 未追跡のフォルダ（1 行）
        try write("build/out.o", "bin\n")                    // 無視（数えない）
        let sut = try await snapshot()
        XCTAssertEqual(sut.changeCounts, MenuChangeCounts(conflicted: 0, modified: 1, added: 1, untracked: 2))
        let porcelain = try await runner.run(["status", "--porcelain"], in: root).stdout
        let lines = String(decoding: porcelain, as: UTF8.self).split(separator: "\n")
        XCTAssertEqual(sut.changeCounts?.total, lines.count)
    }

    func testFreshRepositoryWithoutCommits() async throws {
        try write("README.md", "hello\n")
        let sut = try await snapshot()
        XCTAssertEqual(sut.branch, "main")
        XCTAssertEqual(sut.badge(forRelativePath: "README.md"), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .untracked)
    }

    func testCleanAfterCommit() async throws {
        try write("README.md", "hello\n")
        try write("Sources/Cart/CartView.swift", "struct CartView {}\n")
        try write("ドキュメント/設計 メモ.md", "メモ\n")
        try await commitAll("first")
        let sut = try await snapshot()
        for path in ["", "README.md", "Sources", "Sources/Cart", "Sources/Cart/CartView.swift", "ドキュメント", "ドキュメント/設計 メモ.md"] {
            XCTAssertEqual(sut.badge(forRelativePath: path), .clean, path)
        }
        XCTAssertFalse(sut.hasChanges)
    }

    func testEveryStateTogether() async throws {
        try write(".gitignore", "build/\n*.log\n")
        try write("README.md", "hello\n")
        try write("Sources/Cart/CartView.swift", "v1\n")
        try write("Sources/Cart/CartStore.swift", "v1\n")
        try write("Sources/Legacy/OldCart.swift", "v1\n")
        try write("ドキュメント/設計 メモ.md", "v1\n")
        try write("docs/old name.md", "この文書は名前を変える予定です。内容は変えません。\n")
        try write("stable/keep.txt", "v1\n")
        try await commitAll("first")

        try write("Sources/Cart/CartView.swift", "v2\n")                       // 変更（未ステージ）
        try write("ドキュメント/設計 メモ.md", "v2\n")                            // 日本語・空白入りの変更
        try write("Sources/Cart/BadgeLabel.swift", "new\n")                     // 追加（ステージ済み）
        try await runner.run(["add", "Sources/Cart/BadgeLabel.swift"], in: root)
        try await runner.run(["rm", "-q", "Sources/Legacy/OldCart.swift"], in: root)   // 削除
        try await runner.run(["mv", "docs/old name.md", "docs/new name.md"], in: root) // リネーム
        try write("scratch notes.txt", "memo\n")                                // 未追跡ファイル
        try write("Tests/CartTests/BadgeLabelTests.swift", "test\n")            // 未追跡フォルダ
        try write("build/out.o", "bin\n")                                       // 無視フォルダ
        try write("stable/debug.log", "log\n")                                  // 無視ファイル

        let sut = try await snapshot()
        XCTAssertEqual(sut.badge(forRelativePath: "Sources/Cart/CartView.swift"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "ドキュメント/設計 メモ.md"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "ドキュメント"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "Sources/Cart/BadgeLabel.swift"), .added)
        XCTAssertEqual(sut.badge(forRelativePath: "Sources/Cart/CartStore.swift"), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: "Sources/Cart"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "Sources/Legacy"), .modified, "削除は親フォルダに伝わる")
        XCTAssertEqual(sut.badge(forRelativePath: "docs/new name.md"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "docs"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "scratch notes.txt"), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: "Tests"), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: "Tests/CartTests/BadgeLabelTests.swift"), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: "build"), .ignored)
        XCTAssertEqual(sut.badge(forRelativePath: "build/out.o"), .ignored)
        XCTAssertEqual(sut.badge(forRelativePath: "stable/debug.log"), .ignored)
        XCTAssertEqual(sut.badge(forRelativePath: "stable"), .clean, "無視ファイルは親に伝わらない")
        XCTAssertEqual(sut.badge(forRelativePath: "stable/keep.txt"), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .modified)
        XCTAssertEqual(sut.badge(forAbsolutePath: root + "/Sources/Cart/CartView.swift"), .modified)
        XCTAssertTrue(sut.hasChanges)
    }

    func testUntrackedPropagationOff() async throws {
        try write("docs/guide.md", "v1\n")
        try await commitAll("first")
        try write("docs/scratch notes.txt", "memo\n")
        let sut = try await snapshot(propagateUntracked: false)
        XCTAssertEqual(sut.badge(forRelativePath: "docs/scratch notes.txt"), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: "docs"), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .clean)
    }

    func testMergeConflict() async throws {
        try write("設定/Package.resolved", "base\n")
        try write("other.txt", "v1\n")
        try await commitAll("base")
        try await runner.run(["checkout", "-q", "-b", "feature/cart-badge"], in: root)
        try write("設定/Package.resolved", "feature\n")
        try await commitAll("feature")
        try await runner.run(["checkout", "-q", "main"], in: root)
        try write("設定/Package.resolved", "main\n")
        try await commitAll("main")

        do {
            try await runner.run(["merge", "feature/cart-badge"], in: root)
            XCTFail("競合するはず")
        } catch let error as GitError {
            XCTAssertNotEqual(error.exitCode, 0)
        }

        let sut = try await snapshot()
        XCTAssertEqual(sut.branch, "main")
        XCTAssertEqual(sut.badge(forRelativePath: "設定/Package.resolved"), .conflict)
        XCTAssertEqual(sut.badge(forRelativePath: "設定"), .conflict)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .conflict)
        XCTAssertEqual(sut.badge(forRelativePath: "other.txt"), .clean)
    }

    func testStatusDoesNotRewriteIndex() async throws {
        try write("README.md", "hello\n")
        try await commitAll("first")
        // 更新時刻だけ変えると、通常の git status は索引を書き直す。読み取り専用の実行では書き直さないこと。
        let file = root + "/README.md"
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 120)], ofItemAtPath: file)
        let index = root + "/.git/index"
        let before = try Data(contentsOf: URL(fileURLWithPath: index))
        _ = try await snapshot()
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: index)), before)
    }

    func testErrorCarriesStderr() async throws {
        let outside = (root as NSString).deletingLastPathComponent
        do {
            try await runner.run(["status"], in: outside, readOnly: true)
            XCTFail("リポジトリの外では失敗するはず")
        } catch let error as GitError {
            XCTAssertEqual(error.kind, .notARepository)
            XCTAssertFalse(error.stderr.isEmpty)
            XCTAssertEqual(error.arguments.first, "--no-optional-locks")
        }
    }

    func testFindsRootFromSubfolder() async throws {
        try write("Sources/Cart/CartView.swift", "v1\n")
        XCTAssertEqual(RepositoryLocator.findRoot(for: root + "/Sources/Cart"), root)
    }
}
