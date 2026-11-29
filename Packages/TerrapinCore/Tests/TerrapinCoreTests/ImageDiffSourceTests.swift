import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 一時フォルダに本物のリポジトリを作って `ImageDiffSource` を確かめるテスト。名前はすべて架空。
final class ImageDiffSourceTests: XCTestCase {
    private var root = ""
    private var runner: GitRunner!
    private var source: ImageDiffSource!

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
        source = ImageDiffSource(runner: runner)

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        let repo = base.appendingPathComponent("サンプル 店舗")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        root = PathKey.normalize(repo)
        try await runner.run(["init", "-b", "main"], in: root)
    }

    override func tearDown() async throws {
        if !root.isEmpty {
            try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent)
        }
    }

    // MARK: - 道具

    private func write(_ relativePath: String, _ data: Data) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func git(_ arguments: [String]) async throws {
        try await runner.run(arguments, in: root)
    }

    private func commitAll(_ message: String) async throws -> String {
        try await git(["add", "-A"])
        try await git(["commit", "-m", message])
        let result = try await runner.run(["rev-parse", "HEAD"], in: root)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 単色の PNG を、その場でバイト列として作る（無圧縮の zlib）。
    static func png(width: Int, height: Int, red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) -> Data {
        func be32(_ value: UInt32) -> [UInt8] {
            [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
        }
        func crc32(_ bytes: [UInt8]) -> UInt32 {
            var crc: UInt32 = 0xFFFF_FFFF
            for byte in bytes {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
            }
            return ~crc
        }
        func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
            let typed = Array(type.utf8) + body
            return be32(UInt32(body.count)) + typed + be32(crc32(typed))
        }
        var raw: [UInt8] = []
        for _ in 0..<height {
            raw.append(0)   // フィルターなし
            for _ in 0..<width { raw += [red, green, blue, alpha] }
        }
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in raw {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        // 保存のみのブロック（1 つ 65535 バイトまで）
        var zlib: [UInt8] = [0x78, 0x01]
        var offset = 0
        repeat {
            let count = min(65535, raw.count - offset)
            let isLast: UInt8 = offset + count >= raw.count ? 1 : 0
            zlib += [isLast, UInt8(count & 0xFF), UInt8(count >> 8), UInt8(~count & 0xFF), UInt8((~count >> 8) & 0xFF)]
            zlib += raw[offset..<offset + count]
            offset += count
        } while offset < raw.count
        zlib += be32(b << 16 | a)

        let header = be32(UInt32(width)) + be32(UInt32(height)) + [8, 6, 0, 0, 0]
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        bytes += chunk("IHDR", header) + chunk("IDAT", zlib) + chunk("IEND", [])
        return Data(bytes)
    }

    private let red = ImageDiffSourceTests.png(width: 4, height: 3, red: 255, green: 0, blue: 0)
    private let blue = ImageDiffSourceTests.png(width: 4, height: 3, red: 0, green: 0, blue: 255)
    private let green = ImageDiffSourceTests.png(width: 6, height: 2, red: 0, green: 200, blue: 0)

    // MARK: - 判定

    func testPngHelperMakesPngSignature() {
        XCTAssertEqual(Array(red.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        XCTAssertNotEqual(red, blue)
    }

    func testIsImagePath() {
        for name in ["a.png", "dir/b.JPG", "c.jpeg", "d.gif", "e.tiff", "f.bmp", "g.heic", "h.webp", "写真/アイコン 1.ICO"] {
            XCTAssertTrue(ImageDiffSource.isImagePath(name), name)
        }
        for name in ["a.txt", "png", ".png", "dir.png/readme", "a.png.bak", "b.svg", "c.tif", ""] {
            XCTAssertFalse(ImageDiffSource.isImagePath(name), name)
        }
    }

    // MARK: - 作業ツリー

    func testWorkingTreeModifiedComparesIndexWithFile() async throws {
        try write("assets/logo.png", red)
        _ = try await commitAll("初回")
        try write("assets/logo.png", blue)

        let pair = try await source.workingTree(root: root, path: "assets/logo.png")
        XCTAssertEqual(pair.kind, .modified)
        XCTAssertEqual(pair.before, .image(red))
        XCTAssertEqual(pair.after, .image(blue))
        XCTAssertEqual(pair.beforePath, "assets/logo.png")
        XCTAssertEqual(pair.afterPath, "assets/logo.png")
    }

    func testWorkingTreeAgainstIndexSeesStagedContentNotHead() async throws {
        try write("a.png", red)
        _ = try await commitAll("初回")
        try write("a.png", blue)
        try await git(["add", "a.png"])
        try write("a.png", green)

        let againstIndex = try await source.workingTree(root: root, path: "a.png")
        XCTAssertEqual(againstIndex.before, .image(blue))
        XCTAssertEqual(againstIndex.after, .image(green))

        let againstHead = try await source.workingTree(root: root, path: "a.png", against: .head)
        XCTAssertEqual(againstHead.before, .image(red))
        XCTAssertEqual(againstHead.after, .image(green))
    }

    func testWorkingTreeUntrackedIsAdded() async throws {
        try write("keep.txt", Data("x".utf8))
        _ = try await commitAll("初回")
        try write("新規/ロゴ 案.png", green)

        let pair = try await source.workingTree(root: root, path: "新規/ロゴ 案.png")
        XCTAssertEqual(pair.kind, .added)
        XCTAssertEqual(pair.before, .absent)
        XCTAssertEqual(pair.after, .image(green))
        XCTAssertNil(pair.beforePath)
        XCTAssertEqual(pair.afterPath, "新規/ロゴ 案.png")
    }

    func testWorkingTreeDeletedIsDeleted() async throws {
        try write("old.png", red)
        _ = try await commitAll("初回")
        try FileManager.default.removeItem(atPath: root + "/old.png")

        let pair = try await source.workingTree(root: root, path: "old.png")
        XCTAssertEqual(pair.kind, .deleted)
        XCTAssertEqual(pair.before, .image(red))
        XCTAssertEqual(pair.after, .absent)
        XCTAssertNil(pair.afterPath)
    }

    func testWorkingTreeBeforeFirstCommitAgainstHeadIsAdded() async throws {
        try write("first.png", red)
        let pair = try await source.workingTree(root: root, path: "first.png", against: .head)
        XCTAssertEqual(pair.kind, .added)
        XCTAssertEqual(pair.after, .image(red))
    }

    func testWorkingTreeRenameUsesOldPathForBefore() async throws {
        try write("img/商品 写真.png", red)
        _ = try await commitAll("初回")
        try FileManager.default.moveItem(atPath: root + "/img/商品 写真.png", toPath: root + "/img/商品 写真 改.png")
        try write("img/商品 写真 改.png", blue)

        let pair = try await source.workingTree(root: root, path: "img/商品 写真 改.png", oldPath: "img/商品 写真.png")
        XCTAssertEqual(pair.kind, .renamed)
        XCTAssertEqual(pair.beforePath, "img/商品 写真.png")
        XCTAssertEqual(pair.afterPath, "img/商品 写真 改.png")
        XCTAssertEqual(pair.before, .image(red))
        XCTAssertEqual(pair.after, .image(blue))
    }

    func testWorkingTreeDirectoryIsNotAFile() async throws {
        try write("folder.png/inner.txt", Data("x".utf8))
        do {
            _ = try await source.workingTree(root: root, path: "folder.png")
            XCTFail("ディレクトリは断られるはず")
        } catch {
            XCTAssertEqual(error as? ImageDiffError, .notAFile(path: "folder.png"))
        }
    }

    func testWorkingTreeMissingEverywhereThrowsNotFound() async throws {
        try write("keep.txt", Data("x".utf8))
        _ = try await commitAll("初回")
        do {
            _ = try await source.workingTree(root: root, path: "none.png")
            XCTFail("どちらにも無いときは失敗するはず")
        } catch {
            XCTAssertEqual(error as? ImageDiffError, .notFound(path: "none.png"))
        }
    }

    // MARK: - ステージ済み

    func testStagedModified() async throws {
        try write("a.png", red)
        _ = try await commitAll("初回")
        try write("a.png", blue)
        try await git(["add", "a.png"])
        try write("a.png", green)   // 作業ツリーの変更は混ざらない

        let pair = try await source.staged(root: root, path: "a.png")
        XCTAssertEqual(pair.kind, .modified)
        XCTAssertEqual(pair.before, .image(red))
        XCTAssertEqual(pair.after, .image(blue))
    }

    func testStagedAddedBeforeFirstCommit() async throws {
        try write("a.png", red)
        try await git(["add", "a.png"])
        let pair = try await source.staged(root: root, path: "a.png")
        XCTAssertEqual(pair.kind, .added)
        XCTAssertEqual(pair.after, .image(red))
    }

    func testStagedDeleted() async throws {
        try write("a.png", red)
        _ = try await commitAll("初回")
        try await git(["rm", "a.png"])
        let pair = try await source.staged(root: root, path: "a.png")
        XCTAssertEqual(pair.kind, .deleted)
        XCTAssertEqual(pair.before, .image(red))
    }

    func testStagedRename() async throws {
        try write("写真/before name.png", red)
        _ = try await commitAll("初回")
        try await git(["mv", "写真/before name.png", "写真/after name.png"])
        let pair = try await source.staged(root: root, path: "写真/after name.png", oldPath: "写真/before name.png")
        XCTAssertEqual(pair.kind, .renamed)
        XCTAssertEqual(pair.before, .image(red))
        XCTAssertEqual(pair.after, .image(red))
        XCTAssertEqual(pair.beforePath, "写真/before name.png")
    }

    // MARK: - コミット

    func testCommitModifiedAddedDeleted() async throws {
        try write("a.png", red)
        try write("gone.png", green)
        let first = try await commitAll("初回")
        try write("a.png", blue)
        try write("b.png", green)
        try FileManager.default.removeItem(atPath: root + "/gone.png")
        let second = try await commitAll("2 回目")

        let modified = try await source.commit(root: root, commit: second, path: "a.png")
        XCTAssertEqual(modified.kind, .modified)
        XCTAssertEqual(modified.before, .image(red))
        XCTAssertEqual(modified.after, .image(blue))

        let added = try await source.commit(root: root, commit: second, path: "b.png")
        XCTAssertEqual(added.kind, .added)

        let deleted = try await source.commit(root: root, commit: "HEAD", path: "gone.png")
        XCTAssertEqual(deleted.kind, .deleted)
        XCTAssertEqual(deleted.before, .image(green))

        // 最初のコミットには親が無いので、すべて追加になる。
        let root1 = try await source.commit(root: root, commit: first, path: "a.png")
        XCTAssertEqual(root1.kind, .added)
        XCTAssertEqual(root1.after, .image(red))
    }

    func testCommitRenameWithJapaneseAndSpaces() async throws {
        try write("画像/春 の 景色.png", red)
        _ = try await commitAll("初回")
        try await git(["mv", "画像/春 の 景色.png", "画像/夏 の 景色.png"])
        let second = try await commitAll("名前変更")

        let pair = try await source.commit(root: root, commit: second, path: "画像/夏 の 景色.png", oldPath: "画像/春 の 景色.png")
        XCTAssertEqual(pair.kind, .renamed)
        XCTAssertEqual(pair.before, .image(red))
        XCTAssertEqual(pair.after, .image(red))
    }

    func testCommitUnknownRevision() async throws {
        try write("a.png", red)
        _ = try await commitAll("初回")
        do {
            _ = try await source.commit(root: root, commit: "no-such-branch", path: "a.png")
            XCTFail("見つからないコミットは失敗するはず")
        } catch {
            XCTAssertEqual(error as? ImageDiffError, .unknownRevision("no-such-branch"))
        }
        do {
            _ = try await source.commit(root: root, commit: "--all", path: "a.png")
            XCTFail("オプションに見える名前も、名前として扱われて失敗するはず")
        } catch {
            XCTAssertEqual(error as? ImageDiffError, .unknownRevision("--all"))
        }
    }

    // MARK: - 2 つのコミットの比較

    func testCompareTwoCommits() async throws {
        try write("a.png", red)
        let first = try await commitAll("初回")
        try write("a.png", blue)
        _ = try await commitAll("2 回目")
        try write("a.png", green)
        let third = try await commitAll("3 回目")

        let pair = try await source.compare(root: root, from: first, to: third, path: "a.png")
        XCTAssertEqual(pair.kind, .modified)
        XCTAssertEqual(pair.before, .image(red))
        XCTAssertEqual(pair.after, .image(green))

        let reversed = try await source.compare(root: root, from: "HEAD", to: "HEAD~2", path: "a.png")
        XCTAssertEqual(reversed.before, .image(green))
        XCTAssertEqual(reversed.after, .image(red))
    }

    func testCompareRenameAcrossCommits() async throws {
        try write("one.png", red)
        let first = try await commitAll("初回")
        try await git(["mv", "one.png", "two.png"])
        let second = try await commitAll("名前変更")
        let pair = try await source.compare(root: root, from: first, to: second, path: "two.png", oldPath: "one.png")
        XCTAssertEqual(pair.kind, .renamed)
    }

    // MARK: - LFS・大きさ

    func testLFSPointerIsReportedAsPointer() async throws {
        let pointerText = "version https://git-lfs.github.com/spec/v1\noid sha256:" + String(repeating: "ab", count: 32) + "\nsize 123456\n"
        try write("big.png", Data(pointerText.utf8))
        _ = try await commitAll("初回")

        let committed = try await source.commit(root: root, commit: "HEAD", path: "big.png")
        guard case .lfsPointer(let pointer) = committed.after else {
            return XCTFail("ポインタと分かるはず: \(committed.after)")
        }
        XCTAssertEqual(pointer.oidType, "sha256")
        XCTAssertEqual(pointer.size, 123456)

        let working = try await source.workingTree(root: root, path: "big.png")
        if case .lfsPointer = working.after {} else { XCTFail("作業ツリーのポインタも分かるはず") }
    }

    func testTooLargeIsNotRead() async throws {
        try write("a.png", red)
        _ = try await commitAll("初回")
        try write("a.png", blue)
        let small = ImageDiffSource(runner: runner, maximumBytes: 10)

        let working = try await small.workingTree(root: root, path: "a.png")
        XCTAssertEqual(working.before, .tooLarge(byteCount: Int64(red.count), limit: 10))
        XCTAssertEqual(working.after, .tooLarge(byteCount: Int64(blue.count), limit: 10))

        let committed = try await small.commit(root: root, commit: "HEAD", path: "a.png")
        XCTAssertEqual(committed.after, .tooLarge(byteCount: Int64(red.count), limit: 10))
        XCTAssertNil(committed.after.imageData)
    }

    func testDefaultLimitIs50MB() {
        XCTAssertEqual(ImageDiffSource.defaultMaximumBytes, 50 * 1024 * 1024)
    }

    func testBinaryBytesSurviveExactly() async throws {
        // 改行コードや NUL を含んでも 1 バイトも変わらない。
        var bytes = Data((0...255).map { UInt8($0) })
        bytes.append(contentsOf: [0x0D, 0x0A, 0x00, 0x0A])
        try write("raw.png", bytes)
        _ = try await commitAll("初回")
        let pair = try await source.commit(root: root, commit: "HEAD", path: "raw.png")
        XCTAssertEqual(pair.after, .image(bytes))
    }
}
