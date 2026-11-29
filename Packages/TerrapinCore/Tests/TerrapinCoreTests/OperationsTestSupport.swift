import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 一時フォルダに本物のリポジトリを作るための準備。名前はすべて架空。
struct GitSandbox {
    let base: URL
    let runner: GitRunner

    init() throws {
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

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        base = URL(fileURLWithPath: PathKey.normalize(folder), isDirectory: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: base)
    }

    /// 一時フォルダの中のパス。
    func path(_ name: String) -> String {
        base.appendingPathComponent(name).path
    }

    /// 環境変数を足した実行役。
    func runner(adding extra: [String: String]) -> GitRunner {
        GitRunner(gitPath: runner.gitPath, environment: runner.baseEnvironment.merging(extra) { _, new in new })
    }

    /// 空のリポジトリを作る。既定の名前は、空白と日本語を含む。
    func makeRepository(_ name: String = "サンプル 店舗") async throws -> RepositoryOperations {
        let root = path(name)
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try await runner.run(["init", "-b", "main"], in: root)
        return RepositoryOperations(runner: runner, root: root)
    }

    /// 中身のない共有用（bare）リポジトリを作る。
    func makeBareRepository(_ name: String = "共有 置き場.git") async throws -> String {
        let root = path(name)
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try await runner.run(["init", "--bare", "-b", "main"], in: root)
        return root
    }
}

extension RepositoryOperations {
    func write(_ relativePath: String, _ text: String) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func read(_ relativePath: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: root).appendingPathComponent(relativePath), encoding: .utf8)
    }

    func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: root + "/" + relativePath)
    }

    func delete(_ relativePath: String) throws {
        try FileManager.default.removeItem(atPath: root + "/" + relativePath)
    }

    /// git を実行して、標準出力を前後の空白なしで返す。
    @discardableResult
    func output(_ arguments: [String]) async throws -> String {
        let result = try await runner.run(arguments, in: root)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// パスごとの状態 2 文字（未追跡は "??"）。変更のないものは入らない。
    func statusCodes() async throws -> [String: String] {
        let result = try await runner.run(["status", "--porcelain=v2", "-z", "-uall"], in: root, readOnly: true)
        var codes: [String: String] = [:]
        for entry in try StatusParser.parse(result.stdout).entries { codes[entry.path] = entry.xy }
        return codes
    }

    /// 直前のコミットに含まれるパス。
    func pathsInLastCommit() async throws -> Set<String> {
        let result = try await runner.run(["show", "--name-only", "--format=", "-z", "HEAD"], in: root)
        return Set(result.stdout.split(separator: 0).map { String(decoding: $0, as: UTF8.self) })
    }

    func commitCount() async throws -> Int {
        Int(try await output(["rev-list", "--count", "HEAD"])) ?? -1
    }
}

/// 届いた出力を溜めておく入れ物。
final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [GitOutputLine] = []

    func add(_ line: GitOutputLine) {
        lock.lock()
        stored.append(line)
        lock.unlock()
    }

    var lines: [GitOutputLine] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

/// 失敗するはずの処理を実行して、投げられたエラーを返す。投げなければテストを失敗にする。
func expectError<T>(
    _ message: String = "失敗するはず", file: StaticString = #filePath, line: UInt = #line,
    _ operation: () async throws -> T
) async -> Error? {
    do {
        _ = try await operation()
        XCTFail(message, file: file, line: line)
        return nil
    } catch {
        return error
    }
}
