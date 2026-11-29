import XCTest
@testable import TerrapinCore

final class NumstatTests: XCTestCase {
    private func data(_ text: String) -> Data { Data(text.utf8) }

    func testOrdinaryAndBinaryAndRename() throws {
        let output = "12\t4\tSources/Cart/CartView.swift\0" + "-\t-\tAssets/logo.png\0"
            + "3\t1\t\0docs/old name.md\0docs/new name.md\0" + "6\t1\tドキュメント/設計 メモ.md\0"
        XCTAssertEqual(try NumstatParser.parse(data(output)), [
            "Sources/Cart/CartView.swift": LineCount(added: 12, deleted: 4),
            "docs/new name.md": LineCount(added: 3, deleted: 1),
            "ドキュメント/設計 メモ.md": LineCount(added: 6, deleted: 1),
        ])
    }

    func testEmptyOutput() throws {
        XCTAssertEqual(try NumstatParser.parse(Data()), [:])
    }

    func testBrokenRecordThrows() {
        XCTAssertThrowsError(try NumstatParser.parse(data("abc\0")))
        XCTAssertThrowsError(try NumstatParser.parse(data("x\t1\tfile.txt\0")))
        XCTAssertThrowsError(try NumstatParser.parse(data("1\t1\t\0only-old\0")))
    }

    func testAgainstRealRepository() async throws {
        let support = try await TemporaryRepository.make()
        defer { support.remove() }
        try support.write("a.txt", "one\ntwo\n")
        try support.write("作業 メモ.md", "x\n")
        try await support.commitAll("first")
        try support.write("a.txt", "one\nTWO\nthree\n")
        try support.write("作業 メモ.md", "x\ny\n")
        let result = try await support.runner.run(NumstatParser.argumentsAgainstHead, in: support.root, readOnly: true)
        XCTAssertEqual(try NumstatParser.parse(result.stdout), [
            "a.txt": LineCount(added: 2, deleted: 1),
            "作業 メモ.md": LineCount(added: 1, deleted: 0),
        ])
    }
}

/// 一時フォルダに作る確認用のリポジトリ（名前はすべて架空）。
struct TemporaryRepository {
    let root: String
    let runner: GitRunner

    static func make() async throws -> TemporaryRepository {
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
        let runner = GitRunner(gitPath: git, environment: environment)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-numstat-\(UUID().uuidString)")
        let repo = base.appendingPathComponent("sample-shop")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        let root = repo.resolvingSymlinksInPath().path
        try await runner.run(["init", "-b", "main"], in: root)
        return TemporaryRepository(root: root, runner: runner)
    }

    func write(_ relativePath: String, _ text: String) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func commitAll(_ message: String) async throws {
        try await runner.run(["add", "-A"], in: root)
        try await runner.run(["commit", "-m", message], in: root)
    }

    func remove() {
        try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent)
    }
}
