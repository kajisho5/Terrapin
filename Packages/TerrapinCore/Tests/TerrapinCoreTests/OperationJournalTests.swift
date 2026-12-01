import XCTest
@testable import TerrapinCore

/// 操作の控えの読み書き。名前はすべて架空。
final class OperationJournalTests: XCTestCase {
    private var directory = ""
    private var journal: OperationJournal!
    private let root = "/Users/sample/Dev/sample-shop"

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-journal-\(UUID().uuidString)").path
        journal = OperationJournal(directory: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    private func makeRecord(_ id: String, branch: String = "feature/payment") -> OperationRecord {
        OperationRecord(
            id: id, kind: .branchDelete, detail: "origin/main", date: Date(timeIntervalSince1970: 1_700_000_000),
            headBefore: "main",
            changes: [OperationRecord.RefChange(ref: "refs/heads/" + branch, before: String(repeating: "a", count: 40), after: nil)],
            branchConfig: ["branch.\(branch).remote": "origin", "branch.\(branch).merge": "refs/heads/" + branch]
        )
    }

    func testFileNameIsStableHashOfThePath() {
        // FNV-1a（64 ビット）。空の入力は初めの値、"a" は公開されている確認用の値。
        XCTAssertEqual(OperationJournal.fileName(for: ""), "cbf29ce484222325.json")
        XCTAssertEqual(OperationJournal.fileName(for: "a"), "af63dc4c8601ec8c.json")
        XCTAssertEqual(journal.path(for: root), directory + "/" + OperationJournal.fileName(for: root))
        XCTAssertNotEqual(journal.path(for: root), journal.path(for: root + "-2"))
        XCTAssertEqual(OperationJournal.defaultDirectory, NSHomeDirectory() + "/Library/Application Support/Terrapin/undo")
    }

    func testMissingFileMeansNoRecords() throws {
        XCTAssertEqual(try journal.records(for: root), [])
        XCTAssertNil(try journal.record(id: "one", for: root))
        try journal.remove(id: "one", for: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory))
    }

    func testSaveReadReplaceAndRemove() throws {
        XCTAssertEqual(try journal.save(makeRecord("one"), for: root), [])
        XCTAssertEqual(try journal.save(makeRecord("two", branch: "fix/tax-rounding"), for: root), [])
        XCTAssertEqual(try journal.records(for: root).map(\.id), ["two", "one"])   // 新しいものが先頭
        XCTAssertEqual(try journal.record(id: "one", for: root), makeRecord("one"))

        var changed = makeRecord("one")
        changed.changes[0].undoneAt = Date(timeIntervalSince1970: 1_700_000_600)
        changed.undoneAt = Date(timeIntervalSince1970: 1_700_000_600)
        try journal.save(changed, for: root)
        XCTAssertEqual(try journal.records(for: root).map(\.id), ["two", "one"])   // 置き換えでは順番を変えない
        XCTAssertEqual(try journal.record(id: "one", for: root), changed)

        // 別のリポジトリの控えとは混ざらない。
        XCTAssertEqual(try journal.records(for: root + "-2"), [])

        try journal.remove(id: "two", for: root)
        XCTAssertEqual(try journal.records(for: root).map(\.id), ["one"])
        let text = try String(contentsOfFile: journal.path(for: root), encoding: .utf8)
        XCTAssertTrue(text.contains("\"version\" : 1"))
        XCTAssertTrue(text.contains("\"root\" : \"\\/Users\\/sample\\/Dev\\/sample-shop\"") || text.contains("\"root\" : \"/Users/sample/Dev/sample-shop\""))
    }

    func testKeepsOnlyTheNewestRecords() throws {
        for index in 0..<OperationJournal.maximumRecords {
            XCTAssertEqual(try journal.save(makeRecord("r\(index)"), for: root), [])
        }
        let dropped = try journal.save(makeRecord("newest"), for: root)
        XCTAssertEqual(dropped.map(\.id), ["r0"])
        let ids = try journal.records(for: root).map(\.id)
        XCTAssertEqual(ids.count, OperationJournal.maximumRecords)
        XCTAssertEqual(ids.first, "newest")
        XCTAssertFalse(ids.contains("r0"))
    }

    func testUnreadableFilesAreReportedNotIgnored() throws {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = journal.path(for: root)

        try Data("not json".utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertThrowsError(try journal.records(for: root)) { error in
            guard case OperationJournalError.invalidFormat(let failed, _) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(failed, path)
        }
        // 読めないファイルを、新しい控えで上書きしない。
        XCTAssertThrowsError(try journal.save(makeRecord("one"), for: root))
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "not json")

        try Data(#"{"version": 2, "root": "/Users/sample/Dev/sample-shop", "records": []}"#.utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertThrowsError(try journal.records(for: root)) { XCTAssertEqual($0 as? OperationJournalError, .unsupportedVersion(2)) }

        try Data(#"{"version": 1, "root": "/Users/sample/Dev/other-shop", "records": []}"#.utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertThrowsError(try journal.records(for: root)) {
            XCTAssertEqual($0 as? OperationJournalError, .belongsToAnotherRepository(path: path, root: "/Users/sample/Dev/other-shop"))
        }
        XCTAssertEqual(
            OperationJournalError.unsupportedVersion(2).message, "操作の控えのファイルのバージョン 2 には対応していません。"
        )
    }
}

/// 掃除の窓の識別子。
final class BranchCleanupIdentifierTests: XCTestCase {
    func testShortNamesAreKeptAndLongNamesAreCutWithoutColliding() {
        XCTAssertEqual(BranchCleanupIdentifier.make("branch-cleanup-row-", "feature/payment"), "branch-cleanup-row-feature/payment")
        let long = "feature/" + String(repeating: "決済", count: 100)
        let first = BranchCleanupIdentifier.make("branch-cleanup-restore-", long + "-a")
        let second = BranchCleanupIdentifier.make("branch-cleanup-restore-", long + "-b")
        XCTAssertLessThanOrEqual(first.utf16.count, BranchCleanupIdentifier.limit)
        XCTAssertLessThanOrEqual(second.utf16.count, BranchCleanupIdentifier.limit)
        XCTAssertTrue(first.hasPrefix("branch-cleanup-restore-feature/決済"))
        XCTAssertNotEqual(first, second)
        // 絵文字（UTF-16 で 2 単位）の途中では切らない。
        let emoji = BranchCleanupIdentifier.make("branch-cleanup-check-", String(repeating: "🐢", count: 80))
        XCTAssertLessThanOrEqual(emoji.utf16.count, BranchCleanupIdentifier.limit)
        XCTAssertTrue(emoji.hasPrefix("branch-cleanup-check-🐢"))
    }
}
