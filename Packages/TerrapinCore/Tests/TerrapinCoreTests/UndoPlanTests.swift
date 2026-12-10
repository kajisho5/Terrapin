import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 直前の操作を取り消す（Issue #89）。本物の git で、使い捨てのリポジトリに対して
/// 「操作 → 取り消し → 操作の前と同じ（HEAD・ブランチ・索引・作業フォルダ・Stash の一覧）」を確かめる。名前はすべて架空。
/// 確かめるのは `rev-parse`・`for-each-ref`・`ls-files`・`status`・ファイルの中身で、git の出力の文面には頼らない。
final class UndoPlanTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var ops: RepositoryOperations!
    private var history: HistoryOperations!
    private var journal: OperationJournal!
    private var recorder: OperationRecorder!
    private var problems: ProblemCollector!

    /// コミットが 3 つある main を作る。
    override func setUp() async throws {
        sandbox = try GitSandbox()
        ops = try await sandbox.makeRepository("sample-shop")
        history = HistoryOperations(root: ops.root, runner: sandbox.runner)
        journal = OperationJournal(directory: sandbox.path("undo"))
        let collector = ProblemCollector()
        problems = collector
        recorder = OperationRecorder(root: ops.root, runner: sandbox.runner, journal: journal) { collector.add($0) }
        try ops.write("README.md", "v1\n")
        try ops.write("cart.txt", "cart v1\n")
        try ops.write("total.txt", "total v1\n")
        try await git(["add", "-A"])
        try await git(["commit", "-m", "Add cart view"])
        try ops.write("cart.txt", "cart v2\n")
        try await git(["commit", "-am", "Add quantity"])
        try ops.write("total.txt", "total v2\n")
        try ops.write("tax.txt", "tax v1\n")
        try await git(["add", "-A"])
        try await git(["commit", "-m", "Add total calculation"])
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    // MARK: - 準備

    @discardableResult
    private func git(_ arguments: [String]) async throws -> String {
        try await ops.output(arguments)
    }

    /// リポジトリの状態の写し。前後で比べる。
    private struct RepositoryPicture: Equatable {
        var head: String
        var headRef: String
        var branches: String
        var index: String
        var status: [String: String]
        var files: [String: String]
        var stashes: [String]
        var config: String
    }

    private func picture() async throws -> RepositoryPicture {
        var head = "(unborn)"
        do { head = try await git(["rev-parse", "--verify", "-q", "HEAD"]) } catch let error as GitError where error.exitCode == 1 {}
        var headRef = "(detached)"
        do { headRef = try await git(["symbolic-ref", "-q", "HEAD"]) } catch let error as GitError where error.exitCode == 1 {}
        var files: [String: String] = [:]
        let enumerator = FileManager.default.enumerator(atPath: ops.root)
        while let path = enumerator?.nextObject() as? String {
            if path == ".git" || path.hasPrefix(".git/") { continue }
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: ops.root + "/" + path, isDirectory: &isDirectory)
            if exists, !isDirectory.boolValue { files[path] = try ops.read(path) }
        }
        var config = ""
        do {
            config = try await git(["config", "--local", "--get-regexp", "^branch\\."])
        } catch let error as GitError where error.exitCode == 1 {}
        return RepositoryPicture(
            head: head, headRef: headRef,
            branches: try await git(["for-each-ref", "--format=%(refname) %(objectname)", "refs/heads"]),
            index: try await git(["ls-files", "-s"]), status: try await ops.statusCodes(), files: files,
            stashes: try await history.stashCommits(), config: config
        )
    }

    /// 索引に載せた変更・載せていない変更・索引に足した新しいファイル・未追跡のファイルを作る。
    private func makeLocalChanges() async throws {
        try ops.write("README.md", "v1\nstaged\n")
        try await git(["add", "README.md"])
        try ops.write("cart.txt", "cart v2\nunstaged\n")
        try ops.write("coupon.txt", "new and staged\n")
        try await git(["add", "coupon.txt"])
        try ops.write("notes.txt", "untracked\n")
    }

    private func plan() async throws -> UndoPlan {
        try await history.undoPlan(journal: journal)
    }

    /// 計画を作り、取り消せることを確かめてから取り消す。
    @discardableResult
    private func undo(stashFirst: Bool = false, file: StaticString = #filePath, line: UInt = #line) async throws -> UndoOutcome {
        let plan = try await plan()
        XCTAssertNil(plan.blocker, file: file, line: line)
        let id = try XCTUnwrap(plan.record?.id, file: file, line: line)
        return try await history.undoLastOperation(recordID: id, stashFirst: stashFirst, journal: journal)
    }

    private func assertBlocked(
        _ expected: (UndoPlan.Blocker) -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let before = try await picture()
        let plan = try await plan()
        let blocker = try XCTUnwrap(plan.blocker, "取り消せることになっている", file: file, line: line)
        XCTAssertTrue(expected(blocker), "理由が違う: \(blocker)", file: file, line: line)
        XCTAssertFalse(plan.canUndo, file: file, line: line)
        XCTAssertFalse(UndoText.reason(blocker).isEmpty, file: file, line: line)
        if let id = plan.record?.id {
            do {
                try await history.undoLastOperation(recordID: id, stashFirst: true, journal: journal)
                XCTFail("取り消せてしまった", file: file, line: line)
            } catch let error as UndoError {
                XCTAssertEqual(error, .blocked(blocker), file: file, line: line)
                XCTAssertFalse(error.message.isEmpty, file: file, line: line)
            }
        }
        let after = try await picture()
        XCTAssertEqual(after, before, "取り消せないのに、リポジトリが変わった", file: file, line: line)
    }

    private func undoRefs() async throws -> [String] {
        try await UndoRefs.existing(runner: sandbox.runner, root: ops.root)
    }

    // MARK: - Commit と Amend

    func testUndoCommitMovesTheTipBackAndKeepsTheChangesInTheIndex() async throws {
        let before = try await picture()
        try ops.write("cart.txt", "cart v3\n")
        try ops.write("receipt.txt", "new file\n")
        let ops = self.ops!
        try await recorder.record(.commit(amend: false)) {
            try await ops.commit(message: "Add receipt", paths: ["cart.txt", "receipt.txt"])
        }
        let committed = try await git(["rev-parse", "HEAD"])
        XCTAssertNotEqual(committed, before.head)

        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        XCTAssertEqual(plan.record?.kind, .commit)
        XCTAssertEqual(plan.effect, .keepsIndex)
        XCTAssertEqual(plan.afterSubject, "Add receipt")
        XCTAssertEqual(plan.rows.count, 1)
        XCTAssertEqual(plan.rows[0].ref, "refs/heads/main")
        XCTAssertTrue(plan.rows[0].isHead)
        XCTAssertEqual(plan.rows[0].current, committed)
        XCTAssertEqual(plan.rows[0].target, before.head)
        XCTAssertEqual(plan.rows[0].targetSubject, "Add total calculation")
        XCTAssertEqual(plan.rows[0].returning, 0)
        XCTAssertEqual(plan.rows[0].leaving, 1)
        XCTAssertFalse(plan.needsStash)
        XCTAssertFalse(plan.isPushed)

        let outcome = try await undo()
        XCTAssertFalse(outcome.stashedChanges)
        let after = try await picture()
        XCTAssertEqual(after.head, before.head)
        XCTAssertEqual(after.headRef, before.headRef)
        XCTAssertEqual(after.branches, before.branches)
        XCTAssertEqual(after.stashes, before.stashes)
        // 変更は索引に残る（作業フォルダの中身は、コミットしたときのまま）。
        XCTAssertEqual(after.files["cart.txt"], "cart v3\n")
        XCTAssertEqual(after.files["receipt.txt"], "new file\n")
        XCTAssertEqual(after.status, ["cart.txt": "M.", "receipt.txt": "A."])
        // コミットそのものは消えていない（Reflog から辿れる）。
        let value1 = try await git(["rev-parse", "HEAD@{1}"])
        XCTAssertEqual(value1, committed)
    }

    func testUndoAmendRestoresThePreviousCommit() async throws {
        let before = try await picture()
        try ops.write("total.txt", "total v3\n")
        let ops = self.ops!
        try await recorder.record(.commit(amend: true)) {
            try await ops.commit(message: "Add total calculation (fixed)", paths: ["total.txt"], amend: true)
        }
        let value2 = try await git(["rev-parse", "HEAD"])
        XCTAssertNotEqual(value2, before.head)
        let plan = try await plan()
        XCTAssertEqual(plan.record?.kind, .amend)
        XCTAssertEqual(plan.rows[0].returning, 1)
        XCTAssertEqual(plan.rows[0].leaving, 1)

        try await undo()
        let after = try await picture()
        XCTAssertEqual(after.head, before.head)
        XCTAssertEqual(after.branches, before.branches)
        let value3 = try await git(["log", "-1", "--format=%s"])
        XCTAssertEqual(value3, "Add total calculation")
        XCTAssertEqual(after.files["total.txt"], "total v3\n")
        XCTAssertEqual(after.status, ["total.txt": "M."])
    }

    func testUndoTheFirstCommitGoesBackToAnUnbornBranch() async throws {
        let fresh = try await sandbox.makeRepository("new-shop")
        let freshHistory = HistoryOperations(root: fresh.root, runner: sandbox.runner)
        let freshRecorder = OperationRecorder(root: fresh.root, runner: sandbox.runner, journal: journal)
        try fresh.write("README.md", "hello\n")
        try fresh.write("draft.txt", "untracked\n")
        try await freshRecorder.record(.commit(amend: false)) { try await fresh.commit(message: "first", paths: ["README.md"]) }
        let value4 = try await fresh.commitCount()
        XCTAssertEqual(value4, 1)

        let plan = try await freshHistory.undoPlan(journal: journal)
        XCTAssertNil(plan.blocker)
        XCTAssertNil(plan.rows[0].target)
        try await freshHistory.undoLastOperation(recordID: try XCTUnwrap(plan.record?.id), stashFirst: false, journal: journal)
        // まだコミットが無い状態に戻り、ファイルは索引に載ったまま。
        do {
            try await fresh.output(["rev-parse", "--verify", "-q", "HEAD"])
            XCTFail("HEAD がまだある")
        } catch let error as GitError {
            XCTAssertEqual(error.exitCode, 1)
        }
        let value5 = try await fresh.output(["symbolic-ref", "HEAD"])
        XCTAssertEqual(value5, "refs/heads/main")
        let value6 = try await fresh.statusCodes()
        XCTAssertEqual(value6, ["README.md": "A.", "draft.txt": "??"])
    }

    func testUndoCommitOnADetachedHead() async throws {
        try await git(["checkout", "-q", "--detach", "HEAD"])
        let before = try await picture()
        try ops.write("cart.txt", "cart detached\n")
        let ops = self.ops!
        try await recorder.record(.commit(amend: false)) { try await ops.commit(message: "detached work", paths: ["cart.txt"]) }
        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        XCTAssertEqual(plan.rows.map(\.ref), ["HEAD"])
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after.head, before.head)
        XCTAssertEqual(after.headRef, "(detached)")
        XCTAssertEqual(after.branches, before.branches)
    }

    func testCommitThatWasAlreadyPushedIsFlagged() async throws {
        let remote = try await sandbox.makeBareRepository("origin.git")
        try await git(["remote", "add", "origin", remote])
        try await git(["push", "-q", "-u", "origin", "main"])
        try ops.write("cart.txt", "cart v3\n")
        let ops = self.ops!
        try await recorder.record(.commit(amend: false)) { try await ops.commit(message: "Add coupon", paths: ["cart.txt"]) }
        var plan = try await plan()
        XCTAssertFalse(plan.isPushed)
        try await git(["push", "-q", "origin", "main"])
        plan = try await self.plan()
        XCTAssertNil(plan.blocker)
        XCTAssertTrue(plan.isPushed)
    }

    // MARK: - Reset

    private func runReset(_ mode: HistoryOperations.ResetMode, to target: String) async throws {
        let history = self.history!
        try await recorder.record(.reset(mode)) { try await history.reset(to: target, mode: mode) }
    }

    func testUndoResetSoftRestoresEverything() async throws {
        try await makeLocalChanges()
        let before = try await picture()
        try await runReset(.soft, to: "HEAD~2")
        let value7 = try await picture()
        XCTAssertNotEqual(value7, before)
        let plan = try await plan()
        XCTAssertEqual(plan.effect, .keepsIndex)
        XCTAssertEqual(plan.rows[0].returning, 2)
        XCTAssertEqual(plan.rows[0].leaving, 0)
        XCTAssertEqual(plan.rows[0].targetSubject, "Add total calculation")
        XCTAssertFalse(plan.needsStash)
        let value8 = try await undoRefs()
        XCTAssertEqual(value8, [], "Soft は参照だけで戻せるので、何も結ばない")
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
    }

    func testUndoResetMixedRestoresTheIndexWithoutTouchingTheWorkingTree() async throws {
        try await makeLocalChanges()
        let before = try await picture()
        try await runReset(.mixed, to: "HEAD~2")
        let value9 = try await picture()
        XCTAssertNotEqual(value9, before)
        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        XCTAssertEqual(plan.effect, .restoresIndex)
        XCTAssertEqual(plan.savedFiles, ["README.md", "coupon.txt"], "索引に載せていたファイル")
        XCTAssertFalse(plan.needsStash, "作業フォルダを書き換えないので、退避は要らない")
        let id = try XCTUnwrap(plan.record?.id)
        let value10 = try await undoRefs()
        XCTAssertEqual(value10, [UndoRefs.prefix + id + "/index"])

        let outcome = try await undo()
        XCTAssertFalse(outcome.stashedChanges)
        let after = try await picture()
        XCTAssertEqual(after, before)
        let value11 = try await undoRefs()
        XCTAssertEqual(value11, [], "取り消したあとは、控えの参照を残さない")
    }

    /// Mixed のあとに作業フォルダを編集していても、その編集は残したまま戻る。
    func testUndoResetMixedKeepsEditsMadeAfterTheReset() async throws {
        let before = try await picture()
        try await runReset(.mixed, to: "HEAD~1")
        try ops.write("cart.txt", "edited after reset\n")
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after.head, before.head)
        XCTAssertEqual(after.index, before.index)
        XCTAssertEqual(after.files["cart.txt"], "edited after reset\n")
        XCTAssertEqual(after.status, ["cart.txt": ".M"])
        XCTAssertEqual(after.stashes, [])
    }

    func testUndoResetHardRestoresTheUncommittedChanges() async throws {
        try await makeLocalChanges()
        let before = try await picture()
        try await runReset(.hard, to: "HEAD~2")
        let reset = try await picture()
        XCTAssertEqual(reset.status, ["notes.txt": "??"], "Hard は未追跡のファイルを消さない")
        XCTAssertNil(reset.files["coupon.txt"])

        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        let target = try XCTUnwrap(plan.rows[0].target)
        XCTAssertEqual(plan.effect, .resetsWorktree(target: target))
        XCTAssertEqual(target, before.head)
        XCTAssertEqual(plan.savedFiles, ["README.md", "cart.txt", "coupon.txt"])
        XCTAssertEqual(plan.dirtyFiles, [], "未追跡のファイルだけなら、退避は要らない")
        let record = try XCTUnwrap(plan.record)
        XCTAssertNotNil(record.snapshot)
        let value12 = try await undoRefs()
        XCTAssertEqual(value12, [UndoRefs.prefix + record.id + "/snapshot"])

        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
        let value13 = try await undoRefs()
        XCTAssertEqual(value13, [])
    }

    func testUndoResetHardWithoutLocalChanges() async throws {
        let before = try await picture()
        try await runReset(.hard, to: "HEAD~2")
        let plan = try await plan()
        XCTAssertNil(plan.record?.snapshot)
        XCTAssertEqual(plan.savedFiles, [])
        let value14 = try await undoRefs()
        XCTAssertEqual(value14, [])
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
    }

    /// Hard のあとに変更があれば、退避してからでないと取り消さない。退避した変更は Stash に残る。
    func testUndoResetHardStashesChangesMadeAfterTheReset() async throws {
        try ops.write("README.md", "v1\nbefore reset\n")
        let before = try await picture()
        try await runReset(.hard, to: "HEAD~2")
        try ops.write("cart.txt", "edited after reset\n")
        // 戻す先にあるファイル（tax.txt）と同じ場所に、未追跡のファイルを作る。退避しないと上書きされる。
        try ops.write("tax.txt", "my own notes\n")
        try ops.write("notes.txt", "unrelated untracked\n")

        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        XCTAssertEqual(plan.dirtyFiles, ["cart.txt", "tax.txt"])
        XCTAssertTrue(plan.needsStash)
        XCTAssertTrue(plan.stashIncludesUntracked)
        let id = try XCTUnwrap(plan.record?.id)
        let untouched = try await picture()
        do {
            try await history.undoLastOperation(recordID: id, stashFirst: false, journal: journal)
            XCTFail("退避せずに取り消せてしまった")
        } catch let error as UndoError {
            XCTAssertEqual(error, .stashRequired)
        }
        let stillUntouched = try await picture()
        XCTAssertEqual(stillUntouched, untouched, "退避を選んでいないのに、リポジトリが変わった")

        let outcome = try await undo(stashFirst: true)
        XCTAssertTrue(outcome.stashedChanges)
        let after = try await picture()
        XCTAssertEqual(after.head, before.head)
        XCTAssertEqual(after.files["README.md"], "v1\nbefore reset\n")
        XCTAssertEqual(after.files["cart.txt"], "cart v2\n")
        XCTAssertEqual(after.files["tax.txt"], "tax v1\n")
        XCTAssertEqual(after.status, ["README.md": ".M"])
        XCTAssertEqual(after.index, before.index)
        // 退避した変更は Stash に残っている。
        XCTAssertEqual(after.stashes.count, 1)
        let value15 = try await git(["log", "-g", "-1", "--format=%gs", "refs/stash"]).hasSuffix(HistoryOperations.undoStashMessage)
        XCTAssertEqual(value15, true)
        let value16 = try await git(["show", "stash@{0}:cart.txt"])
        XCTAssertEqual(value16, "edited after reset")
        let value17 = try await git(["show", "stash@{0}^3:tax.txt"])
        XCTAssertEqual(value17, "my own notes")
    }

    func testUndoResetKeepRestoresTheLocalChanges() async throws {
        // Keep は、戻す先と違うファイル（total.txt・tax.txt）に変更があると止まる。違わないファイルに変更を作る。
        try ops.write("README.md", "v1\nstaged\n")
        try await git(["add", "README.md"])
        try ops.write("cart.txt", "cart v2\nunstaged\n")
        try ops.write("notes.txt", "untracked\n")
        let before = try await picture()
        try await runReset(.keep, to: "HEAD~1")
        let reset = try await picture()
        XCTAssertEqual(reset.status, ["README.md": ".M", "cart.txt": ".M", "notes.txt": "??"])

        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        XCTAssertEqual(plan.effect, .keepsLocalChanges(target: before.head))
        XCTAssertEqual(plan.savedFiles, ["README.md"])
        XCTAssertFalse(plan.needsStash, "戻すファイルと重ならない変更は、残したまま戻せる")
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
    }

    /// Keep のあとに、戻すファイルを編集していたら、退避してから戻す。
    func testUndoResetKeepStashesOverlappingEdits() async throws {
        try ops.write("README.md", "v1\nkept\n")
        let before = try await picture()
        try await runReset(.keep, to: "HEAD~1")
        try ops.write("total.txt", "edited after reset\n")
        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        XCTAssertEqual(plan.dirtyFiles, ["README.md", "total.txt"])
        XCTAssertFalse(plan.stashIncludesUntracked)
        let outcome = try await undo(stashFirst: true)
        XCTAssertTrue(outcome.stashedChanges)
        let after = try await picture()
        XCTAssertEqual(after.head, before.head)
        XCTAssertEqual(after.status, [:])
        XCTAssertEqual(after.files["total.txt"], "total v2\n")
        XCTAssertEqual(after.stashes.count, 1)
        let value18 = try await git(["show", "stash@{0}:README.md"])
        XCTAssertEqual(value18, "v1\nkept")
        let value19 = try await git(["show", "stash@{0}:total.txt"])
        XCTAssertEqual(value19, "edited after reset")
    }

    // MARK: - Merge

    private func makeBranch(_ name: String, file: String, from start: String = "main") async throws {
        try await git(["checkout", "-q", "-b", name, start])
        try ops.write(file, "content of \(file)\n")
        try await git(["add", "-A"])
        try await git(["commit", "-m", "Add \(file)"])
        try await git(["checkout", "-q", "main"])
    }

    private func runMerge(_ ref: String, options: HistoryOperations.MergeOptions = .init()) async throws -> HistoryResult {
        let history = self.history!
        return try await recorder.record(.merge(ref: ref)) { try await history.merge(ref: ref, options: options) }
    }

    func testUndoFastForwardMerge() async throws {
        try await makeBranch("feature/payment", file: "payment.txt")
        let before = try await picture()
        let result = try await runMerge("feature/payment")
        XCTAssertEqual(result, .completed)
        let value20 = try await git(["rev-parse", "HEAD"])
        let value21 = try await git(["rev-parse", "feature/payment"])
        XCTAssertEqual(value20, value21)
        let plan = try await plan()
        XCTAssertEqual(plan.record?.kind, .merge)
        XCTAssertEqual(plan.record?.detail, "feature/payment")
        XCTAssertEqual(plan.rows[0].leaving, 1)
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
    }

    func testUndoMergeCommit() async throws {
        try await makeBranch("feature/payment", file: "payment.txt")
        try ops.write("cart.txt", "cart v3\n")
        try await git(["commit", "-am", "Change cart on main"])
        let before = try await picture()
        let result = try await runMerge("feature/payment", options: .init(fastForward: .never))
        XCTAssertEqual(result, .completed)
        let value22 = try await git(["rev-list", "--count", "--merges", "HEAD"])
        XCTAssertEqual(value22, "1")
        let plan = try await plan()
        XCTAssertEqual(plan.rows[0].leaving, 2, "マージコミットと、取り込んだコミット")
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
        let value23 = try await git(["rev-parse", "feature/payment"])
        XCTAssertNotNil(value23)
    }

    /// 変更を残したまま取り込んだ Merge は、その変更を退避してから取り消す（変更は Stash に残る）。
    func testUndoMergeWithLocalChangesStashesThem() async throws {
        try await makeBranch("feature/payment", file: "payment.txt")
        try ops.write("cart.txt", "cart v2\nlocal\n")
        let before = try await picture()
        _ = try await runMerge("feature/payment")
        let plan = try await plan()
        XCTAssertEqual(plan.dirtyFiles, ["cart.txt"])
        let outcome = try await undo(stashFirst: true)
        XCTAssertTrue(outcome.stashedChanges)
        let after = try await picture()
        XCTAssertEqual(after.head, before.head)
        XCTAssertEqual(after.status, [:])
        XCTAssertEqual(after.stashes.count, 1)
        let value24 = try await git(["show", "stash@{0}:cart.txt"])
        XCTAssertEqual(value24, "cart v2\nlocal")
    }

    func testMergeThatChangesNothingOrStopsIsNotRecorded() async throws {
        try await makeBranch("feature/payment", file: "payment.txt")
        _ = try await runMerge("feature/payment")
        let first = try XCTUnwrap(try journal.records(for: ops.root).first)
        // すでに取り込み済み: 何も動かないので、控えは増えない。
        let value25 = try await runMerge("feature/payment")
        XCTAssertEqual(value25, .completed)
        XCTAssertEqual(try journal.records(for: ops.root).map(\.id), [first.id])

        // 競合で止まった Merge は控えない。中止すれば、前の操作をまた取り消せる。
        try await git(["checkout", "-q", "-b", "feature/conflict", "main"])
        try ops.write("cart.txt", "their cart\n")
        try await git(["commit", "-am", "Their cart"])
        try await git(["checkout", "-q", "main"])
        try ops.write("cart.txt", "our cart\n")
        try await git(["commit", "-am", "Our cart"])
        let ours = try await git(["rev-parse", "HEAD"])
        let result = try await runMerge("feature/conflict")
        guard case .conflicted = result else { return XCTFail("競合しなかった: \(result)") }
        XCTAssertEqual(try journal.records(for: ops.root).map(\.id), [first.id])
        try await assertBlocked { if case .inProgress = $0 { return true } else { return false } }
        try await history.mergeAbort()
        let value26 = try await git(["rev-parse", "HEAD"])
        XCTAssertEqual(value26, ours)
        // 直前の控え（最初の Merge）のあとに、Terrapin の外でコミットしているので、取り消せない。
        try await assertBlocked { if case .moved(let ref, _, _) = $0 { return ref == "refs/heads/main" } else { return false } }
    }

    // MARK: - Rebase

    func testUndoRebase() async throws {
        try await makeBranch("feature/payment", file: "payment.txt", from: "HEAD~1")
        try await git(["checkout", "-q", "feature/payment"])
        let before = try await picture()
        let history = self.history!
        let result = try await recorder.record(.rebase(upstream: "main")) { try await history.rebase(upstream: "main") }
        XCTAssertEqual(result, .completed)
        let value27 = try await git(["rev-parse", "HEAD"])
        XCTAssertNotEqual(value27, before.head)
        let value28 = try await git(["merge-base", "HEAD", "main"])
        let value29 = try await git(["rev-parse", "main"])
        XCTAssertEqual(value28, value29)

        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        XCTAssertEqual(plan.record?.kind, .rebase)
        XCTAssertEqual(plan.rows.map(\.ref), ["refs/heads/feature/payment"])
        XCTAssertEqual(plan.rows[0].returning, 1)
        XCTAssertEqual(plan.rows[0].leaving, 2)
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
    }

    /// `--update-refs` の無い git（2.38 より前）では、この組のテストを飛ばす。
    private func requireUpdateRefs() async throws {
        let version = try await GitConfigService(runner: sandbox.runner).gitVersion(in: ops.root)
        guard version.supports(.rebaseUpdateRefs) else {
            throw XCTSkip("git \(version) には rebase --update-refs が無い")
        }
    }

    /// `--update-refs` は、載せ替える範囲を指しているほかのブランチも動かす。取り消しは、それも元の位置に戻す。
    func testUndoRebaseWithUpdateRefsMovesTheOtherBranchesBack() async throws {
        try await requireUpdateRefs()
        try await makeBranch("feature/base", file: "base.txt", from: "HEAD~1")
        try await makeBranch("feature/top", file: "top.txt", from: "feature/base")
        try await git(["branch", "feature/top-copy", "feature/top"])
        // 別の作業ツリーで使っているブランチは、git が動かさない。
        try await git(["worktree", "add", "-q", sandbox.path("other-tree"), "-b", "feature/elsewhere", "feature/base"])
        try await git(["checkout", "-q", "feature/top"])
        let before = try await picture()
        let history = self.history!
        let result = try await recorder.record(.rebase(upstream: "main")) {
            try await history.rebase(upstream: "main", options: .init(updateRefs: true))
        }
        XCTAssertEqual(result, .completed)
        let moved = try await picture()
        XCTAssertNotEqual(moved.branches, before.branches)

        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        XCTAssertEqual(
            plan.rows.map(\.ref), ["refs/heads/feature/top", "refs/heads/feature/base", "refs/heads/feature/top-copy"]
        )
        XCTAssertEqual(plan.rows.map(\.isHead), [true, false, false])
        XCTAssertEqual(plan.record?.changes.map(\.ref).contains("refs/heads/feature/elsewhere"), false)
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
    }

    /// マージを保つ Rebase（`--rebase-merges`）も、ほかの Rebase と同じく控えから元に戻せる（Issue #42）。
    func testUndoRebaseWithRebaseMerges() async throws {
        try await makeBranch("feature/receipt-number", file: "number.txt", from: "HEAD~1")
        try await git(["checkout", "-q", "-b", "feature/receipt", "HEAD~1"])
        try ops.write("receipt.txt", "receipt\n")
        try await git(["add", "-A"])
        try await git(["commit", "-m", "Add receipt"])
        try await git(["merge", "-q", "--no-ff", "--no-edit", "feature/receipt-number"])
        let before = try await picture()
        let history = self.history!
        let result = try await recorder.record(.rebase(upstream: "main")) {
            try await history.rebase(upstream: "main", options: .init(rebaseMerges: true))
        }
        XCTAssertEqual(result, .completed)
        let merges = try await git(["rev-list", "--count", "--merges", "main..HEAD"])
        XCTAssertEqual(merges, "1", "マージが保たれている")
        let moved = try await picture()
        XCTAssertNotEqual(moved.head, before.head)

        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        XCTAssertEqual(plan.record?.kind, .rebase)
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
    }

    /// ほかのブランチが 1 つでも動いていたら、どのブランチも戻さない。
    func testUndoRebaseWithUpdateRefsRefusesWhenAnotherBranchMovedOrIsCheckedOutElsewhere() async throws {
        try await requireUpdateRefs()
        try await makeBranch("feature/base", file: "base.txt", from: "HEAD~1")
        try await makeBranch("feature/top", file: "top.txt", from: "feature/base")
        try await git(["checkout", "-q", "feature/top"])
        let history = self.history!
        _ = try await recorder.record(.rebase(upstream: "main")) {
            try await history.rebase(upstream: "main", options: .init(updateRefs: true))
        }
        // 動いたブランチを、別の作業ツリーで使う。
        let tree = sandbox.path("other-tree")
        try await git(["worktree", "add", "-q", tree, "feature/base"])
        try await assertBlocked {
            if case .checkedOutElsewhere(let ref, _) = $0 { return ref == "refs/heads/feature/base" } else { return false }
        }
        // その作業ツリーでコミットする（ブランチが動く）。
        try Data("more\n".utf8).write(to: URL(fileURLWithPath: tree + "/more.txt"))
        try await sandbox.runner.run(["add", "-A"], in: tree)
        try await sandbox.runner.run(["commit", "-q", "-m", "More on base"], in: tree)
        try await assertBlocked {
            if case .moved(let ref, _, _) = $0 { return ref == "refs/heads/feature/base" } else { return false }
        }
    }

    // MARK: - ブランチの削除

    func testUndoBranchDeleteRestoresTheNameTipAndUpstream() async throws {
        let remote = try await sandbox.makeBareRepository("origin.git")
        try await git(["remote", "add", "origin", remote])
        try await makeBranch("feature/payment", file: "payment.txt")
        try await git(["push", "-q", "-u", "origin", "feature/payment"])
        let before = try await picture()
        XCTAssertTrue(before.config.contains("branch.feature/payment.merge refs/heads/feature/payment"))
        let history = self.history!
        try await recorder.record(.branchDelete(name: "feature/payment")) {
            try await history.deleteBranch("feature/payment", force: true)
        }
        let deleted = try await picture()
        XCTAssertFalse(deleted.branches.contains("feature/payment"))
        XCTAssertFalse(deleted.config.contains("feature/payment"))

        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        let record = try XCTUnwrap(plan.record)
        XCTAssertEqual(record.kind, .branchDelete)
        XCTAssertEqual(plan.effect, UndoPlan.Effect.none)
        XCTAssertEqual(plan.rows.map(\.ref), ["refs/heads/feature/payment"])
        XCTAssertNil(plan.rows[0].current)
        XCTAssertEqual(plan.rows[0].targetSubject, "Add payment.txt")
        let value30 = try await undoRefs()
        XCTAssertEqual(value30, [UndoRefs.name(recordID: record.id, index: 0)])

        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
        let value31 = try await undoRefs()
        XCTAssertEqual(value31, [])
        try await assertBlocked { $0 == .alreadyUndone }
    }

    func testUndoBranchDeleteRefusesWhenTheNameIsTaken() async throws {
        try await makeBranch("feature/payment", file: "payment.txt")
        let history = self.history!
        try await recorder.record(.branchDelete(name: "feature/payment")) {
            try await history.deleteBranch("feature/payment", force: true)
        }
        try await git(["branch", "feature/payment", "main"])
        try await assertBlocked { $0 == .branchExists("feature/payment") }
    }

    /// Clean Up Branches の 1 回の実行（#86 の控え）も、直前の操作として取り消せる。
    func testUndoRestoresEveryBranchOfOneCleanup() async throws {
        try await makeBranch("feature/payment", file: "payment.txt")
        try await makeBranch("fix/tax-rounding", file: "rounding.txt")
        _ = try await history.merge(ref: "feature/payment", options: .init(fastForward: .never))
        _ = try await history.merge(ref: "fix/tax-rounding", options: .init(fastForward: .never))
        let before = try await picture()
        let base = BranchCleanupBase(ref: "refs/heads/main")
        let listing = try await history.branchCleanupListing(base: base.ref)
        XCTAssertEqual(listing.deletable.map(\.name), ["feature/payment", "fix/tax-rounding"])
        let outcome = await history.deleteBranches(listing.deletable, base: base, journal: journal)
        XCTAssertEqual(outcome.deleted.count, 2)

        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        XCTAssertEqual(plan.rows.map(\.shortName), ["feature/payment", "fix/tax-rounding"])
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
        let value32 = try await undoRefs()
        XCTAssertEqual(value32, [])
        // 窓で 1 個だけ先に戻してある場合は、残りだけを戻す。
        let again = await history.deleteBranches(try await history.branchCleanupListing(base: base.ref).deletable, base: base, journal: journal)
        try await history.restoreDeletedBranch("feature/payment", recordID: again.deleted[0].recordID, journal: journal)
        let partial = try await self.plan()
        XCTAssertEqual(partial.rows.map(\.shortName), ["fix/tax-rounding"])
        try await undo()
        let restored = try await picture()
        XCTAssertEqual(restored, before)
    }

    // MARK: - Stash の破棄

    private func makeStashes() async throws {
        try ops.write("cart.txt", "stash one\n")
        try await git(["stash", "push", "-q", "-m", "first idea"])
        try ops.write("total.txt", "stash two\n")
        try await git(["stash", "push", "-q", "-m", "second idea"])
        try ops.write("README.md", "stash three\n")
        try await git(["stash", "push", "-q"])
    }

    private func dropStash(_ index: Int) async throws {
        let ops = self.ops!
        try await recorder.record(.stashDrop(index: index)) { try await ops.stashDrop(index: index) }
    }

    func testUndoStashDropOfTheNewestEntryRestoresTheList() async throws {
        try await makeStashes()
        let before = try await picture()
        let messages = try await ops.stashList().map(\.message)
        try await dropStash(0)
        let value33 = try await history.stashCommits()
        XCTAssertEqual(value33, Array(before.stashes.dropFirst()))

        let plan = try await plan()
        XCTAssertNil(plan.blocker)
        let record = try XCTUnwrap(plan.record)
        XCTAssertEqual(record.stash?.commit, before.stashes[0])
        XCTAssertEqual(record.stash?.message, messages[0])
        XCTAssertEqual(plan.rows.map(\.ref), ["refs/stash"])
        XCTAssertEqual(plan.rows[0].target, before.stashes[0])
        XCTAssertFalse(plan.needsStash)
        let value34 = try await undoRefs()
        XCTAssertEqual(value34, [UndoRefs.prefix + record.id + "/stash"])

        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
        let value35 = try await ops.stashList().map(\.message)
        XCTAssertEqual(value35, messages)
        let value36 = try await undoRefs()
        XCTAssertEqual(value36, [])
    }

    /// 途中の Stash を破棄したときは、同じ中身が一覧の先頭（stash@{0}）に戻る。
    func testUndoStashDropOfAnOlderEntryPutsItBackOnTop() async throws {
        try await makeStashes()
        let before = try await picture()
        try await dropStash(1)
        try await undo()
        let after = try await picture()
        XCTAssertEqual(Set(after.stashes), Set(before.stashes))
        XCTAssertEqual(after.stashes, [before.stashes[1], before.stashes[0], before.stashes[2]])
        let value37 = try await ops.stashList().first?.message
        XCTAssertEqual(value37, "On main: second idea")
        XCTAssertEqual(after.head, before.head)
        XCTAssertEqual(after.status, before.status)
    }

    func testUndoStashDropOfTheOnlyEntry() async throws {
        try ops.write("cart.txt", "only stash\n")
        try await git(["stash", "push", "-q", "-m", "only idea"])
        let before = try await picture()
        try await dropStash(0)
        let value38 = try await history.stashCommits()
        XCTAssertEqual(value38, [])
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)
    }

    func testUndoStashDropRefusesWhenTheListChanged() async throws {
        try await makeStashes()
        try await dropStash(0)
        try ops.write("cart.txt", "another\n")
        try await git(["stash", "push", "-q", "-m", "made outside"])
        try await assertBlocked { if case .moved(let ref, _, _) = $0 { return ref == "refs/stash" } else { return false } }
    }

    // MARK: - 取り消さない場合

    func testNoRecordMeansNothingToUndo() async throws {
        try await assertBlocked { $0 == .noRecord }
        let plan = try await plan()
        XCTAssertNil(plan.record)
    }

    func testRefusesAfterACommitMadeOutsideTerrapin() async throws {
        try await runReset(.hard, to: "HEAD~1")
        try ops.write("cart.txt", "outside\n")
        try await git(["commit", "-am", "Made in the terminal"])
        try await assertBlocked { if case .moved(let ref, _, _) = $0 { return ref == "refs/heads/main" } else { return false } }
    }

    func testRefusesAfterSwitchingToAnotherBranch() async throws {
        try await makeBranch("feature/payment", file: "payment.txt")
        try ops.write("cart.txt", "cart v3\n")
        let ops = self.ops!
        try await recorder.record(.commit(amend: false)) { try await ops.commit(message: "Add coupon", paths: ["cart.txt"]) }
        try await git(["checkout", "-q", "feature/payment"])
        try await assertBlocked { $0 == .headMoved(expected: "main", actual: "feature/payment") }
        // 元のブランチに戻れば、取り消せる。
        try await git(["checkout", "-q", "main"])
        try await undo()
    }

    func testRefusesWhilstAnOperationIsInProgress() async throws {
        try await git(["checkout", "-q", "-b", "feature/conflict", "HEAD"])
        try ops.write("cart.txt", "their cart\n")
        try await git(["commit", "-am", "Their cart"])
        try await git(["checkout", "-q", "main"])
        try ops.write("cart.txt", "our cart\n")
        let ops = self.ops!
        try await recorder.record(.commit(amend: false)) { try await ops.commit(message: "Our cart", paths: ["cart.txt"]) }
        // Cherry-pick を競合で止める。HEAD は控えたあとの位置のまま。
        do {
            try await git(["cherry-pick", "feature/conflict"])
            XCTFail("競合しなかった")
        } catch is GitError {}
        try await assertBlocked { $0 == .inProgress(.cherryPicking) }
        try await git(["cherry-pick", "--abort"])
        try await undo()
    }

    func testPushAndRemoteDeleteAreRecordedButCannotBeUndone() async throws {
        let remote = try await sandbox.makeBareRepository("origin.git")
        try await git(["remote", "add", "origin", remote])
        try await runReset(.soft, to: "HEAD~1")
        let ops = self.ops!
        try await recorder.record(.push) { try await ops.push(setUpstream: true) }
        let record = try XCTUnwrap(try journal.records(for: self.ops.root).first)
        XCTAssertEqual(record.kind, .push)
        XCTAssertEqual(record.changes, [])
        try await assertBlocked { $0 == .changesRemote(.push) }

        let history = self.history!
        try await self.git(["push", "-q", "origin", "main:refs/heads/feature/payment"])
        try await recorder.record(.remoteDelete(name: "origin/feature/payment")) {
            try await history.deleteRemoteBranch("feature/payment", remote: "origin")
        }
        try await assertBlocked { $0 == .changesRemote(.remoteDelete) }
        XCTAssertEqual(problems.messages, [])
    }

    func testCannotUndoTwiceInARow() async throws {
        try ops.write("cart.txt", "cart v3\n")
        let ops = self.ops!
        try await recorder.record(.commit(amend: false)) { try await ops.commit(message: "Add coupon", paths: ["cart.txt"]) }
        try await runReset(.hard, to: "HEAD~1")
        let value39 = try await plan().record?.id
        let id = try XCTUnwrap(value39)
        try await undo()
        XCTAssertNotNil(try journal.record(id: id, for: self.ops.root)?.undoneAt)
        // 続けて取り消しても、その前の操作（Commit）までは戻らない。
        try await assertBlocked { $0 == .alreadyUndone }
        // 次の操作をすれば、それを取り消せる。
        try await runReset(.soft, to: "HEAD~1")
        try await undo()
    }

    func testRefusesWhenTheWindowShowedAnotherOperation() async throws {
        try await runReset(.soft, to: "HEAD~1")
        let value40 = try await plan().record?.id
        let shown = try XCTUnwrap(value40)
        try await runReset(.soft, to: "HEAD~1")
        let before = try await picture()
        do {
            try await history.undoLastOperation(recordID: shown, stashFirst: true, journal: journal)
            XCTFail("窓に出していない操作を取り消せてしまった")
        } catch let error as UndoError {
            XCTAssertEqual(error, .planChanged)
        }
        let after = try await picture()
        XCTAssertEqual(after, before)
    }

    func testRecordsWithAProblemCannotBeUndone() async throws {
        try await runReset(.soft, to: "HEAD~1")
        var record = try XCTUnwrap(try journal.records(for: ops.root).first)
        record.problem = .captureFailed
        try journal.save(record, for: ops.root)
        try await assertBlocked { $0 == .captureFailed }
        XCTAssertTrue(UndoText.reason(.captureFailed).contains("控えが無いので取り消せません"))
        record.problem = .wasInProgress
        try journal.save(record, for: ops.root)
        try await assertBlocked { $0 == .wasInProgress }
    }

    /// 控えたコミットが git の掃除で消えていたら、取り消さない。
    func testRefusesWhenTheSavedCommitIsGone() async throws {
        try await makeStashes()
        try await dropStash(0)
        var record = try XCTUnwrap(try journal.records(for: ops.root).first)
        let stash = try XCTUnwrap(record.stash)
        let missing = String(repeating: "1", count: stash.commit.count)
        record.stash = OperationRecord.DroppedStash(commit: missing, message: stash.message, topAfter: stash.topAfter)
        try journal.save(record, for: ops.root)
        try await assertBlocked { $0 == .objectMissing(missing) }
    }

    // MARK: - mirror のリモートと、控えの参照

    /// mirror のリモートがあると、控えのコミットを参照に結ばない。git の掃除の前なら、取り消せる。
    func testWithAMirrorRemoteNoRefsAreBoundButUndoStillWorks() async throws {
        let mirror = try await sandbox.makeBareRepository("mirror.git")
        try await git(["remote", "add", "--mirror=push", "backup", mirror])
        try await makeLocalChanges()
        let before = try await picture()
        try await runReset(.hard, to: "HEAD~1")
        let value41 = try await undoRefs()
        XCTAssertEqual(value41, [], "mirror のリモートがあるのに、控えの参照を作っている")
        let plan = try await plan()
        XCTAssertEqual(plan.mirrorRemotes, ["backup"])
        XCTAssertFalse(plan.hasLeftoverUndoRefs)
        XCTAssertNotNil(plan.record?.snapshot)
        try await undo()
        let after = try await picture()
        XCTAssertEqual(after, before)

        try await makeStashes()
        try await dropStash(0)
        let value42 = try await undoRefs()
        XCTAssertEqual(value42, [])
        try await undo()
    }

    /// 控えの参照が残っているところへ mirror のリモートを足した場合は、窓から片づけられる。
    func testLeftoverUndoRefsCanBeRemoved() async throws {
        try await makeLocalChanges()
        try await runReset(.hard, to: "HEAD~1")
        let value43 = try await undoRefs().count
        XCTAssertEqual(value43, 1)
        var plan = try await plan()
        XCTAssertFalse(plan.hasLeftoverUndoRefs, "mirror のリモートが無ければ、片づける必要は無い")
        let mirror = try await sandbox.makeBareRepository("mirror.git")
        try await git(["remote", "add", "--mirror=push", "backup", mirror])
        plan = try await self.plan()
        XCTAssertTrue(plan.hasLeftoverUndoRefs)
        XCTAssertEqual(plan.undoRefCount, 1)
        do {
            try await UndoRefs.checkBeforePush(runner: sandbox.runner, root: ops.root)
            XCTFail("Push が止まらなかった")
        } catch is UndoRefsError {}

        let value44 = try await UndoRefs.removeAll(runner: sandbox.runner, root: ops.root)
        XCTAssertEqual(value44, 1)
        let value45 = try await undoRefs()
        XCTAssertEqual(value45, [])
        let value46 = try await UndoRefs.removeAll(runner: sandbox.runner, root: ops.root)
        XCTAssertEqual(value46, 0)
        try await UndoRefs.checkBeforePush(runner: sandbox.runner, root: ops.root)
        plan = try await self.plan()
        XCTAssertFalse(plan.hasLeftoverUndoRefs)
        // 参照を消しても、git の掃除の前なら取り消せる。
        XCTAssertNil(plan.blocker)
    }

    /// 控えの参照は、Log の「すべてのブランチ」に出ないよう除く引数で隠れ、Push でも送られない。
    func testUndoRefsStayOutOfBranchesAndPushes() async throws {
        let remote = try await sandbox.makeBareRepository("origin.git")
        try await git(["remote", "add", "origin", remote])
        try await makeLocalChanges()
        try await runReset(.hard, to: "HEAD~1")
        let bound = try await undoRefs()
        XCTAssertEqual(bound.count, 1)
        try await git(["push", "-q", "--all", "origin"])
        try await git(["push", "-q", "--tags", "origin"])
        let result = try await sandbox.runner.run(["for-each-ref", "--format=%(refname)"], in: remote)
        let sent = String(decoding: result.stdout, as: UTF8.self)
        XCTAssertFalse(sent.contains("refs/terrapin"), sent)
        let value47 = try await git(["branch", "--all", "--format=%(refname)"]).contains("terrapin")
        XCTAssertFalse(value47)
        let snapshot = try await git(["rev-parse", bound[0]])
        let visible = try await git(["rev-list"] + UndoRefs.revisionExcludeArguments + ["--all"])
        XCTAssertFalse(visible.contains(snapshot))
    }
}

/// 控えを取れなかった知らせを溜めておく入れ物。
final class ProblemCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func add(_ message: String) {
        lock.lock()
        stored.append(message)
        lock.unlock()
    }

    var messages: [String] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
