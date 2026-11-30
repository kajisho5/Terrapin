import XCTest
@testable import TerrapinCore

/// LFS で追跡していない大きなファイルの判定（Issue #33）。名前はすべて架空。
/// 大きなファイルは作らず、しきい値を下げて小さなファイルで確かめる。
final class LargeFileCheckTests: XCTestCase {
    // MARK: 出力の読み取り

    func testParseFilterAttributesReadsTriples() {
        let output = Data("assets/hero.psd\0filter\0lfs\0README.md\0filter\0unspecified\0".utf8)
        XCTAssertEqual(LargeFileCheck.parseFilterAttributes(output), [
            "assets/hero.psd": "lfs",
            "README.md": "unspecified",
        ])
    }

    func testParseFilterAttributesKeepsEmptyValueAlignment() {
        // `filter=` のように値が空でも、後ろの組がずれない。
        let output = Data("a.bin\0filter\0\0b.bin\0filter\0lfs\0".utf8)
        XCTAssertEqual(LargeFileCheck.parseFilterAttributes(output), ["a.bin": "", "b.bin": "lfs"])
    }

    func testParseFilterAttributesKeepsJapaneseAndSpaces() {
        let output = Data("素材/見本 画像.png\0filter\0lfs\0".utf8)
        XCTAssertEqual(LargeFileCheck.parseFilterAttributes(output), ["素材/見本 画像.png": "lfs"])
    }

    func testParseFilterAttributesDropsIncompleteTail() {
        let output = Data("a.bin\0filter\0lfs\0b.bin\0filter".utf8)
        XCTAssertEqual(LargeFileCheck.parseFilterAttributes(output), ["a.bin": "lfs"])
    }

    func testParseFilterAttributesEmptyOutput() {
        XCTAssertEqual(LargeFileCheck.parseFilterAttributes(Data()), [:])
    }

    func testCheckAttributeArgumentsSeparatePaths() {
        XCTAssertEqual(
            LargeFileCheck.checkAttributeArguments(paths: ["-odd.bin", "a.bin"]),
            ["check-attr", "-z", "filter", "--", "-odd.bin", "a.bin"]
        )
    }

    // MARK: 判定

    func testDefaultThresholdIsFiftyMegabytes() {
        XCTAssertEqual(LargeFileCheck.defaultThreshold, 52_428_800)
    }

    func testUntrackedLargeFilesSkipsSmallAndLFSTracked() {
        let sizes: [String: Int64] = ["video.mov": 200, "hero.psd": 300, "notes.txt": 10, "exact.bin": 100]
        let filters = ["video.mov": "unspecified", "hero.psd": "lfs", "notes.txt": "unspecified", "exact.bin": "unset"]
        XCTAssertEqual(
            LargeFileCheck.untrackedLargeFiles(sizes: sizes, filters: filters, threshold: 100),
            [LargeFile(path: "video.mov", size: 200)],
            "LFS で追跡しているもの・しきい値ちょうど・小さいものは注意しない"
        )
    }

    func testUntrackedLargeFilesTreatsMissingFilterAsUntracked() {
        XCTAssertEqual(
            LargeFileCheck.untrackedLargeFiles(sizes: ["b.bin": 5, "a.bin": 6], filters: [:], threshold: 4),
            [LargeFile(path: "a.bin", size: 6), LargeFile(path: "b.bin", size: 5)],
            "属性が分からないものは追跡していない扱い。パスの順に並ぶ"
        )
    }

    func testUntrackedLargeFilesOtherFilterIsNotLFS() {
        XCTAssertEqual(
            LargeFileCheck.untrackedLargeFiles(sizes: ["a.bin": 9], filters: ["a.bin": "crypt"], threshold: 1),
            [LargeFile(path: "a.bin", size: 9)]
        )
    }

    // MARK: ファイルの大きさ

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-large-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func write(_ bytes: Int, to path: String) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x61, count: bytes).write(to: url)
    }

    func testFileSizesSkipsDirectoriesLinksAndMissingFiles() throws {
        try write(12, to: "assets/a.bin")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("empty"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: folder.appendingPathComponent("link.bin").path, withDestinationPath: "assets/a.bin"
        )
        let sizes = LargeFileCheck.fileSizes(paths: ["assets/a.bin", "empty", "link.bin", "gone.bin"], root: folder.path)
        XCTAssertEqual(sizes, ["assets/a.bin": 12])
    }

    // MARK: 実際の git

    private func makeRunner() throws -> GitRunner {
        guard let git = GitBinaryLocator().locate() ?? ["/usr/bin/git", "/bin/git"].first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("git が見つからない")
        }
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        return GitRunner(gitPath: git, environment: environment)
    }

    /// .gitattributes で LFS に回したパターンに当たるファイルは注意せず、当たらない大きなファイルだけを返す。
    /// 属性を読むだけなので git-lfs が入っていなくてよい。
    func testFindAsksGitForLFSAttributes() async throws {
        let runner = try makeRunner()
        let root = folder.path
        try await runner.run(["init", "-b", "main"], in: root)
        try Data("*.psd filter=lfs diff=lfs merge=lfs -text\n".utf8).write(to: folder.appendingPathComponent(".gitattributes"))
        try write(64, to: "design/hero.psd")
        try write(64, to: "media/intro.mov")
        try write(8, to: "README.md")

        let found = try await LargeFileCheck.find(
            paths: ["design/hero.psd", "media/intro.mov", "README.md"], root: root, runner: runner, threshold: 32
        )
        XCTAssertEqual(found, [LargeFile(path: "media/intro.mov", size: 64)])
    }

    /// しきい値を超えるファイルが無ければ git を実行しない（存在しない git でも失敗しない）。
    func testFindDoesNotRunGitWhenEverythingIsSmall() async throws {
        try write(8, to: "README.md")
        let runner = GitRunner(gitPath: folder.appendingPathComponent("no-such-git").path)
        let found = try await LargeFileCheck.find(paths: ["README.md"], root: folder.path, runner: runner, threshold: 32)
        XCTAssertEqual(found, [])
    }
}
