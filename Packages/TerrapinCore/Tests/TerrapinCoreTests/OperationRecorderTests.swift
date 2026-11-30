import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 操作の前後で控えを取る処理（Issue #89）。本物の git で、使い捨てのリポジトリに対して確かめる。名前はすべて架空。
final class OperationRecorderTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var ops: RepositoryOperations!
    private var history: HistoryOperations!
    private var journal: OperationJournal!
    private var recorder: OperationRecorder!
    private var problems: ProblemCollector!

    override func setUp() async throws {
        sandbox = try GitSandbox()
        ops = try await sandbox.makeRepository("sample-shop")
        history = HistoryOperations(root: ops.root, runner: sandbox.runner)
        journal = OperationJournal(directory: sandbox.path("undo"))
        let collector = ProblemCollector()
        problems = collector
        recorder = OperationRecorder(root: ops.root, runner: sandbox.runner, journal: journal) { collector.add($0) }
        try ops.write("README.md", "v1\n")
        try await ops.output(["add", "-A"])
        try await ops.output(["commit", "-m", "first"])
        try ops.write("README.md", "v2\n")
        try await ops.output(["commit", "-am", "second"])
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private func records() throws -> [OperationRecord] {
        try journal.records(for: ops.root)
    }

    private func undoRefs() async throws -> [String] {
        try await UndoRefs.existing(runner: sandbox.runner, root: ops.root)
    }

    // MARK: - 読み取り

    func testParseRefSnapshot() throws {
        let a = String(repeating: "a", count: 40)
        let b = String(repeating: "b", count: 40)
        let data = Data("refs/heads/feature/決済\u{0}\(a)\u{0} \u{0}\nrefs/heads/main\u{0}\(b)\u{0}*\u{0}\nrefs/stash\u{0}\(a)\u{0} \u{0}\n".utf8)
        let parsed = try HistoryOperations.parseRefSnapshot(data)
        XCTAssertEqual(parsed.refs, ["refs/heads/feature/決済": a, "refs/heads/main": b, "refs/stash": a])
        XCTAssertEqual(parsed.current, "refs/heads/main")
        let empty = try HistoryOperations.parseRefSnapshot(Data())
        XCTAssertEqual(empty.refs, [:])
        XCTAssertNil(empty.current)
        XCTAssertThrowsError(try HistoryOperations.parseRefSnapshot(Data("refs/heads/main\u{0}\(a)\u{0}".utf8)))
        XCTAssertThrowsError(try HistoryOperations.parseRefSnapshot(Data("main\u{0}\(a)\u{0}*\u{0}\n".utf8)))
    }

    func testRefSnapshotReadsBranchesStashAndHead() async throws {
        let head = try await ops.output(["rev-parse", "HEAD"])
        var snapshot = try await history.refSnapshot()
        XCTAssertEqual(snapshot.refs, ["refs/heads/main": head])
        XCTAssertEqual(snapshot.headRef, "refs/heads/main")
        XCTAssertEqual(snapshot.headCommit, head)
        XCTAssertEqual(snapshot.headDescription, "main")

        try ops.write("README.md", "stashed\n")
        try await ops.output(["stash", "push", "-q"])
        try await ops.output(["checkout", "-q", "--detach", "HEAD~1"])
        let detached = try await ops.output(["rev-parse", "HEAD"])
        snapshot = try await history.refSnapshot()
        XCTAssertNotNil(snapshot.refs["refs/stash"])
        XCTAssertNil(snapshot.headRef)
        XCTAssertEqual(snapshot.headCommit, detached)
        XCTAssertEqual(snapshot.headDescription, detached)

        // まだコミットの無いブランチ。
        try await ops.output(["checkout", "-q", "--orphan", "feature/empty"])
        snapshot = try await history.refSnapshot()
        XCTAssertEqual(snapshot.headRef, "refs/heads/feature/empty")
        XCTAssertNil(snapshot.headCommit)
        XCTAssertEqual(snapshot.headDescription, "feature/empty")
    }

    // MARK: - 控えの中身

    func testRecordsTheKindDetailAndPositions() async throws {
        let before = try await ops.output(["rev-parse", "HEAD"])
        let target = try await ops.output(["rev-parse", "HEAD~1"])
        let history = self.history!
        try await recorder.record(.reset(.soft)) { try await history.reset(to: "HEAD~1", mode: .soft) }
        let record = try XCTUnwrap(try records().first)
        XCTAssertEqual(record.kind, .reset)
        XCTAssertEqual(record.resetMode, .soft)
        XCTAssertEqual(record.headBefore, "main")
        XCTAssertEqual(record.headAfter, "main")
        XCTAssertEqual(record.headCommitBefore, before)
        XCTAssertEqual(record.headCommitAfter, target)
        XCTAssertEqual(record.changes, [OperationRecord.RefChange(ref: "refs/heads/main", before: before, after: target)])
        XCTAssertNil(record.snapshot)
        XCTAssertNil(record.indexTree)
        XCTAssertNil(record.problem)
        XCTAssertNil(record.undoneAt)
        XCTAssertEqual(problems.messages, [])

        XCTAssertEqual(RecordedOperation.commit(amend: false).kind, .commit)
        XCTAssertEqual(RecordedOperation.commit(amend: true).kind, .amend)
        XCTAssertEqual(RecordedOperation.merge(ref: "feature/payment").detail, "feature/payment")
        XCTAssertEqual(RecordedOperation.rebase(upstream: "origin/main").detail, "origin/main")
        XCTAssertEqual(RecordedOperation.push.kind, .push)
        XCTAssertEqual(RecordedOperation.remoteDelete(name: "origin/feature/payment").kind, .remoteDelete)
        XCTAssertTrue(OperationRecord.Kind.push.changesRemote)
        XCTAssertFalse(OperationRecord.Kind.reset.changesRemote)
        for mode in [HistoryOperations.ResetMode.soft, .mixed, .hard, .keep] {
            var copy = record
            copy = OperationRecord(id: copy.id, kind: .reset, detail: RecordedOperation.reset(mode).detail, date: copy.date, headBefore: "main")
            XCTAssertEqual(copy.resetMode, mode)
        }
    }

    /// 失敗した操作は控えない。控えのために結んだ参照も残さない。
    func testFailedOperationLeavesNoRecordAndNoRefs() async throws {
        try ops.write("README.md", "local change\n")
        let history = self.history!
        do {
            try await recorder.record(.reset(.hard)) { try await history.reset(to: "no-such-commit", mode: .hard) }
            XCTFail("失敗しなかった")
        } catch is GitError {}
        XCTAssertEqual(try records(), [])
        let refs = try await undoRefs()
        XCTAssertEqual(refs, [])
        XCTAssertEqual(try ops.read("README.md"), "local change\n")
    }

    /// 次の操作を控えたら、前の控えのために結んだコミットは手放す（取り消せるのは直前の 1 件だけ）。
    func testTheNextRecordReleasesTheRefsOfThePreviousOne() async throws {
        try ops.write("README.md", "local change\n")
        let history = self.history!
        try await recorder.record(.reset(.hard)) { try await history.reset(to: "HEAD~1", mode: .hard) }
        let first = try XCTUnwrap(try records().first)
        var refs = try await undoRefs()
        XCTAssertEqual(refs, [UndoRefs.prefix + first.id + "/snapshot"])
        try ops.write("README.md", "next\n")
        let ops = self.ops!
        try await recorder.record(.commit(amend: false)) { try await ops.commit(message: "next", paths: ["README.md"]) }
        refs = try await undoRefs()
        XCTAssertEqual(refs, [])
        XCTAssertEqual(try records().map(\.kind), [.commit, .reset])
    }

    /// ブランチの削除の控えは、Clean Up Branches の窓の「元に戻す」が使うので、次の操作のあとも参照を残す。
    func testBranchDeleteRefsSurviveTheNextRecord() async throws {
        try await ops.output(["branch", "feature/payment"])
        let history = self.history!
        try await recorder.record(.branchDelete(name: "feature/payment")) {
            try await history.deleteBranch("feature/payment", force: true)
        }
        let deleted = try XCTUnwrap(try records().first)
        try await recorder.record(.reset(.soft)) { try await history.reset(to: "HEAD~1", mode: .soft) }
        let refs = try await undoRefs()
        XCTAssertEqual(refs, [UndoRefs.name(recordID: deleted.id, index: 0)])
        try await history.restoreDeletedBranch("feature/payment", recordID: deleted.id, journal: journal)
    }

    // MARK: - 控えを取れないとき

    /// 控えを書けなくても、操作は止めない。理由は知らせる（握りつぶさない）。
    func testOperationSucceedsEvenWhenTheJournalCannotBeWritten() async throws {
        // 保存先のフォルダの名前で、ふつうのファイルを置く。
        try Data("not a folder".utf8).write(to: URL(fileURLWithPath: journal.directory))
        let target = try await ops.output(["rev-parse", "HEAD~1"])
        let history = self.history!
        try await recorder.record(.reset(.soft)) { try await history.reset(to: "HEAD~1", mode: .soft) }
        let head = try await ops.output(["rev-parse", "HEAD"])
        XCTAssertEqual(head, target, "控えを書けないせいで、操作が止まった")
        XCTAssertEqual(problems.messages.count, 1)
        XCTAssertTrue(problems.messages[0].contains("reset"), problems.messages[0])
    }

    /// 操作の前の状態を読めなかったときは、取り消せない控えを書く（Undo の窓が理由を出せるように）。
    func testCaptureFailureIsRecordedAsAProblem() async throws {
        let broken = GitRunner(gitPath: sandbox.path("no-such-git"), environment: sandbox.runner.baseEnvironment)
        let collector = ProblemCollector()
        // 控えだけが失敗するよう、控えの読み取りには動かない git を渡す。操作そのものは本物の git で行う。
        let failing = OperationRecorder(root: ops.root, runner: broken, journal: journal) { collector.add($0) }
        let target = try await ops.output(["rev-parse", "HEAD~1"])
        let history = self.history!
        try await failing.record(.reset(.hard)) { try await history.reset(to: "HEAD~1", mode: .hard) }
        let head = try await ops.output(["rev-parse", "HEAD"])
        XCTAssertEqual(head, target)
        XCTAssertFalse(collector.messages.isEmpty)
        let record = try XCTUnwrap(try records().first)
        XCTAssertEqual(record.kind, .reset)
        XCTAssertEqual(record.problem, .captureFailed)
        XCTAssertEqual(record.changes, [])
        let plan = try await history.undoPlan(journal: journal)
        XCTAssertEqual(plan.blocker, .captureFailed)
    }

    /// Merge の競合を解決して終わらせるコミットは、取り消せない控えにする。
    func testCommitThatConcludesAMergeIsNotUndoable() async throws {
        try await ops.output(["checkout", "-q", "-b", "feature/conflict", "HEAD~1"])
        try ops.write("README.md", "theirs\n")
        try await ops.output(["commit", "-am", "theirs"])
        try await ops.output(["checkout", "-q", "main"])
        let result = try await history.merge(ref: "feature/conflict")
        guard case .conflicted = result else { return XCTFail("競合しなかった: \(result)") }
        try ops.write("README.md", "resolved\n")
        try await ops.output(["add", "README.md"])
        let ops = self.ops!
        try await recorder.record(.commit(amend: false)) { try await ops.output(["commit", "-m", "merge resolved"]) }
        let record = try XCTUnwrap(try records().first)
        XCTAssertEqual(record.problem, .wasInProgress)
        let plan = try await history.undoPlan(journal: journal)
        XCTAssertEqual(plan.blocker, .wasInProgress)
    }

    // MARK: - 保存の形

    /// #86 のときの控え（新しい欄が無い）も読める。新しい欄は、書いて読み直しても同じ。
    func testOldRecordsStillDecodeAndNewFieldsRoundTrip() throws {
        let old = """
        {"records":[{"branchConfig":{"branch.feature\\/payment.remote":"origin"},"changes":[{"ref":"refs\\/heads\\/feature\\/payment",
        "before":"\(String(repeating: "a", count: 40))"}],"date":"2026-11-30T10:00:00Z","detail":"origin\\/main","headBefore":"main",
        "id":"one","kind":"branchDelete"}],"root":"\(ops.root)","version":1}
        """
        try FileManager.default.createDirectory(atPath: journal.directory, withIntermediateDirectories: true)
        try Data(old.utf8).write(to: URL(fileURLWithPath: journal.path(for: ops.root)))
        let loaded = try XCTUnwrap(try records().first)
        XCTAssertEqual(loaded.kind, .branchDelete)
        XCTAssertNil(loaded.headAfter)
        XCTAssertNil(loaded.stash)
        XCTAssertNil(loaded.problem)

        let full = OperationRecord(
            id: "two", kind: .stashDrop, detail: "", date: Date(timeIntervalSince1970: 1_700_000_000), headBefore: "main",
            headAfter: "main", headCommitBefore: String(repeating: "b", count: 40), headCommitAfter: String(repeating: "b", count: 40),
            indexTree: String(repeating: "c", count: 40),
            stash: OperationRecord.DroppedStash(commit: String(repeating: "d", count: 40), message: "On main: 作業中", topAfter: nil),
            problem: .wasInProgress
        )
        try journal.save(full, for: ops.root)
        XCTAssertEqual(try journal.record(id: "two", for: ops.root), full)
        XCTAssertEqual(try records().map(\.id), ["two", "one"])
    }
}
