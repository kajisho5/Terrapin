import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 一時フォルダに本物のリポジトリを作り、競合を 3 者比較で解決できるかを確かめるテスト。名前はすべて架空。
final class MergeEditorIntegrationTests: XCTestCase {
    private var base = ""
    private var root = ""
    private var runner: GitRunner!
    private var sut: MergeEditorService!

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

        let baseURL = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        let repo = baseURL.appendingPathComponent("サンプル 書店")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        root = PathKey.normalize(repo)
        base = (root as NSString).deletingLastPathComponent
        try await runner.run(["init", "-q", "-b", "main"], in: root)
        try await runner.run(["config", "core.autocrlf", "false"], in: root)
        sut = MergeEditorService(root: root, runner: runner)
    }

    override func tearDown() async throws {
        if !base.isEmpty { try? FileManager.default.removeItem(atPath: base) }
    }

    // MARK: - 準備

    private func write(_ path: String, _ data: Data) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func write(_ path: String, _ text: String) throws {
        try write(path, Data(text.utf8))
    }

    private func read(_ path: String) throws -> String {
        String(decoding: try Data(contentsOf: URL(fileURLWithPath: root).appendingPathComponent(path)), as: UTF8.self)
    }

    @discardableResult
    private func git(_ arguments: [String]) async throws -> String {
        let result = try await runner.run(arguments, in: root)
        return String(decoding: result.stdout, as: UTF8.self)
    }

    private func commitAll(_ message: String) async throws {
        try await git(["add", "-A"])
        try await git(["commit", "-q", "-m", message])
    }

    /// base → 相手側（feature）と自分側（main）で別々に変え、main に feature をマージして競合させる。
    /// - Parameters: 各値が nil ならそのファイルを消す。
    private func makeConflict(path: String, base: Data, ours: Data?, theirs: Data?) async throws {
        try write(path, base)
        try await commitAll("基準")
        try await git(["checkout", "-q", "-b", "feature"])
        if let theirs { try write(path, theirs) } else { try await git(["rm", "-q", "--", path]) }
        try await commitAll("相手側の変更")
        try await git(["checkout", "-q", "main"])
        if let ours { try write(path, ours) } else { try await git(["rm", "-q", "--", path]) }
        try await commitAll("自分側の変更")
        do {
            try await git(["merge", "--no-edit", "feature"])
            XCTFail("競合しなかった")
        } catch let error as GitError {
            XCTAssertNotEqual(error.exitCode, 0)
        }
    }

    private func makeConflict(path: String, base: String, ours: String?, theirs: String?) async throws {
        try await makeConflict(path: path, base: Data(base.utf8), ours: ours.map { Data($0.utf8) }, theirs: theirs.map { Data($0.utf8) })
    }

    private func assertConflicted(_ expected: [String], file: StaticString = #filePath, line: UInt = #line) async throws {
        let paths = try await HistoryOperations(root: root, runner: runner).conflictedPaths()
        XCTAssertEqual(paths, expected, file: file, line: line)
    }

    // MARK: - テスト

    func testResolveTwoConflictsAndMarkResolved() async throws {
        let baseText = "見出し\none\ntwo\nthree\nfour\nfive\nsix\nseven\n"
        let ours = "見出し\nONE-ours\ntwo\nthree\nfour\nfive\nsix\nSEVEN-ours\n"
        let theirs = "見出し\nONE-theirs\ntwo\nthree\nfour\nfive\nsix\nSEVEN-theirs\n"
        try await makeConflict(path: "docs/在庫 メモ.txt", base: baseText, ours: ours, theirs: theirs)
        try await assertConflicted(["docs/在庫 メモ.txt"])

        let session = try await sut.load(path: "docs/在庫 メモ.txt")
        XCTAssertEqual(session.sources, MergeSources(base: baseText, ours: ours, theirs: theirs))
        XCTAssertEqual(session.document.conflictCount, 2)
        XCTAssertEqual(session.document.conflicts[0], MergeConflictBlock(ours: ["ONE-ours\n"], base: ["one\n"], theirs: ["ONE-theirs\n"]))
        XCTAssertEqual(session.document.markerSize, 7)
        // 未解決のまま組み立てたものは、作業ツリーの印つきの内容と同じ形になる。
        XCTAssertEqual(MergeText.conflictMarkerLines(in: try MergeText.compose(session.document, choices: session.document.initialChoices)).count, 8)

        try await sut.save(path: session.path, document: session.document, choices: [.ours, .theirsThenOurs])
        XCTAssertEqual(try read("docs/在庫 メモ.txt"), "見出し\nONE-ours\ntwo\nthree\nfour\nfive\nsix\nSEVEN-theirs\nSEVEN-ours\n")
        try await assertConflicted([])
        let status = try await git(["status", "--porcelain=v1"])
        XCTAssertTrue(status.hasPrefix("M  "), status)
        // 解決したら、もう開けない。
        do {
            _ = try await sut.load(path: "docs/在庫 メモ.txt")
            XCTFail("解決済みのファイルを開けてしまった")
        } catch let error as MergeEditorError {
            XCTAssertEqual(error, .notConflicted(path: "docs/在庫 メモ.txt"))
        }
    }

    func testCRLFAndMissingTrailingNewlineArePreserved() async throws {
        try await makeConflict(path: "a.txt", base: "a\r\nb", ours: "a\r\nX", theirs: "a\r\nY\r\n")
        let session = try await sut.load(path: "a.txt")
        XCTAssertEqual(session.document.lineEnding, .crlf)
        XCTAssertEqual(try MergeText.compose(session.document, choices: [.ours]), "a\r\nX")
        XCTAssertEqual(try MergeText.compose(session.document, choices: [.theirs]), "a\r\nY\r\n")
        XCTAssertEqual(try MergeText.compose(session.document, choices: [.oursThenTheirs]), "a\r\nX\r\nY\r\n")
        try await sut.save(path: "a.txt", document: session.document, choices: [.ours])
        XCTAssertEqual(try read("a.txt"), "a\r\nX")
        try await assertConflicted([])
    }

    func testMarkerLikeContentUsesLongerMarkers() async throws {
        let baseText = "<<<<<<< ours\n=======\nvalue = 1\n>>>>>>> theirs\n"
        let ours = "<<<<<<< ours\n=======\nvalue = 2\n>>>>>>> theirs\n"
        let theirs = "<<<<<<< ours\n=======\nvalue = 3\n>>>>>>> theirs\n"
        try await makeConflict(path: "sample.conf", base: baseText, ours: ours, theirs: theirs)
        let session = try await sut.load(path: "sample.conf")
        XCTAssertEqual(session.document.markerSize, 8)
        XCTAssertEqual(session.document.conflicts, [MergeConflictBlock(ours: ["value = 2\n"], base: ["value = 1\n"], theirs: ["value = 3\n"])])
        XCTAssertEqual(try MergeText.compose(session.document, choices: [.theirs]), theirs)
    }

    func testSaveRefusesUnresolved() async throws {
        try await makeConflict(path: "a.txt", base: "a\n", ours: "b\n", theirs: "c\n")
        let session = try await sut.load(path: "a.txt")
        do {
            try await sut.save(path: "a.txt", document: session.document, choices: session.document.initialChoices)
            XCTFail("未解決のまま保存できてしまった")
        } catch let error as MergeEditorError {
            XCTAssertEqual(error, .unresolvedConflicts(count: 1))
        }
        try await assertConflicted(["a.txt"])
    }

    func testSaveEditedChecksMarkers() async throws {
        try await makeConflict(path: "a.txt", base: "a\n", ours: "b\n", theirs: "c\n")
        let session = try await sut.load(path: "a.txt")
        let marked = try MergeText.compose(session.document, choices: [.unresolved])
        do {
            try await sut.saveEdited(path: "a.txt", text: marked, allowConflictMarkers: false)
            XCTFail("印が残ったまま保存できてしまった")
        } catch let error as MergeEditorError {
            XCTAssertEqual(error, .conflictMarkersRemain(lines: [1, 3, 5, 7]))
        }
        try await assertConflicted(["a.txt"])

        try await sut.saveEdited(path: "a.txt", text: "手で直した\n", allowConflictMarkers: false)
        XCTAssertEqual(try read("a.txt"), "手で直した\n")
        try await assertConflicted([])
    }

    func testSaveEditedWithMarkersWhenAllowed() async throws {
        try await makeConflict(path: "a.txt", base: "a\n", ours: "b\n", theirs: "c\n")
        try await sut.saveEdited(path: "a.txt", text: "x\n=======\ny\n", allowConflictMarkers: true)
        XCTAssertEqual(try read("a.txt"), "x\n=======\ny\n")
        try await assertConflicted([])
    }

    func testSaveRefusesWhenAlreadyResolved() async throws {
        try await makeConflict(path: "a.txt", base: "a\n", ours: "b\n", theirs: "c\n")
        let session = try await sut.load(path: "a.txt")
        try await HistoryOperations(root: root, runner: runner).takeSide(.theirs, path: "a.txt")
        do {
            try await sut.save(path: "a.txt", document: session.document, choices: [.ours])
            XCTFail("解決済みのファイルを上書きできてしまった")
        } catch let error as MergeEditorError {
            XCTAssertEqual(error, .notConflicted(path: "a.txt"))
        }
        XCTAssertEqual(try read("a.txt"), "c\n")
    }

    func testExecutableBitIsKept() async throws {
        try await makeConflict(path: "run.sh", base: "echo a\n", ours: "echo b\n", theirs: "echo c\n")
        let url = URL(fileURLWithPath: root).appendingPathComponent("run.sh")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        let session = try await sut.load(path: "run.sh")
        try await sut.save(path: "run.sh", document: session.document, choices: [.ours])
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o755)
    }

    func testAddAddConflictHasNoBase() async throws {
        try write("keep.txt", "k\n")
        try await commitAll("基準")
        try await git(["checkout", "-q", "-b", "feature"])
        try write("new.txt", "theirs\n")
        try await commitAll("相手側で追加")
        try await git(["checkout", "-q", "main"])
        try write("new.txt", "ours\n")
        try await commitAll("自分側で追加")
        do {
            try await git(["merge", "--no-edit", "feature"])
            XCTFail("競合しなかった")
        } catch is GitError {}
        let session = try await sut.load(path: "new.txt")
        XCTAssertNil(session.sources.base)
        XCTAssertEqual(session.document.conflicts, [MergeConflictBlock(ours: ["ours\n"], base: [], theirs: ["theirs\n"])])
    }

    func testDeleteModifyConflictIsRejected() async throws {
        try await makeConflict(path: "a.txt", base: "a\n", ours: nil, theirs: "changed\n")
        try await assertConflicted(["a.txt"])
        do {
            _ = try await sut.load(path: "a.txt")
            XCTFail("削除と変更の競合を開けてしまった")
        } catch let error as MergeEditorError {
            XCTAssertEqual(error, .missingSide(path: "a.txt", side: .ours))
            XCTAssertTrue(error.message.contains("削除"))
        }
    }

    func testModifyDeleteConflictIsRejected() async throws {
        try await makeConflict(path: "a.txt", base: "a\n", ours: "changed\n", theirs: nil)
        do {
            _ = try await sut.load(path: "a.txt")
            XCTFail("変更と削除の競合を開けてしまった")
        } catch let error as MergeEditorError {
            XCTAssertEqual(error, .missingSide(path: "a.txt", side: .theirs))
        }
    }

    func testBinaryIsRejected() async throws {
        try await makeConflict(
            path: "image.bin", base: Data([0x00, 0x01, 0x02]), ours: Data([0x00, 0x01, 0x03]), theirs: Data([0x00, 0x01, 0x04])
        )
        do {
            _ = try await sut.load(path: "image.bin")
            XCTFail("バイナリを開けてしまった")
        } catch let error as MergeEditorError {
            XCTAssertEqual(error, .binary(path: "image.bin"))
        }
    }

    func testInvalidUTF8IsRejected() async throws {
        try write(".gitattributes", "*.txt text\n")
        try await makeConflict(
            path: "latin.txt", base: Data([0x61, 0x0A]), ours: Data([0x62, 0xE9, 0x0A]), theirs: Data([0x63, 0x0A])
        )
        do {
            _ = try await sut.load(path: "latin.txt")
            XCTFail("UTF-8 でないファイルを開けてしまった")
        } catch let error as MergeEditorError {
            XCTAssertEqual(error, .notUTF8(path: "latin.txt"))
        }
    }

    func testTooLargeIsRejected() async throws {
        try await makeConflict(path: "a.txt", base: "a\n", ours: "bbbbbbbb\n", theirs: "c\n")
        let small = MergeEditorService(root: root, runner: runner, maximumBytes: 4)
        do {
            _ = try await small.load(path: "a.txt")
            XCTFail("上限を超えるファイルを開けてしまった")
        } catch let error as MergeEditorError {
            XCTAssertEqual(error, .tooLarge(path: "a.txt", byteCount: 9, limit: 4))
        }
    }
}
