import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 移動とファイルの情報を、一時フォルダの本物のリポジトリで確かめるテスト。名前はすべて架空。
final class FileToolsIntegrationTests: XCTestCase {
    private var root = ""
    private var base = ""
    private var gitPath = ""
    private var runner: GitRunner!

    override func setUp() async throws {
        guard let git = GitBinaryLocator().locate() ?? ["/usr/bin/git", "/bin/git"].first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("git が見つからない")
        }
        gitPath = git
        var environment = ProcessInfo.processInfo.environment
        // 利用者の設定に左右されないよう、設定ファイルを読ませない。作者は架空の人物。
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_AUTHOR_NAME"] = "山田 花子"
        environment["GIT_AUTHOR_EMAIL"] = "hanako@example.invalid"
        environment["GIT_COMMITTER_NAME"] = "山田 花子"
        environment["GIT_COMMITTER_EMAIL"] = "hanako@example.invalid"
        environment["GIT_AUTHOR_DATE"] = "2024-03-01T10:00:00Z"
        environment["GIT_COMMITTER_DATE"] = "2024-03-01T10:00:00Z"
        runner = GitRunner(gitPath: gitPath, environment: environment)
        base = PathKey.normalize(FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-files-\(UUID().uuidString)"))
        let repo = (base as NSString).appendingPathComponent("サンプル 店舗")   // 空白と日本語を含む場所に作る
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        root = PathKey.normalize(URL(fileURLWithPath: repo))
        try await runner.run(["init", "-b", "main"], in: root)
        // テストを動かす環境の umask に左右されないよう、権限を比べるファイルは都度そろえる。
        try await runner.run(["config", "core.filemode", "true"], in: root)
    }

    override func tearDown() async throws {
        if !base.isEmpty { try? FileManager.default.removeItem(atPath: base) }
    }

    // MARK: 準備

    private func write(_ relativePath: String, _ text: String) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: (root as NSString).appendingPathComponent(relativePath))
    }

    private func commitAll(_ message: String) async throws {
        try await runner.run(["add", "-A"], in: root)
        try await runner.run(["commit", "-m", message], in: root)
    }

    private func output(_ arguments: [String]) async throws -> String {
        let result = try await runner.run(arguments, in: root)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func trackedFiles() async throws -> Set<String> {
        let result = try await runner.run(["-c", "core.quotepath=false", "ls-files", "-z"], in: root)
        return Set(result.stdout.split(separator: 0).map { String(decoding: $0, as: UTF8.self) })
    }

    private func permissions(_ relativePath: String) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: (root as NSString).appendingPathComponent(relativePath))
        return try XCTUnwrap((attributes[.posixPermissions] as? NSNumber)?.intValue)
    }

    private func setPermissions(_ relativePath: String, _ value: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: value], ofItemAtPath: (root as NSString).appendingPathComponent(relativePath))
    }

    // MARK: 移動

    func testMoveSeveralItemsIntoNewFolderKeepsThemAsRenames() async throws {
        try write("src/設計 メモ.md", "memo\n")
        try write("src/App.swift", "app\n")
        try write("部品/Cart View.swift", "cart\n")
        try write("部品/Badge.swift", "badge\n")
        try await commitAll("first")
        let service = TrackedFileService(runner: runner)

        try await service.move(root: root, sources: ["src/設計 メモ.md", "部品"], toFolder: "資料/保管 箱")

        let moved = try await trackedFiles()
        XCTAssertEqual(moved, [
            "src/App.swift", "資料/保管 箱/設計 メモ.md", "資料/保管 箱/部品/Cart View.swift", "資料/保管 箱/部品/Badge.swift",
        ])
        let status = try await output(["-c", "core.quotepath=false", "status", "--porcelain"])
        XCTAssertTrue(status.split(separator: "\n").allSatisfy { $0.hasPrefix("R ") }, status)
        XCTAssertFalse(exists("部品"))

        // 最上位へ戻す。
        try await service.move(root: root, sources: ["資料/保管 箱/設計 メモ.md"], toFolder: "")
        let back = try await trackedFiles()
        XCTAssertTrue(back.contains("設計 メモ.md"))
    }

    func testMoveFailureRemovesFolderItCreated() async throws {
        try write("tracked.txt", "t\n")
        try await commitAll("first")
        try write("untracked.txt", "u\n")
        let service = TrackedFileService(runner: runner)
        do {
            try await service.move(root: root, sources: ["untracked.txt"], toFolder: "新しい/場所")
            XCTFail("未追跡のファイルは git mv できないはず")
        } catch is GitError {}
        XCTAssertFalse(exists("新しい"))           // 作ったフォルダは残らない
        XCTAssertTrue(exists("untracked.txt"))

        do {
            try await service.move(root: root, sources: ["tracked.txt"], toFolder: "../outside")
            XCTFail("リポジトリの外は断られるはず")
        } catch is ToolsInputError {}
        do {
            try await service.move(root: root, sources: ["tracked.txt"], toFolder: "untracked.txt")
            XCTFail("ファイルを移動先にはできないはず")
        } catch is ToolsInputError {}
    }

    func testExistingNamesAndTrackedFolders() async throws {
        try write("docs/guide.md", "g\n")
        try write("docs/removed.md", "r\n")
        try write("src/Views/Cart View.swift", "c\n")
        try await commitAll("first")
        try FileManager.default.removeItem(atPath: (root as NSString).appendingPathComponent("docs/removed.md"))
        try write("docs/draft.md", "d\n")                      // 未追跡
        let service = TrackedFileService(runner: runner)

        let names = Set(try await service.existingNames(root: root, folder: "docs"))
        XCTAssertEqual(names, ["guide.md", "removed.md", "draft.md"])   // 作業ツリーと索引の両方
        let top = Set(try await service.existingNames(root: root, folder: ""))
        XCTAssertTrue(top.isSuperset(of: ["docs", "src"]))
        let missing = try await service.existingNames(root: root, folder: "まだ無い")
        XCTAssertEqual(missing, [])

        let folders = try await service.trackedFolders(root: root)
        XCTAssertEqual(folders, ["docs", "src", "src/Views"])

        // 大文字小文字だけが違う名前の衝突を、移動の前に見つけられる。
        let problems = TrackedFileNames.moveProblems(sources: ["src/Views/Cart View.swift"], folder: "docs", existingNames: Array(names))
        XCTAssertEqual(problems, [])
        let caseProblems = TrackedFileNames.moveProblems(sources: ["src/Views"], folder: "docs", existingNames: ["VIEWS"] + Array(names))
        XCTAssertEqual(caseProblems, [.conflict(source: "src/Views", .caseOnly(existing: "VIEWS"))])
    }

    // MARK: ファイルの情報

    func testInfoOfTrackedFileWithJapaneseAndSpaces() async throws {
        try write(".gitattributes", "*.md text eol=lf\n")
        try write("資料/設計 メモ.md", "memo\n")
        try write("other.txt", "o\n")
        try await commitAll("設計メモを追加")
        try write("other.txt", "o2\n")
        try await commitAll("別のファイルを変更")

        let info = try await FileInfoService(runner: runner).load(root: root, path: "資料/設計 メモ.md")
        XCTAssertEqual(info.path, "資料/設計 メモ.md")
        XCTAssertFalse(info.isDirectory)
        XCTAssertEqual(info.state, .clean)
        XCTAssertEqual(info.kinds, [])
        XCTAssertTrue(info.isTracked)
        XCTAssertEqual(info.mode, .regular)
        XCTAssertEqual(info.flags, FileInfo.Flags(assumeUnchanged: false, skipWorktree: false))
        XCTAssertNil(info.ignoreRule)
        XCTAssertNil(info.lfsPointer)
        XCTAssertFalse(info.isLFS)                                  // LFS でない普通のファイル
        XCTAssertEqual(info.attributes, [.init(name: "text", value: "set"), .init(name: "eol", value: "lf")])

        let commit = try XCTUnwrap(info.lastCommit)
        XCTAssertEqual(commit.subject, "設計メモを追加")                // このパスを最後に変えたコミット（HEAD ではない）
        XCTAssertEqual(commit.authorName, "山田 花子")
        XCTAssertEqual(commit.authorEmail, "hanako@example.invalid")
        XCTAssertEqual(commit.date, ISO8601DateFormatter().date(from: "2024-03-01T10:00:00Z"))
        XCTAssertEqual(commit.hash.count, 40)

        try write("資料/設計 メモ.md", "memo changed\n")
        let modified = try await FileInfoService(runner: runner).load(root: root, path: "資料/設計 メモ.md")
        XCTAssertEqual(modified.state, .modified)
        XCTAssertEqual(modified.kinds, [.modified])
    }

    func testInfoOfUntrackedAndIgnoredFiles() async throws {
        try write(".gitignore", "# ログ\n*.log\n!keep.log\n")
        try write("README.md", "r\n")
        try await commitAll("first")
        try write("新規 ファイル.txt", "n\n")
        try write("debug.log", "d\n")
        try write("keep.log", "k\n")
        let service = FileInfoService(runner: runner)

        let untracked = try await service.load(root: root, path: "新規 ファイル.txt")
        XCTAssertEqual(untracked.state, .untracked)
        XCTAssertEqual(untracked.kinds, [.untracked])
        XCTAssertFalse(untracked.isTracked)
        XCTAssertNil(untracked.mode)
        XCTAssertNil(untracked.flags)
        XCTAssertNil(untracked.lastCommit)
        XCTAssertNil(untracked.ignoreRule)

        let ignored = try await service.load(root: root, path: "debug.log")
        XCTAssertEqual(ignored.state, .ignored)
        XCTAssertEqual(ignored.kinds, [.ignored])
        XCTAssertEqual(ignored.ignoreRule, FileInfo.IgnoreRule(source: ".gitignore", line: 2, pattern: "*.log"))

        let kept = try await service.load(root: root, path: "keep.log")    // 否定の規則で無視されない
        XCTAssertEqual(kept.state, .untracked)
        XCTAssertNil(kept.ignoreRule)
    }

    func testInfoOfFolderAndRepositoryWithoutCommits() async throws {
        try write("部品/a.swift", "a\n")
        let service = FileInfoService(runner: runner)
        let beforeCommit = try await service.load(root: root, path: "部品/a.swift")
        XCTAssertNil(beforeCommit.lastCommit)                       // まだコミットが無い
        XCTAssertEqual(beforeCommit.state, .untracked)

        try write("部品/b.swift", "b\n")
        try await commitAll("部品を追加")
        try write("部品/b.swift", "b2\n")
        try write("部品/c.swift", "c\n")
        let folder = try await service.load(root: root, path: "部品")
        XCTAssertTrue(folder.isDirectory)
        XCTAssertTrue(folder.isTracked)
        XCTAssertEqual(folder.state, .modified)
        XCTAssertEqual(folder.kinds, [.modified, .untracked])
        XCTAssertNil(folder.mode)
        XCTAssertNil(folder.flags)
        XCTAssertEqual(folder.lastCommit?.subject, "部品を追加")
    }

    func testInfoReadsLFSPointerStoredInIndex() async throws {
        // git-lfs が無くても判定できるよう、ポインタの中身をそのまま記録する。
        let pointer = "version https://git-lfs.github.com/spec/v1\noid sha256:\(String(repeating: "ab", count: 32))\nsize 2048\n"
        try write("画像/ロゴ.png", pointer)
        try await commitAll("ロゴ")
        let info = try await FileInfoService(runner: runner).load(root: root, path: "画像/ロゴ.png")
        XCTAssertEqual(info.lfsPointer?.size, 2048)
        XCTAssertTrue(info.isLFS)
    }

    func testToggleExecutableRoundTrip() async throws {
        try write("scripts/起動 する.sh", "#!/bin/sh\necho hi\n")
        try setPermissions("scripts/起動 する.sh", 0o644)
        try await commitAll("script")
        let service = FileInfoService(runner: runner)

        try await service.setExecutable(root: root, path: "scripts/起動 する.sh", true)
        let executable = try await service.load(root: root, path: "scripts/起動 する.sh")
        XCTAssertEqual(executable.mode, .executable)
        XCTAssertEqual(try permissions("scripts/起動 する.sh"), 0o755)
        // 索引と作業ツリーがそろっているので、作業ツリー側の変更は出ない（索引側だけ変わる）。
        let status = try await runner.run(["status", "--porcelain", "-z"], in: root)
        XCTAssertEqual(String(decoding: status.stdout, as: UTF8.self), "M  scripts/起動 する.sh\0")

        try await service.setExecutable(root: root, path: "scripts/起動 する.sh", false)
        let regular = try await service.load(root: root, path: "scripts/起動 する.sh")
        XCTAssertEqual(regular.mode, .regular)
        XCTAssertEqual(try permissions("scripts/起動 する.sh"), 0o644)
        XCTAssertEqual(regular.state, .clean)
    }

    func testToggleFlagsRoundTrip() async throws {
        try write("設定/ローカル 設定.json", "{}\n")
        try await commitAll("settings")
        let service = FileInfoService(runner: runner)
        let path = "設定/ローカル 設定.json"

        try await service.setAssumeUnchanged(root: root, path: path, true)
        var info = try await service.load(root: root, path: path)
        XCTAssertEqual(info.flags, FileInfo.Flags(assumeUnchanged: true, skipWorktree: false))

        try await service.setSkipWorktree(root: root, path: path, true)
        info = try await service.load(root: root, path: path)
        XCTAssertEqual(info.flags, FileInfo.Flags(assumeUnchanged: true, skipWorktree: true))

        try await service.setAssumeUnchanged(root: root, path: path, false)
        try await service.setSkipWorktree(root: root, path: path, false)
        info = try await service.load(root: root, path: path)
        XCTAssertEqual(info.flags, FileInfo.Flags(assumeUnchanged: false, skipWorktree: false))

        do {
            try await service.setSkipWorktree(root: root, path: "", true)
            XCTFail("空のパスは断られるはず")
        } catch is ToolsInputError {}
    }

    func testInfoOfSymlink() async throws {
        try write("target.txt", "t\n")
        try FileManager.default.createSymbolicLink(
            atPath: (root as NSString).appendingPathComponent("リンク"), withDestinationPath: "target.txt"
        )
        try await commitAll("link")
        let info = try await FileInfoService(runner: runner).load(root: root, path: "リンク")
        XCTAssertEqual(info.mode, .symlink)
        XCTAssertFalse(info.isDirectory)
        XCTAssertNil(info.lfsPointer)
    }
}
