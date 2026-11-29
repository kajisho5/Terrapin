import XCTest
import TerrapinIPC
@testable import TerrapinCore

final class StatusOverviewTests: XCTestCase {
    func testArguments() {
        XCTAssertEqual(
            StatusOverviewService.statusArguments(includeUntracked: true, includeIgnored: false),
            ["status", "--porcelain=v2", "--branch", "-z", "-uall", "--ignored=no"]
        )
        XCTAssertEqual(
            StatusOverviewService.statusArguments(includeUntracked: false, includeIgnored: false),
            ["status", "--porcelain=v2", "--branch", "-z", "-uno", "--ignored=no"]
        )
        XCTAssertEqual(
            StatusOverviewService.statusArguments(includeUntracked: false, includeIgnored: true),
            ["status", "--porcelain=v2", "--branch", "-z", "-uall", "--ignored=matching"]
        )
    }

    func testKindsFromFixedStatus() throws {
        let records = [
            "# branch.oid 0123456789012345678901234567890123456789",
            "# branch.head main",
            "1 .M N... 100644 100644 100644 aaaaaaa aaaaaaa src/カート.swift",
            "1 A. N... 000000 100644 100644 0000000 bbbbbbb 新規.txt",
            "1 D. N... 100644 000000 000000 ccccccc 0000000 消した.txt",
            "1 .D N... 100644 100644 000000 ccccccc ccccccc 作業で消した.txt",
            "2 R. N... 100644 100644 100644 ddddddd ddddddd R100 新しい 名前.txt",
            "古い名前.txt",
            "u UU N... 100644 100644 100644 100644 eeeeeee fffffff 0000000 競合.txt",
            "? メモ.txt",
            "! build/",
        ]
        let data = Data(records.joined(separator: "\0").utf8) + Data([0])
        let report = try StatusParser.parse(data)
        let overview = StatusOverviewService.make(
            report: report, counts: ["src/カート.swift": LineCount(added: 3, deleted: 1)], upstream: "origin/main",
            aheadBehind: HistoryOperations.AheadBehind(ahead: 2, behind: 0)
        )
        XCTAssertEqual(overview.branch, "main")
        XCTAssertEqual(overview.upstream, "origin/main")
        XCTAssertEqual(overview.aheadBehind, HistoryOperations.AheadBehind(ahead: 2, behind: 0))
        let kinds = Dictionary(uniqueKeysWithValues: overview.files.map { ($0.path, $0.kind) })
        XCTAssertEqual(kinds, [
            "src/カート.swift": .modified, "新規.txt": .added, "消した.txt": .deleted, "作業で消した.txt": .deleted,
            "新しい 名前.txt": .renamed, "競合.txt": .conflicted, "メモ.txt": .untracked, "build": .ignored,
        ])
        let renamed = try XCTUnwrap(overview.files.first { $0.kind == .renamed })
        XCTAssertEqual(renamed.originalPath, "古い名前.txt")
        XCTAssertEqual(overview.files.first { $0.path == "src/カート.swift" }?.count, LineCount(added: 3, deleted: 1))
        XCTAssertTrue(try XCTUnwrap(overview.files.first { $0.kind == .ignored }).isDirectory)
        XCTAssertEqual(overview.files.map(\.path), overview.files.map(\.path).sorted(), "パスの順に並ぶ")
        XCTAssertEqual(StatusOverview.Kind.conflicted.rawValue, "Conflicted")
    }

    func testLoadFromRealRepository() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let bare = try await sandbox.makeBareRepository()
        let repo = try await RepositoryOperations.clone(url: bare, into: sandbox.path("作業"), runner: sandbox.runner)
        let service = StatusOverviewService(runner: sandbox.runner)

        // コミットが無いうちは、増減行数も上流との差も出さない。
        try repo.write("最初.txt", "1\n")
        var overview = try await service.load(root: repo.root)
        XCTAssertNil(overview.aheadBehind)
        XCTAssertEqual(overview.files.map(\.kind), [.untracked])
        XCTAssertNil(overview.files.first?.count)

        try repo.write("消す.txt", "x\n")
        try repo.write("名前.txt", "名前\n中身\n")
        try repo.write(".gitignore", "*.log\n")
        try await repo.commit(message: "土台", paths: ["最初.txt", "消す.txt", "名前.txt", ".gitignore"])
        try await repo.push(PushOptions(remote: "origin", setUpstream: true))
        try repo.write("最初.txt", "1\n2\n3\n")
        try await repo.commit(message: "送っていない", paths: ["最初.txt"])

        try repo.write("最初.txt", "1\n2\n")
        try repo.delete("消す.txt")
        try await repo.output(["mv", "名前.txt", "改名.txt"])
        try repo.write("新しい/メモ.txt", "メモ\n")
        try repo.write("出力.log", "log\n")

        overview = try await service.load(root: repo.root)
        XCTAssertEqual(overview.branch, "main")
        XCTAssertEqual(overview.upstream, "origin/main")
        XCTAssertEqual(overview.aheadBehind, HistoryOperations.AheadBehind(ahead: 1, behind: 0))
        var kinds = Dictionary(uniqueKeysWithValues: overview.files.map { ($0.path, $0.kind) })
        XCTAssertEqual(kinds, ["最初.txt": .modified, "消す.txt": .deleted, "改名.txt": .renamed, "新しい/メモ.txt": .untracked])
        XCTAssertEqual(overview.files.first { $0.path == "最初.txt" }?.count, LineCount(added: 0, deleted: 1))
        XCTAssertEqual(overview.files.first { $0.path == "消す.txt" }?.count, LineCount(added: 0, deleted: 1))
        XCTAssertEqual(overview.files.first { $0.path == "改名.txt" }?.originalPath, "名前.txt")

        overview = try await service.load(root: repo.root, includeUntracked: false, includeIgnored: true)
        kinds = Dictionary(uniqueKeysWithValues: overview.files.map { ($0.path, $0.kind) })
        XCTAssertEqual(kinds, ["最初.txt": .modified, "消す.txt": .deleted, "改名.txt": .renamed, "出力.log": .ignored])

        // 上流の無いブランチでは差を出さない。
        try await repo.createBranch(name: "topic/上流なし", switchTo: true)
        overview = try await service.load(root: repo.root)
        XCTAssertEqual(overview.branch, "topic/上流なし")
        XCTAssertNil(overview.upstream)
        XCTAssertNil(overview.aheadBehind)
    }
}
