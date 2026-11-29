import Foundation
import XCTest

/// 日常操作の画面テスト用の下ごしらえ。一時フォルダの中にだけ、架空の名前でリポジトリを作る。
/// 画面（XCUIApplication）には触らない。git とファイルの準備・確認だけを受け持つ。
final class DailyFixture {
    /// このテスト専用の一時フォルダ（終わったら丸ごと消す）。
    let base: URL
    /// 作業用のリポジトリ（sample-shop）。
    let repo: URL

    init() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-uitest-\(UUID().uuidString)")
        repo = base.appendingPathComponent("sample-shop")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: base)
    }

    var gitEnvironment: [String: String] {
        [
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test User", "GIT_AUTHOR_EMAIL": "test@example.invalid",
            "GIT_COMMITTER_NAME": "Test User", "GIT_COMMITTER_EMAIL": "test@example.invalid",
        ]
    }

    /// git を実行して標準出力を返す。失敗したらテストを失敗させる。
    @discardableResult
    func git(_ arguments: [String], in directory: URL? = nil) throws -> String {
        let process = Process()
        // Mac 付属の git は Xcode 経由の起動役で、環境によっては使えないため、Homebrew のものがあれば優先する。
        let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        let gitPath = candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/git"
        process.executableURL = URL(fileURLWithPath: gitPath)
        process.arguments = arguments
        process.currentDirectoryURL = directory ?? repo
        process.environment = ProcessInfo.processInfo.environment.merging(gitEnvironment) { _, new in new }
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git \(arguments.joined(separator: " ")): \(String(decoding: errorData, as: UTF8.self))")
        return String(decoding: data, as: UTF8.self)
    }

    func write(_ text: String, to name: String, in directory: URL? = nil) throws {
        let folder = directory ?? repo
        try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func read(_ name: String, in directory: URL? = nil) throws -> String {
        let folder = directory ?? repo
        return try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    func exists(_ name: String, in directory: URL? = nil) -> Bool {
        let folder = directory ?? repo
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
    }

    func url(_ name: String) -> URL {
        repo.appendingPathComponent(name)
    }

    /// `README.md` と `CartView.swift`（どちらも v1）を 1 回コミットした状態にする。
    func commitBaseline() throws {
        try git(["init", "-b", "main"])
        try write("v1\n", to: "README.md")
        try write("v1\n", to: "CartView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "first"])
    }

    /// 追跡中の 2 ファイルを v2 に書き換える（未コミットの変更が 2 つある状態）。
    func modifyTrackedFiles() throws {
        try write("v2\n", to: "README.md")
        try write("v2\n", to: "CartView.swift")
    }

    /// 行ごとに分けて並べ替えた `git status --porcelain` の結果。
    func statusLines() throws -> [String] {
        try git(["status", "--porcelain"]).split(separator: "\n").map(String.init).sorted()
    }
}
