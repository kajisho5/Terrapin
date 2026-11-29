import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 差分のオプション（空白の扱い・文脈の行数）と、画像の比較の文言のテスト。名前はすべて架空。
final class DiffOptionsTests: XCTestCase {
    func testStandardAddsNoArguments() {
        XCTAssertEqual(DiffOptions.standard.arguments, [])
        XCTAssertEqual(DiffOptions().arguments, [])
        XCTAssertFalse(DiffOptions.standard.ignoresWhitespace)
    }

    func testWhitespaceArguments() {
        XCTAssertEqual(DiffOptions(whitespace: .ignoreAll).arguments, ["-w"])
        XCTAssertEqual(DiffOptions(whitespace: .ignoreAmount).arguments, ["-b"])
        XCTAssertEqual(DiffOptions(whitespace: .ignoreAtEndOfLine).arguments, ["--ignore-space-at-eol"])
        XCTAssertTrue(DiffOptions(whitespace: .ignoreAmount).ignoresWhitespace)
    }

    func testContextArguments() {
        XCTAssertEqual(DiffOptions(contextLines: 0).arguments, ["--unified=0"])
        XCTAssertEqual(DiffOptions(whitespace: .ignoreAll, contextLines: 10).arguments, ["-w", "--unified=10"])
        var options = DiffOptions(contextLines: 5)
        options.contextLines = nil
        XCTAssertEqual(options, .standard)
    }

    // MARK: - 画像の比較の文言

    func testShowsImageByExtension() {
        XCTAssertTrue(ImageDiffDisplay.showsImage(for: FileDiff(oldPath: nil, newPath: "assets/ロゴ.PNG", kind: .binary)))
        XCTAssertTrue(ImageDiffDisplay.showsImage(for: FileDiff(oldPath: "icon.jpg", newPath: nil, kind: .binary)))
        XCTAssertTrue(ImageDiffDisplay.showsImage(for: FileDiff(oldPath: "icon.gif", newPath: "icon.bin", kind: .renamed)))
        XCTAssertFalse(ImageDiffDisplay.showsImage(for: FileDiff(oldPath: "a.swift", newPath: "a.swift", kind: .modified)))
    }

    func testSourcePaths() {
        let renamed = ImageDiffDisplay.sourcePaths(for: FileDiff(oldPath: "old/ロゴ.png", newPath: "new/ロゴ.png", kind: .binary))
        XCTAssertEqual(renamed.path, "new/ロゴ.png")
        XCTAssertEqual(renamed.oldPath, "old/ロゴ.png")
        let modified = ImageDiffDisplay.sourcePaths(for: FileDiff(oldPath: "a.png", newPath: "a.png", kind: .binary))
        XCTAssertEqual(modified.path, "a.png")
        XCTAssertNil(modified.oldPath)
        let deleted = ImageDiffDisplay.sourcePaths(for: FileDiff(oldPath: "gone.png", newPath: nil, kind: .binary))
        XCTAssertEqual(deleted.path, "gone.png")
        XCTAssertNil(deleted.oldPath)
        let added = ImageDiffDisplay.sourcePaths(for: FileDiff(oldPath: nil, newPath: "new.png", kind: .binary))
        XCTAssertEqual(added.path, "new.png")
        XCTAssertNil(added.oldPath)
    }

    func testUnavailableNotes() throws {
        XCTAssertNil(ImageDiffDisplay.unavailableNote(.absent))
        XCTAssertNil(ImageDiffDisplay.unavailableNote(.image(Data([1, 2]))))
        let pointer = try XCTUnwrap(LFSPointer.parse(Data(
            "version https://git-lfs.github.com/spec/v1\noid sha256:\(String(repeating: "a", count: 64))\nsize 2500000\n".utf8
        )))
        XCTAssertEqual(
            ImageDiffDisplay.unavailableNote(.lfsPointer(pointer)),
            "Git LFS のポインタファイルです。実体（2.5 MB）がこの Mac に取り出されていないため、画像を表示できません。"
        )
        XCTAssertEqual(
            ImageDiffDisplay.unavailableNote(.tooLarge(byteCount: 60_000_000, limit: 50_000_000)),
            "ファイルが大きすぎるため読み込みません（60 MB、上限は 50 MB）。"
        )
        let pair = ImageDiffPair(beforePath: "a.png", afterPath: "a.png", before: .image(Data([1])), after: .lfsPointer(pointer))
        XCTAssertTrue(ImageDiffDisplay.hasUnavailableSide(pair))
        XCTAssertFalse(ImageDiffDisplay.hasUnavailableSide(
            ImageDiffPair(beforePath: nil, afterPath: "a.png", before: .absent, after: .image(Data([1])))
        ))
    }

    func testByteText() {
        XCTAssertEqual(ImageDiffDisplay.byteText(0), "0 バイト")
        XCTAssertEqual(ImageDiffDisplay.byteText(999), "999 バイト")
        XCTAssertEqual(ImageDiffDisplay.byteText(1000), "1 KB")
        XCTAssertEqual(ImageDiffDisplay.byteText(12_345), "12.3 KB")
        XCTAssertEqual(ImageDiffDisplay.byteText(999_960), "1 MB")
        XCTAssertEqual(ImageDiffDisplay.byteText(4_500_000_000), "4.5 GB")
    }

    func testErrorMessages() {
        XCTAssertEqual(ImageDiffDisplay.message(for: .unknownRevision("feature/なし")), "コミット「feature/なし」が見つかりません。")
        XCTAssertEqual(
            ImageDiffDisplay.message(for: .unreadable(path: "img/a.png", reason: "権限がありません")),
            "「img/a.png」を読み込めません: 権限がありません"
        )
    }
}

/// 一時フォルダに本物のリポジトリを作り、`DiffService` にオプションを渡したときの出力を確かめる。
final class DiffOptionsIntegrationTests: XCTestCase {
    private var root = ""
    private var runner: GitRunner!
    private var service: DiffService!

    override func setUp() async throws {
        guard let git = GitBinaryLocator().locate() ?? ["/usr/bin/git", "/bin/git"].first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("git が見つからない")
        }
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_AUTHOR_NAME"] = "Test User"
        environment["GIT_AUTHOR_EMAIL"] = "test@example.invalid"
        environment["GIT_COMMITTER_NAME"] = "Test User"
        environment["GIT_COMMITTER_EMAIL"] = "test@example.invalid"
        runner = GitRunner(gitPath: git, environment: environment)
        service = DiffService(runner: runner)

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        let repo = base.appendingPathComponent("サンプル 菓子店")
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

    /// 変更された行（追加・削除）の本文。
    private func changedTexts(_ diffs: [FileDiff]) -> [String] {
        diffs.flatMap(\.hunks).flatMap(\.lines).filter { $0.kind != .context }.map(\.text)
    }

    /// 1 行目は行末に空白を足し、2 行目は空白の量を変え、3 行目は空白を足し、4 行目は中身を変える。
    private func makeWhitespaceChanges() async throws {
        try write("menu.txt", "cake\nsweet tart\nshortbread\npudding\n")
        try await commitAll("first")
        try write("menu.txt", "cake  \nsweet    tart\nshort bread\npudding cup\n")
    }

    func testDefaultIsUnchanged() async throws {
        try await makeWhitespaceChanges()
        let plain = try await service.unstagedDiff(root: root)
        let standard = try await service.unstagedDiff(root: root, options: .standard)
        XCTAssertEqual(plain, standard)
        XCTAssertEqual(changedTexts(plain), [
            "cake", "sweet tart", "shortbread", "pudding",
            "cake  ", "sweet    tart", "short bread", "pudding cup",
        ])
    }

    func testIgnoreSpaceAtEndOfLine() async throws {
        try await makeWhitespaceChanges()
        let diffs = try await service.unstagedDiff(root: root, options: DiffOptions(whitespace: .ignoreAtEndOfLine))
        XCTAssertEqual(changedTexts(diffs), ["sweet tart", "shortbread", "pudding", "sweet    tart", "short bread", "pudding cup"])
    }

    func testIgnoreAmount() async throws {
        try await makeWhitespaceChanges()
        let diffs = try await service.unstagedDiff(root: root, options: DiffOptions(whitespace: .ignoreAmount))
        XCTAssertEqual(changedTexts(diffs), ["shortbread", "pudding", "short bread", "pudding cup"])
    }

    func testIgnoreAll() async throws {
        try await makeWhitespaceChanges()
        let diffs = try await service.unstagedDiff(root: root, options: DiffOptions(whitespace: .ignoreAll))
        XCTAssertEqual(changedTexts(diffs), ["pudding", "pudding cup"])
        // 無視した行は文脈として残る。
        let context = diffs.flatMap(\.hunks).flatMap(\.lines).filter { $0.kind == .context }.map(\.text)
        XCTAssertEqual(context, ["cake  ", "sweet    tart", "short bread"])
    }

    func testWhitespaceOnlyChangeIsOmitted() async throws {
        try write("notes.txt", "alpha\nbeta\n")
        try await commitAll("first")
        try write("notes.txt", "alpha \n  beta\n")
        // 空白だけが変わったファイルは、git が何も出さないので一覧から消える。
        let diffs = try await service.diffAgainstHead(root: root, path: "notes.txt", options: DiffOptions(whitespace: .ignoreAll))
        XCTAssertEqual(diffs, [])
        let plain = try await service.diffAgainstHead(root: root, path: "notes.txt")
        XCTAssertEqual(plain.count, 1)
        let staged = try await service.stagedDiff(root: root, options: DiffOptions(whitespace: .ignoreAll))
        XCTAssertEqual(staged, [])
    }

    func testContextLines() async throws {
        let original = (1...20).map { "line \($0)\n" }.joined()
        try write("list.txt", original)
        try await commitAll("first")
        try write("list.txt", original.replacingOccurrences(of: "line 10\n", with: "line ten\n"))

        let standard = try await service.diffAgainstHead(root: root, path: "list.txt")
        XCTAssertEqual(standard.first?.hunks.first?.lines.count, 3 + 2 + 3)

        let none = try await service.diffAgainstHead(root: root, path: "list.txt", options: DiffOptions(contextLines: 0))
        let hunk = try XCTUnwrap(none.first?.hunks.first)
        XCTAssertEqual(hunk.lines.map(\.kind), [.deleted, .added])
        XCTAssertEqual(hunk.oldStart, 10)
        XCTAssertEqual(hunk.oldCount, 1)
        XCTAssertEqual(hunk.newStart, 10)
        XCTAssertEqual(hunk.newCount, 1)

        let wide = try await service.diffAgainstHead(root: root, path: "list.txt", options: DiffOptions(contextLines: 100))
        XCTAssertEqual(wide.first?.hunks.count, 1)
        XCTAssertEqual(wide.first?.hunks.first?.lines.count, 21)
    }

    func testCommitAndCompareTakeOptions() async throws {
        try write("menu.txt", "cake\nsweet tart\n")
        try await commitAll("first")
        try write("menu.txt", "cake\nsweet  tart\n")
        try await commitAll("second")
        try write("menu.txt", "cake\nsweet  tart\nmacaron\n")
        try await commitAll("third")

        let commitPlain = try await service.commitDiff(root: root, commit: "HEAD~1")
        XCTAssertEqual(changedTexts(commitPlain), ["sweet tart", "sweet  tart"])
        let commitIgnoring = try await service.commitDiff(root: root, commit: "HEAD~1", options: DiffOptions(whitespace: .ignoreAmount))
        XCTAssertEqual(commitIgnoring, [])

        let compareIgnoring = try await service.compareDiff(
            root: root, base: "HEAD~2", target: "HEAD", options: DiffOptions(whitespace: .ignoreAll, contextLines: 0)
        )
        XCTAssertEqual(compareIgnoring.first?.hunks.first?.lines.map(\.text), ["macaron"])
        XCTAssertEqual(compareIgnoring.first?.hunks.first?.lines.map(\.kind), [.added])
    }
}
