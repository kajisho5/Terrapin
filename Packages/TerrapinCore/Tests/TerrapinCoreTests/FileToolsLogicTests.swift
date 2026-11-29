import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 名前の衝突の判定と、ファイルの情報の出力の解析（git は呼ばない）。名前はすべて架空。
final class FileToolsLogicTests: XCTestCase {
    // MARK: 名前の衝突

    func testConflictFindsSameNameAndCaseOnlyName() {
        let existing = ["README.md", "CartView.swift", "ドキュメント"]
        XCTAssertEqual(TrackedFileNames.conflict(newName: "README.md", existingNames: existing), .sameName(existing: "README.md"))
        XCTAssertEqual(TrackedFileNames.conflict(newName: "readme.md", existingNames: existing), .caseOnly(existing: "README.md"))
        XCTAssertEqual(TrackedFileNames.conflict(newName: "cartview.SWIFT", existingNames: existing), .caseOnly(existing: "CartView.swift"))
        XCTAssertNil(TrackedFileNames.conflict(newName: "BasketView.swift", existingNames: existing))
    }

    func testConflictIgnoresOwnNameForCaseOnlyRename() {
        // readme.md → README.md（同じフォルダの中で大文字小文字だけを変える）は、自分自身とはぶつからない。
        XCTAssertNil(TrackedFileNames.conflict(newName: "README.md", existingNames: ["readme.md", "other.txt"], ownName: "readme.md"))
        // ほかに大文字小文字だけ違うものがあればぶつかる。
        XCTAssertEqual(
            TrackedFileNames.conflict(newName: "Notes.md", existingNames: ["draft.md", "NOTES.md"], ownName: "draft.md"),
            .caseOnly(existing: "NOTES.md")
        )
    }

    func testConflictTreatsUnicodeNormalizationAsSame() {
        let composed = "ガイド.md"                                        // 合成済みの「ガ」
        let decomposed = "\u{30AB}\u{3099}イド.md"                        // カ + 濁点
        XCTAssertNotNil(TrackedFileNames.conflict(newName: decomposed, existingNames: [composed]))
        XCTAssertTrue(TrackedFileNames.isSameOnCaseInsensitiveFileSystem("Résumé.txt", "RÉSUMÉ.TXT"))
    }

    func testConflictMessagesAreReadable() {
        let message = TrackedFileNames.Conflict.caseOnly(existing: "README.md").message(for: "readme.md")
        XCTAssertTrue(message.contains("大文字小文字だけが違う"))
        XCTAssertTrue(message.contains("README.md"))
        XCTAssertTrue(message.contains("readme.md"))
    }

    func testMoveProblems() {
        let problems = TrackedFileNames.moveProblems(
            sources: ["src/App.swift", "lib/app.swift", "docs", "docs/old.md", "Shared/README.md", "notes.txt"],
            folder: "docs/archive",
            existingNames: ["readme.md"]
        )
        XCTAssertEqual(problems, [
            .sourcesCollide(first: "src/App.swift", second: "lib/app.swift"),
            .intoItself(source: "docs"),
            .conflict(source: "Shared/README.md", .caseOnly(existing: "readme.md")),
        ])
        XCTAssertEqual(
            TrackedFileNames.moveProblems(sources: ["docs/a.md"], folder: "docs", existingNames: ["a.md"]),
            [.alreadyInFolder(source: "docs/a.md")]
        )
        XCTAssertEqual(
            TrackedFileNames.moveProblems(sources: ["docs/a.md"], folder: "", existingNames: ["A.MD"]),
            [.conflict(source: "docs/a.md", .caseOnly(existing: "A.MD"))]
        )
        XCTAssertEqual(TrackedFileNames.moveProblems(sources: ["a.md", "b/c.md"], folder: "d", existingNames: ["e.md"]), [])
    }

    func testDestinationPath() {
        XCTAssertEqual(TrackedFileNames.destinationPath(source: "a/b/設計 メモ.md", folder: "c"), "c/設計 メモ.md")
        XCTAssertEqual(TrackedFileNames.destinationPath(source: "a/b.md", folder: ""), "b.md")
        XCTAssertEqual(TrackedFileNames.folder(of: "a/b/c.md"), "a/b")
        XCTAssertEqual(TrackedFileNames.folder(of: "c.md"), "")
    }

    func testNormalizeFolder() throws {
        XCTAssertEqual(try TrackedFileNames.normalizeFolder("  docs//archive/ "), "docs/archive")
        XCTAssertEqual(try TrackedFileNames.normalizeFolder("docs/"), "docs")
        XCTAssertEqual(try TrackedFileNames.normalizeFolder(""), "")
        XCTAssertEqual(try TrackedFileNames.normalizeFolder("資料/設計 メモ"), "資料/設計 メモ")
        for bad in ["../outside", "docs/./x", "/Users/someone/repo", "/", "~/repo", ".git/hooks", "a/.GIT"] {
            XCTAssertThrowsError(try TrackedFileNames.normalizeFolder(bad), bad) { error in
                XCTAssertTrue(error is ToolsInputError)
            }
        }
    }

    func testTrackedFoldersAndChildNames() {
        let output = Data("README.md\0src/App.swift\0src/Views/Cart View.swift\0資料/設計/メモ.md\0".utf8)
        XCTAssertEqual(TrackedFileNames.trackedFolders(lsFilesOutput: output), ["src", "src/Views", "資料", "資料/設計"])
        XCTAssertEqual(TrackedFileNames.childNames(lsFilesOutput: output, folder: ""), ["README.md", "src", "資料"])
        XCTAssertEqual(TrackedFileNames.childNames(lsFilesOutput: output, folder: "src"), ["App.swift", "Views"])
        XCTAssertEqual(TrackedFileNames.trackedFolders(lsFilesOutput: Data()), [])
    }

    // MARK: ファイルの情報の解析

    func testParseStageEntries() throws {
        let data = Data(
            ("100755 1111111111111111111111111111111111111111 0\tbin/start up.sh\0"
             + "160000 2222222222222222222222222222222222222222 0\tvendor/部品\0").utf8
        )
        let entries = try FileInfoParser.parseStageEntries(data)
        XCTAssertEqual(entries.map(\.path), ["bin/start up.sh", "vendor/部品"])
        XCTAssertEqual(entries.map { FileInfo.IndexMode(octal: $0.mode) }, [.executable, .submodule])
        XCTAssertEqual(entries[0].stage, 0)
        XCTAssertThrowsError(try FileInfoParser.parseStageEntries(Data("broken\0".utf8)))
    }

    func testIndexMode() {
        XCTAssertEqual(FileInfo.IndexMode(octal: "100644"), .regular)
        XCTAssertEqual(FileInfo.IndexMode(octal: "120000"), .symlink)
        XCTAssertEqual(FileInfo.IndexMode(octal: "040000"), .other("040000"))
        XCTAssertTrue(FileInfo.IndexMode.executable.canToggleExecutable)
        XCTAssertFalse(FileInfo.IndexMode.symlink.canToggleExecutable)
        XCTAssertFalse(FileInfo.IndexMode.submodule.canToggleExecutable)
    }

    func testParseFlags() throws {
        let data = Data("H plain.txt\0h assumed.txt\0S skipped.txt\0s both.txt\0".utf8)
        XCTAssertEqual(try FileInfoParser.parseFlags(data, path: "plain.txt"), FileInfo.Flags(assumeUnchanged: false, skipWorktree: false))
        XCTAssertEqual(try FileInfoParser.parseFlags(data, path: "assumed.txt"), FileInfo.Flags(assumeUnchanged: true, skipWorktree: false))
        XCTAssertEqual(try FileInfoParser.parseFlags(data, path: "skipped.txt"), FileInfo.Flags(assumeUnchanged: false, skipWorktree: true))
        XCTAssertEqual(try FileInfoParser.parseFlags(data, path: "both.txt"), FileInfo.Flags(assumeUnchanged: true, skipWorktree: true))
        XCTAssertNil(try FileInfoParser.parseFlags(data, path: "missing.txt"))
    }

    func testParseLastCommit() throws {
        let data = Data("abcdef0123456789abcdef0123456789abcdef01\0山田 花子\0hanako@example.invalid\01700000000\0カートの表示を直す\n".utf8)
        let commit = try XCTUnwrap(try FileInfoParser.parseLastCommit(data))
        XCTAssertEqual(commit.shortHash, "abcdef01")
        XCTAssertEqual(commit.authorName, "山田 花子")
        XCTAssertEqual(commit.authorEmail, "hanako@example.invalid")
        XCTAssertEqual(commit.date, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(commit.subject, "カートの表示を直す")
        XCTAssertNil(try FileInfoParser.parseLastCommit(Data()))
        XCTAssertThrowsError(try FileInfoParser.parseLastCommit(Data("only one field\n".utf8)))
    }

    func testParseAttributes() throws {
        let data = Data("設計 メモ.md\0text\0set\0設計 メモ.md\0eol\0lf\0設計 メモ.md\0filter\0lfs\0".utf8)
        let attributes = try FileInfoParser.parseAttributes(data)
        XCTAssertEqual(attributes, [
            .init(name: "text", value: "set"), .init(name: "eol", value: "lf"), .init(name: "filter", value: "lfs"),
        ])
        XCTAssertEqual(try FileInfoParser.parseAttributes(Data()), [])
        XCTAssertThrowsError(try FileInfoParser.parseAttributes(Data("a\0b\0".utf8)))
    }

    func testParseIgnoreRule() throws {
        let ignored = try FileInfoParser.parseIgnoreRule(Data(".gitignore\u{0}3\u{0}*.log\u{0}debug.log\u{0}".utf8))
        XCTAssertEqual(ignored, FileInfo.IgnoreRule(source: ".gitignore", line: 3, pattern: "*.log"))
        // 否定の規則が最後に当たったものは、無視されていない。
        XCTAssertNil(try FileInfoParser.parseIgnoreRule(Data(".gitignore\u{0}4\u{0}!keep.log\u{0}keep.log\u{0}".utf8)))
        XCTAssertNil(try FileInfoParser.parseIgnoreRule(Data()))
        XCTAssertThrowsError(try FileInfoParser.parseIgnoreRule(Data("x\0y\0".utf8)))
    }

    func testSummarize() {
        let modified = StatusEntry(path: "a/b.txt", state: .modified, xy: ".M")
        let untracked = StatusEntry(path: "a/new.txt", state: .untracked, xy: "??")
        let conflicted = StatusEntry(path: "a/c.txt", state: .conflict, xy: "UU")
        let folder = FileInfoParser.summarize(entries: [untracked, modified, conflicted], isTracked: true)
        XCTAssertEqual(folder.state, .conflict)
        XCTAssertEqual(folder.kinds, [.modified, .conflicted, .untracked])
        XCTAssertEqual(FileInfoParser.summarize(entries: [], isTracked: true).state, .clean)
        XCTAssertEqual(FileInfoParser.summarize(entries: [], isTracked: false).state, .none)
    }

    func testLFSFlags() {
        let pointer = LFSPointer(oidType: "sha256", oid: "ab", size: 3)
        func info(pointer: LFSPointer?, attributes: [FileInfo.Attribute]) -> FileInfo {
            FileInfo(
                path: "a.bin", isDirectory: false, state: .clean, kinds: [], isTracked: true, mode: .regular,
                lastCommit: nil, lfsPointer: pointer, attributes: attributes, ignoreRule: nil, flags: nil
            )
        }
        XCTAssertFalse(info(pointer: nil, attributes: [.init(name: "text", value: "set")]).isLFS)
        XCTAssertTrue(info(pointer: nil, attributes: [.init(name: "filter", value: "lfs")]).isLFS)
        XCTAssertTrue(info(pointer: pointer, attributes: []).isLFS)
    }

    func testPermissions() {
        XCTAssertEqual(FileInfoService.permissions(0o644, executable: true), 0o755)
        XCTAssertEqual(FileInfoService.permissions(0o600, executable: true), 0o700)
        XCTAssertEqual(FileInfoService.permissions(0o755, executable: false), 0o644)
        XCTAssertEqual(FileInfoService.permissions(0o640, executable: true), 0o750)
    }
}
