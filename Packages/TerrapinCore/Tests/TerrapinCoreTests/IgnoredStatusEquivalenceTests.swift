import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 無視のバッジを出さない設定のとき、`git status` に `--ignored` を付けずに読んでも、
/// 拡張へ返すバッジ（無視は「なし」に読み替えたもの）が、付けて読んだ場合と同じになることを実 git で確かめる。名前はすべて架空。
final class IgnoredStatusEquivalenceTests: XCTestCase {
    func testArgumentsDifferOnlyByIgnored() {
        XCTAssertFalse(StatusService.statusArgumentsWithoutIgnored.contains { $0.hasPrefix("--ignored") })
        XCTAssertEqual(
            StatusService.statusArgumentsWithoutIgnored,
            StatusService.statusArguments.filter { !$0.hasPrefix("--ignored") }
        )
    }

    /// 未追跡フォルダの中の無視ファイル・無視フォルダ、無視フォルダの中の追跡ファイル、まるごと無視のフォルダ、
    /// 特殊な文字のフォルダ名などを並べ、全パスのバッジを比べる。未追跡の伝播はオン・オフの両方。
    func testBadgesMatchWithAndWithoutIgnored() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let repo = try await sandbox.makeRepository("sample-shop")
        try repo.write("README.md", "v1\n")
        try repo.write("build/keep.txt", "tracked inside ignored folder\n")
        try repo.write("Sources/App.swift", "struct App {}\n")
        try await sandbox.runner.run(["add", "-A"], in: repo.root)
        try await sandbox.runner.run(["commit", "-q", "-m", "first"], in: repo.root)

        try repo.write(".gitignore", "build/\n*.log\nnode_modules/\ncache/\n")
        // 追跡中のフォルダにある無視ファイルと、変更。
        try repo.write("Sources/debug.log", "log\n")
        try repo.write("Sources/App.swift", "struct App { let v = 2 }\n")
        // 無視フォルダの中（追跡ファイルあり）の新しいファイルとフォルダ。
        try repo.write("build/out.o", "obj\n")
        try repo.write("build/sub/x.o", "obj\n")
        // まるごと無視のフォルダ。
        try repo.write("cache/a.bin", "x\n")
        // 未追跡フォルダの中の、無視ファイル・無視フォルダ・未追跡ファイル。
        try repo.write("feature/payment/Cart.swift", "struct Cart {}\n")
        try repo.write("feature/payment/trace.log", "log\n")
        try repo.write("feature/node_modules/pkg/index.js", "x\n")
        try repo.write("feature/deep/only.log", "log\n")
        // 名前に空白・日本語・パス指定の特殊文字を含む未追跡フォルダ。
        try repo.write("資料 [a]*/メモ.txt", "memo\n")
        try repo.write("資料 [a]*/作業.log", "log\n")
        // 中身が無視ファイルだけの新しいフォルダ（git は未追跡として出さない）。
        try repo.write("logs-only/a.log", "log\n")
        // 最上位の未追跡ファイル。
        try repo.write("notes.txt", "memo\n")

        for propagate in [true, false] {
            try await assertEquivalent(root: repo.root, runner: sandbox.runner, propagateUntracked: propagate)
        }
    }

    /// 未追跡のフォルダが多く、フォルダを並べずに全体を読み直す場合も同じになる。
    func testManyUntrackedDirectoriesFallBackAndStillMatch() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let repo = try await sandbox.makeRepository("sample-shop")
        try repo.write("README.md", "v1\n")
        try repo.write(".gitignore", "*.log\n")
        try await sandbox.runner.run(["add", "-A"], in: repo.root)
        try await sandbox.runner.run(["commit", "-q", "-m", "first"], in: repo.root)
        for index in 0...StatusService.maxScopedUntrackedDirectories {
            try repo.write("new-\(index)/file.txt", "x\n")
        }
        try repo.write("new-0/trace.log", "log\n")
        try await assertEquivalent(root: repo.root, runner: sandbox.runner, propagateUntracked: true)
    }

    // MARK: - 道具

    private func assertEquivalent(root: String, runner: GitRunner, propagateUntracked: Bool) async throws {
        let with = try await StatusService(runner: runner, propagateUntracked: propagateUntracked, includeIgnored: true)
            .snapshot(root: root)
        let without = try await StatusService(runner: runner, propagateUntracked: propagateUntracked, includeIgnored: false)
            .snapshot(root: root)
        XCTAssertEqual(with.branch, without.branch)
        XCTAssertEqual(with.ahead, without.ahead)
        XCTAssertEqual(with.behind, without.behind)
        XCTAssertEqual(with.hasChanges, without.hasChanges)

        let paths = try Self.allPaths(root: root)
        XCTAssertGreaterThan(paths.count, 10)
        var sawIgnored = false
        for path in paths {
            let shown = with.badge(forRelativePath: path)
            if shown == .ignored { sawIgnored = true }
            XCTAssertEqual(
                Self.returned(without.badge(forRelativePath: path)), Self.returned(shown),
                "「\(path)」のバッジが違う（伝播 \(propagateUntracked)）"
            )
        }
        XCTAssertTrue(sawIgnored, "事前準備: 無視されたファイルがあること")
    }

    /// 無視のバッジを出さない設定で拡張へ返すときの読み替え（RepositoryStore の `statuses(for:)` と同じ）。
    private static func returned(_ badge: BadgeState) -> BadgeState {
        badge == .ignored ? .none : badge
    }

    /// 作業フォルダの中の全ファイル・全フォルダ（`.git` を除く）の相対パス。最上位（空文字）を含む。
    private static func allPaths(root: String) throws -> [String] {
        var result = [""]
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(atPath: root))
        while let item = enumerator.nextObject() as? String {
            if item == ".git" || item.hasPrefix(".git/") { continue }
            result.append(item.precomposedStringWithCanonicalMapping)
        }
        return result
    }
}
