import XCTest
@testable import TerrapinCore

/// Repository Browser の読み取り・並べ方・下見の判定を確かめる。名前はすべて架空。
final class RepoBrowserServiceTests: XCTestCase {
    private let blobID = String(repeating: "1", count: 40)
    private let treeID = String(repeating: "2", count: 40)
    private let commitID = String(repeating: "3", count: 40)

    private func entry(_ path: String, _ kind: RepoTreeEntry.Kind, size: Int? = 1) -> RepoTreeEntry {
        RepoTreeEntry(
            name: (path as NSString).lastPathComponent, path: path, kind: kind,
            objectID: kind == .folder ? treeID : blobID, size: kind == .folder ? nil : size
        )
    }

    func testParseTree() throws {
        let records = [
            "100644 blob \(blobID)      12\tお知らせ.txt",
            "100755 blob \(blobID)     345\trun.sh",
            "120000 blob \(blobID)       8\tlink",
            "040000 tree \(treeID)       -\tsrc dir",
            "160000 commit \(commitID)       -\tvendor",
        ]
        let data = Data((records.joined(separator: "\0") + "\0").utf8)
        let entries = try RepoBrowserService.parseTree(data, folder: "docs")
        XCTAssertEqual(entries, [
            RepoTreeEntry(name: "お知らせ.txt", path: "docs/お知らせ.txt", kind: .file, objectID: blobID, size: 12),
            RepoTreeEntry(name: "run.sh", path: "docs/run.sh", kind: .executable, objectID: blobID, size: 345),
            RepoTreeEntry(name: "link", path: "docs/link", kind: .symlink, objectID: blobID, size: 8),
            RepoTreeEntry(name: "src dir", path: "docs/src dir", kind: .folder, objectID: treeID, size: nil),
            RepoTreeEntry(name: "vendor", path: "docs/vendor", kind: .submodule, objectID: commitID, size: nil),
        ])
        XCTAssertEqual(try RepoBrowserService.parseTree(data, folder: nil).first?.path, "お知らせ.txt")
        XCTAssertEqual(try RepoBrowserService.parseTree(Data(), folder: nil), [])
    }

    func testParseTreeRejectsUnknownRecords() {
        XCTAssertThrowsError(try RepoBrowserService.parseTree(Data("壊れた行\0".utf8), folder: nil))
        XCTAssertThrowsError(try RepoBrowserService.parseTree(Data("100644 blob \(blobID) x\ta\0".utf8), folder: nil))
        XCTAssertThrowsError(try RepoBrowserService.parseTree(Data("100600 blob \(blobID) 1\ta\0".utf8), folder: nil))
    }

    func testSortedPutsFoldersFirstWithNaturalOrder() {
        let sorted = RepoBrowserService.sorted([
            entry("file10.txt", .file), entry("b", .folder), entry("file2.txt", .file), entry("A", .folder),
            entry("vendor", .submodule),
        ])
        XCTAssertEqual(sorted.map(\.name), ["A", "b", "vendor", "file2.txt", "file10.txt"])
    }

    func testVisibleRowsInsertsExpandedChildren() {
        let top = [entry("src", .folder), entry("docs", .folder), entry("README.md", .file)]
        let children = [
            "src": [entry("src/ui", .folder), entry("src/main.swift", .file)],
            "src/ui": [entry("src/ui/view.swift", .file)],
            "docs": [entry("docs/guide.md", .file)],
        ]
        let rows = RepoBrowserService.visibleRows(topLevel: top, children: children, expanded: ["src", "src/ui", "missing"])
        XCTAssertEqual(rows.map(\.entry.path), ["src", "src/ui", "src/ui/view.swift", "src/main.swift", "docs", "README.md"])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2, 1, 0, 0])
        XCTAssertEqual(rows.map(\.isExpanded), [true, true, false, false, false, false])

        // 親を閉じると、中で展開しているフォルダも出さない。
        let collapsed = RepoBrowserService.visibleRows(topLevel: top, children: children, expanded: ["src/ui"])
        XCTAssertEqual(collapsed.map(\.entry.path), ["src", "docs", "README.md"])
    }

    func testClassify() {
        XCTAssertEqual(RepoBrowserService.classify(Data("こんにちは\n".utf8), isSymlink: false), .text("こんにちは\n"))
        XCTAssertEqual(RepoBrowserService.classify(Data([0x41, 0x00, 0x42]), isSymlink: false), .binary(size: 3))
        XCTAssertEqual(RepoBrowserService.classify(Data([0x82, 0xA0]), isSymlink: false), .notUTF8(size: 2))
        XCTAssertEqual(RepoBrowserService.classify(Data("../target".utf8), isSymlink: true), .symlink(target: "../target"))
    }

    func testTreeishAndArguments() throws {
        XCTAssertEqual(try RepoBrowserService.treeish(commit: "main", folder: nil), "main^{tree}")
        XCTAssertEqual(try RepoBrowserService.treeish(commit: "main", folder: ""), "main^{tree}")
        XCTAssertEqual(try RepoBrowserService.treeish(commit: "main", folder: "src/ui"), "main:src/ui")
        XCTAssertThrowsError(try RepoBrowserService.treeish(commit: "-x", folder: nil))
        XCTAssertEqual(
            try RepoBrowserService.listArguments(commit: "v1", folder: "docs"),
            ["ls-tree", "-z", "--long", "--end-of-options", "v1:docs"]
        )
        XCTAssertEqual(
            try RepoBrowserService.archiveArguments(commit: "v1", entry: entry("src/ui", .folder), outputPath: "/tmp/x.tar.gz"),
            ["--literal-pathspecs", "archive", "--format=tar.gz", "--output=/tmp/x.tar.gz", "v1:src", "--", "ui"]
        )
        XCTAssertEqual(
            try RepoBrowserService.archiveArguments(commit: "v1", entry: entry("README.md", .file), outputPath: "/tmp/x.tar.gz"),
            ["--literal-pathspecs", "archive", "--format=tar.gz", "--output=/tmp/x.tar.gz", "v1^{tree}", "--", "README.md"]
        )
    }

    func testRequireObjectID() {
        XCTAssertNoThrow(try RepoBrowserService.requireObjectID(blobID))
        XCTAssertThrowsError(try RepoBrowserService.requireObjectID("-p"))
        XCTAssertThrowsError(try RepoBrowserService.requireObjectID(String(repeating: "G", count: 40)))
    }

    func testDisplay() {
        XCTAssertEqual(RepoBrowserDisplay.sizeText(0), "0 バイト")
        XCTAssertEqual(RepoBrowserDisplay.sizeText(1023), "1023 バイト")
        XCTAssertEqual(RepoBrowserDisplay.sizeText(1024), "1 KB")
        XCTAssertEqual(RepoBrowserDisplay.sizeText(1536), "1.5 KB")
        XCTAssertEqual(RepoBrowserDisplay.sizeText(5 * 1024 * 1024), "5 MB")
        XCTAssertNil(RepoBrowserDisplay.refusal(.text("a")))
        XCTAssertEqual(RepoBrowserDisplay.refusal(.binary(size: 2048)), "バイナリのファイルなので表示しません（2 KB）。")
        XCTAssertEqual(
            RepoBrowserDisplay.refusal(.tooLarge(size: 3 * 1024 * 1024, limit: 1024 * 1024)),
            "ファイルが大きすぎるので表示しません（3 MB。表示できるのは 1 MB まで）。"
        )
    }
}

/// 一時フォルダの本物のリポジトリで、ツリーの読み取り・下見・書き出しを確かめる。名前はすべて架空。
final class RepoBrowserIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var repo: RepositoryOperations!
    private var service: RepoBrowserService!

    override func setUp() async throws {
        sandbox = try GitSandbox()
        repo = try await sandbox.makeRepository()
        service = RepoBrowserService(runner: sandbox.runner)
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private func git(_ arguments: [String]) async throws {
        try await sandbox.runner.run(arguments, in: repo.root)
    }

    /// 最初のコミットのツリーを用意して、そのハッシュを返す。
    private func makeFirstCommit() async throws -> String {
        try repo.write("README.md", "# サンプル\n")
        try repo.write("src/ui/画面.swift", "struct 画面 {}\n")
        try repo.write("src/main.swift", "print(1)\n")
        try repo.write("tools/run.sh", "#!/bin/sh\necho ok\n")
        try repo.write("data/blob.bin", "A\u{0}B")
        try repo.write("[x]*.txt", "記号の名前\n")
        try repo.write("[x]a.txt", "似た名前\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repo.root + "/tools/run.sh")
        try FileManager.default.createSymbolicLink(atPath: repo.root + "/latest", withDestinationPath: "README.md")
        try await git(["add", "-A"])
        try await git(["commit", "-m", "最初"])
        return try await repo.output(["rev-parse", "HEAD"])
    }

    func testEntriesAndPreview() async throws {
        let first = try await makeFirstCommit()
        // 作業ツリーと次のコミットで変えても、最初のコミットの中身が見える。
        try repo.write("README.md", "# 変更後\n")
        try await git(["commit", "-am", "二つ目"])
        try await git(["tag", "v1", first])

        let commit = try await service.resolveCommit(root: repo.root, revision: "v1")
        XCTAssertEqual(commit, first)

        let top = try await service.entries(root: repo.root, commit: commit)
        XCTAssertEqual(top.map(\.name), ["data", "src", "tools", "[x]*.txt", "[x]a.txt", "latest", "README.md"])
        XCTAssertEqual(top.first { $0.name == "latest" }?.kind, .symlink)

        let src = try await service.entries(root: repo.root, commit: commit, folder: "src")
        XCTAssertEqual(src.map(\.path), ["src/ui", "src/main.swift"])
        let ui = try await service.entries(root: repo.root, commit: commit, folder: "src/ui")
        XCTAssertEqual(ui.map(\.path), ["src/ui/画面.swift"])
        let tools = try await service.entries(root: repo.root, commit: commit, folder: "tools")
        XCTAssertEqual(tools.first?.kind, .executable)

        let readme = try XCTUnwrap(top.first { $0.name == "README.md" })
        let readmePreview = try await service.preview(root: repo.root, entry: readme)
        XCTAssertEqual(readmePreview, .text("# サンプル\n"))
        let small = try await service.preview(root: repo.root, entry: readme, limit: 4)
        XCTAssertEqual(small, .tooLarge(size: readme.size ?? -1, limit: 4))
        let link = try await service.preview(root: repo.root, entry: try XCTUnwrap(top.first { $0.name == "latest" }))
        XCTAssertEqual(link, .symlink(target: "README.md"))
        let data = try await service.entries(root: repo.root, commit: commit, folder: "data")
        let binary = try await service.preview(root: repo.root, entry: try XCTUnwrap(data.first))
        XCTAssertEqual(binary, .binary(size: 3))
        do {
            _ = try await service.preview(root: repo.root, entry: try XCTUnwrap(top.first { $0.name == "src" }))
            XCTFail("フォルダの下見は断る")
        } catch let error as ToolsInputError {
            XCTAssertTrue(error.message.contains("src"))
        }
    }

    func testMissingFolderFails() async throws {
        let commit = try await makeFirstCommit()
        do {
            _ = try await service.entries(root: repo.root, commit: commit, folder: "存在しない")
            XCTFail("無いフォルダは失敗する")
        } catch is GitError {
        }
    }

    func testExportFileAndFolder() async throws {
        let commit = try await makeFirstCommit()
        try repo.write("src/main.swift", "print(2)\n")   // 作業ツリーの変更は書き出しに入らない。
        let out = sandbox.path("書き出し先")
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

        let top = try await service.entries(root: repo.root, commit: commit)
        let src = try XCTUnwrap(top.first { $0.name == "src" })
        let folderDestination = out + "/src のコピー"
        try await service.export(root: repo.root, commit: commit, entry: src, destination: folderDestination, replaceExisting: false)
        XCTAssertEqual(try String(contentsOfFile: folderDestination + "/main.swift", encoding: .utf8), "print(1)\n")
        XCTAssertEqual(try String(contentsOfFile: folderDestination + "/ui/画面.swift", encoding: .utf8), "struct 画面 {}\n")

        // 同じ名前があると、置き換えを許していなければ失敗し、中身はそのまま。
        do {
            try await service.export(root: repo.root, commit: commit, entry: src, destination: folderDestination, replaceExisting: false)
            XCTFail("同じ名前があるときは失敗する")
        } catch let error as ToolsInputError {
            XCTAssertTrue(error.message.contains("同じ名前"))
        }
        try await service.export(root: repo.root, commit: commit, entry: src, destination: folderDestination, replaceExisting: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folderDestination + "/ui/画面.swift"))

        // 実行属性を保ったまま、別の名前で書き出せる。
        let tools = try await service.entries(root: repo.root, commit: commit, folder: "tools")
        let script = try XCTUnwrap(tools.first)
        try await service.export(root: repo.root, commit: commit, entry: script, destination: out + "/start.sh", replaceExisting: false)
        let permissions = try FileManager.default.attributesOfItem(atPath: out + "/start.sh")[.posixPermissions] as? Int
        XCTAssertEqual((permissions ?? 0) & 0o111, 0o111)

        // 記号を含む名前は、似た名前のファイルを巻き込まない。
        let symbolic = try XCTUnwrap(top.first { $0.name == "[x]*.txt" })
        try await service.export(root: repo.root, commit: commit, entry: symbolic, destination: out + "/記号.txt", replaceExisting: false)
        XCTAssertEqual(try String(contentsOfFile: out + "/記号.txt", encoding: .utf8), "記号の名前\n")

        // シンボリックリンクはリンクのまま書き出す。
        let link = try XCTUnwrap(top.first { $0.name == "latest" })
        try await service.export(root: repo.root, commit: commit, entry: link, destination: out + "/latest", replaceExisting: false)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: out + "/latest"), "README.md")
    }

    func testExportRejectsMissingParent() async throws {
        let commit = try await makeFirstCommit()
        let top = try await service.entries(root: repo.root, commit: commit)
        let readme = try XCTUnwrap(top.first { $0.name == "README.md" })
        do {
            try await service.export(
                root: repo.root, commit: commit, entry: readme, destination: sandbox.path("無い/README.md"), replaceExisting: false
            )
            XCTFail("親フォルダが無いときは失敗する")
        } catch let error as ToolsInputError {
            XCTAssertTrue(error.message.contains("フォルダがありません"))
        }
    }
}
