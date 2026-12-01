import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 取り込み済みのブランチの掃除（Issue #86）。本物の git で、使い捨てのリポジトリに対して確かめる。名前はすべて架空。
/// 確かめるのは `rev-parse`・`for-each-ref`・設定の値で、git の出力の文面には頼らない。
final class BranchCleanupTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var ops: RepositoryOperations!
    private var history: HistoryOperations!
    private var journal: OperationJournal!
    private var remote = ""
    private var counter = 0

    private let originMain = BranchCleanupBase(ref: "refs/remotes/origin/main")

    /// 共有の置き場（origin）と、main を送ってある手元のリポジトリを作る。
    override func setUp() async throws {
        sandbox = try GitSandbox()
        remote = try await sandbox.makeBareRepository("origin.git")
        ops = try await sandbox.makeRepository("sample-shop")
        history = HistoryOperations(root: ops.root, runner: sandbox.runner)
        journal = OperationJournal(directory: sandbox.path("undo"))
        try ops.write("README.md", "v1\n")
        try await git(["add", "-A"])
        try await git(["commit", "-m", "first"])
        try await git(["remote", "add", "origin", remote])
        try await git(["push", "-u", "origin", "main"])
        try await git(["remote", "set-head", "origin", "main"])
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    // MARK: - 準備

    @discardableResult
    private func git(_ arguments: [String]) async throws -> String {
        try await ops.output(arguments)
    }

    /// main から枝を作り、コミットを `commits` 個のせて、main に戻る。
    private func makeBranch(_ name: String, commits: Int = 1, push: Bool = false) async throws {
        try await git(["checkout", "-q", "-b", name, "main"])
        for _ in 0..<commits {
            counter += 1
            try ops.write("file-\(counter).txt", "content \(counter)\n")
            try await git(["add", "-A"])
            try await git(["commit", "-m", "change \(counter)"])
        }
        if push { try await git(["push", "-u", "origin", name]) }
        try await git(["checkout", "-q", "main"])
    }

    /// main に取り込み、origin に送る。
    private func mergeIntoMain(_ name: String, arguments: [String] = ["--no-ff"]) async throws {
        try await git(["merge"] + arguments + ["-m", "merge \(name)", name])
        try await git(["push", "origin", "main"])
    }

    /// まとめて 1 個のコミットにして main に取り込み、origin に送る。
    private func squashIntoMain(_ name: String) async throws {
        try await git(["merge", "--squash", name])
        try await git(["commit", "-m", "squash \(name)"])
        try await git(["push", "origin", "main"])
    }

    /// リモート側のブランチを消し、手元の追跡ブランチも片付ける（上流が消えた状態にする）。
    private func deleteOnRemote(_ name: String) async throws {
        try await git(["push", "origin", "--delete", name])
        try await git(["fetch", "--prune", "origin"])
    }

    private func tipHash(_ name: String) async throws -> String {
        try await git(["rev-parse", "--verify", name])
    }

    private func branchExists(_ name: String) async -> Bool {
        (try? await git(["rev-parse", "--verify", "-q", "refs/heads/" + name])) != nil
    }

    /// ブランチの上流の設定（`remote` と `merge`）。設定が無ければ空。
    private func branchConfig(_ name: String) async throws -> [String: String] {
        var values: [String: String] = [:]
        for key in ["remote", "merge"] {
            do {
                values[key] = try await git(["config", "--get", "branch.\(name).\(key)"])
            } catch let error as GitError where error.exitCode == 1 {
                // 設定が無いとき、git config --get は終了コード 1 で何も出さない。
            }
        }
        return values
    }

    private func undoRefs() async throws -> [String] {
        try await git(["for-each-ref", "--format=%(refname)", "refs/terrapin"]).split(separator: "\n").map(String.init)
    }

    private func verdicts(_ listing: BranchCleanupListing) -> [String: BranchCleanupCandidate.Verdict] {
        var result: [String: BranchCleanupCandidate.Verdict] = [:]
        for candidate in listing.deletable + listing.skipped { result[candidate.name] = candidate.verdict }
        return result
    }

    private func candidate(_ name: String, in listing: BranchCleanupListing) throws -> BranchCleanupCandidate {
        try XCTUnwrap((listing.deletable + listing.skipped).first { $0.name == name }, "\(name) が一覧に無い")
    }

    // MARK: - 一覧

    func testMergedFastForwardedSquashedAndUnmergedBranches() async throws {
        try await makeBranch("feature/payment", push: true)
        try await mergeIntoMain("feature/payment")
        try await makeBranch("fix/fast-forward")
        try await mergeIntoMain("fix/fast-forward", arguments: ["--ff-only"])
        try await makeBranch("feature/receipt", commits: 2, push: true)
        try await squashIntoMain("feature/receipt")
        try await makeBranch("wip/cart", commits: 2)

        let listing = try await history.branchCleanupListing()
        XCTAssertEqual(listing.base, originMain)   // 現在のブランチ（main）の上流
        let baseHash = try await tipHash("origin/main")
        XCTAssertEqual(listing.baseHash, baseHash)
        let result = verdicts(listing)
        XCTAssertEqual(result["feature/payment"], .merged)
        XCTAssertEqual(result["fix/fast-forward"], .merged)
        // squash は取り込み先に別のコミットができるだけなので、辿れない。上流も残っているので候補に出さない。
        XCTAssertEqual(result["feature/receipt"], .skipped(.notMerged(ahead: 2)))
        XCTAssertEqual(result["wip/cart"], .skipped(.notMerged(ahead: 2)))
        XCTAssertEqual(result["main"], .skipped(.current))
        XCTAssertEqual(listing.deletable.map(\.name), ["feature/payment", "fix/fast-forward"])
        XCTAssertEqual(listing.skipped.map(\.name), ["main", "feature/receipt", "wip/cart"])

        let payment = try candidate("feature/payment", in: listing)
        let paymentHash = try await tipHash("feature/payment")
        XCTAssertEqual(payment.hash, paymentHash)
        XCTAssertEqual(payment.upstream, "origin/feature/payment")
        XCTAssertFalse(payment.upstreamIsGone)
        XCTAssertNil(try candidate("wip/cart", in: listing).upstream)
        let seconds = try await git(["log", "-1", "--format=%ct", "feature/payment"])
        XCTAssertEqual(payment.lastCommitDate, Date(timeIntervalSince1970: TimeInterval(seconds) ?? -1))
    }

    func testUpstreamGoneBranches() async throws {
        try await makeBranch("fix/tax-rounding", push: true)
        try await mergeIntoMain("fix/tax-rounding")
        try await deleteOnRemote("fix/tax-rounding")
        try await makeBranch("feature/receipt", commits: 2, push: true)
        try await squashIntoMain("feature/receipt")
        try await deleteOnRemote("feature/receipt")

        let listing = try await history.branchCleanupListing()
        XCTAssertEqual(listing.deletable.map(\.name), ["fix/tax-rounding", "feature/receipt"])   // 取り込み済みが先
        let merged = try candidate("fix/tax-rounding", in: listing)
        XCTAssertEqual(merged.verdict, .merged)
        XCTAssertTrue(merged.upstreamIsGone)
        XCTAssertEqual(merged.upstream, "origin/fix/tax-rounding")
        let squashed = try candidate("feature/receipt", in: listing)
        XCTAssertEqual(squashed.verdict, .upstreamGone)
        XCTAssertTrue(squashed.upstreamIsGone)

        // 設定を切ると、辿れないものは候補から外れる。取り込み済みのものは残る。
        let strict = try await history.branchCleanupListing(includeGone: false)
        XCTAssertEqual(strict.deletable.map(\.name), ["fix/tax-rounding"])
        XCTAssertEqual(verdicts(strict)["feature/receipt"], .skipped(.notMerged(ahead: 2)))
    }

    func testBranchInAnotherWorktreeAndBranchTrackingBaseAreSkipped() async throws {
        try await makeBranch("release/1.x")
        try await mergeIntoMain("release/1.x")
        let other = sandbox.path("別の 作業ツリー")
        try await git(["worktree", "add", other, "release/1.x"])
        try await git(["branch", "--track", "develop", "origin/main"])

        let listing = try await history.branchCleanupListing()
        let result = verdicts(listing)
        guard case .skipped(.checkedOutElsewhere(let path)) = result["release/1.x"] else {
            return XCTFail("別の作業ツリーで使用中のはず: \(String(describing: result["release/1.x"]))")
        }
        XCTAssertEqual(PathKey.normalize(path: path), PathKey.normalize(path: other))
        XCTAssertEqual(result["develop"], .skipped(.tracksBase))
        XCTAssertEqual(result["main"], .skipped(.current))   // main も取り込み先を上流にしているが、現在のブランチが先
        XCTAssertTrue(listing.deletable.isEmpty)
    }

    func testDefaultBaseAndBaseOptions() async throws {
        try await makeBranch("feature/payment", push: true)
        try await mergeIntoMain("feature/payment")

        var listing = try await history.branchCleanupListing()
        XCTAssertEqual(listing.baseOptions.map(\.name), ["origin/feature/payment", "origin/main", "feature/payment", "main"])

        // 上流の無いブランチにいるときは、origin/HEAD の指す先。
        try await git(["checkout", "-q", "-b", "scratch"])
        listing = try await history.branchCleanupListing()
        XCTAssertEqual(listing.base, originMain)
        XCTAssertEqual(verdicts(listing)["main"], .skipped(.tracksBase))
        XCTAssertEqual(verdicts(listing)["feature/payment"], .merged)

        // origin/HEAD も無ければ、現在のブランチ。
        try await git(["remote", "set-head", "origin", "--delete"])
        listing = try await history.branchCleanupListing()
        XCTAssertEqual(listing.base, BranchCleanupBase(ref: "refs/heads/scratch"))
        XCTAssertEqual(verdicts(listing)["main"], .merged)

        // ブランチ上にもいなければ決められない。候補は出さず、選べるものだけを返す。
        try await git(["checkout", "-q", "--detach"])
        listing = try await history.branchCleanupListing()
        XCTAssertNil(listing.base)
        XCTAssertNil(listing.baseHash)
        XCTAssertTrue(listing.deletable.isEmpty && listing.skipped.isEmpty)
        XCTAssertFalse(listing.baseOptions.isEmpty)

        // 手元のブランチを取り込み先に選ぶと、そのブランチ自身は候補から外れる。
        listing = try await history.branchCleanupListing(base: "refs/heads/main")
        XCTAssertEqual(verdicts(listing)["main"], .skipped(.isBase))
        XCTAssertEqual(verdicts(listing)["feature/payment"], .merged)

        let error = await expectError { try await self.history.branchCleanupListing(base: "refs/remotes/origin/nothing") }
        XCTAssertEqual(error as? BranchCleanupError, .baseNotFound("origin/nothing"))
    }

    func testParsingKeepsEmptyFieldsAndNewlinesInWorktreePath() throws {
        let records = [
            ["refs/heads/main", "1111", "refs/remotes/origin/main", "*", "1700000000", "", "/tmp/sample-shop"],
            ["refs/heads/feature/x", "2222", "", " ", "1700000060", "", "/tmp/sample\nshop wt"],
            ["refs/remotes/origin/HEAD", "1111", "", " ", "1700000000", "refs/remotes/origin/main", ""],
            ["refs/remotes/origin/main", "1111", "", " ", "1700000000", "", ""],
        ]
        var data = Data()
        for record in records {
            for field in record { data.append(contentsOf: Array(field.utf8) + [0]) }
            data.append(0x0A)
        }
        let refs = try HistoryOperations.parseBranchCleanupRefs(data)
        XCTAssertEqual(
            refs.map(\.ref), ["refs/heads/main", "refs/heads/feature/x", "refs/remotes/origin/HEAD", "refs/remotes/origin/main"]
        )
        XCTAssertEqual(refs.map(\.isCurrent), [true, false, false, false])
        XCTAssertEqual(refs[1].upstream, "")
        XCTAssertEqual(refs[1].worktreePath, "/tmp/sample\nshop wt")
        XCTAssertEqual(refs[1].committerDate, Date(timeIntervalSince1970: 1_700_000_060))
        XCTAssertEqual(refs[2].symref, "refs/remotes/origin/main")
        XCTAssertEqual(HistoryOperations.defaultCleanupBase(refs), originMain)
        // 上流の参照が手元に無い（消えた）ときは origin/HEAD の指す先、それも無ければ現在のブランチ。
        XCTAssertEqual(HistoryOperations.defaultCleanupBase(Array(refs.prefix(2))), BranchCleanupBase(ref: "refs/heads/main"))
        XCTAssertEqual(HistoryOperations.defaultCleanupBase(Array(refs.dropFirst())), originMain)
        XCTAssertNil(HistoryOperations.defaultCleanupBase([refs[1]]))
        XCTAssertEqual(try HistoryOperations.parseBranchCleanupRefs(Data()), [])

        var broken = data
        broken.removeLast(3)   // 最後の欄の終わりの NUL が無い
        XCTAssertThrowsError(try HistoryOperations.parseBranchCleanupRefs(broken))
        XCTAssertThrowsError(try HistoryOperations.parseBranchCleanupRefs(Data("refs/heads/main\u{0}\n".utf8)))
    }

    // MARK: - 消して、戻す

    func testDeleteThenRestoreBringsBackTipAndUpstream() async throws {
        try await makeBranch("feature/payment", push: true)
        try await mergeIntoMain("feature/payment")
        try await makeBranch("fix/fast-forward")
        try await mergeIntoMain("fix/fast-forward", arguments: ["--ff-only"])
        let paymentHash = try await tipHash("feature/payment")
        let fixHash = try await tipHash("fix/fast-forward")
        let remoteBefore = try await sandbox.runner.run(["for-each-ref", "--format=%(refname) %(objectname)"], in: remote)

        let listing = try await history.branchCleanupListing()
        let outcome = await history.deleteBranches(listing.deletable, base: originMain, journal: journal)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.deleted.map(\.name), ["feature/payment", "fix/fast-forward"])
        XCTAssertEqual(outcome.deleted.map(\.hash), [paymentHash, fixHash])
        XCTAssertTrue(outcome.skipped.isEmpty && outcome.notAttempted.isEmpty)
        let paymentStillExists = await branchExists("feature/payment")
        let fixStillExists = await branchExists("fix/fast-forward")
        XCTAssertFalse(paymentStillExists)
        XCTAssertFalse(fixStillExists)
        // git はブランチと一緒に上流の設定も消す。
        let removedConfig = try await branchConfig("feature/payment")
        XCTAssertEqual(removedConfig, [:])

        // 1 回の実行は 1 件の控えになり、消したブランチごとに参照が 1 つ結ばれる。
        let records = try journal.records(for: ops.root)
        XCTAssertEqual(records.count, 1)
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.kind, .branchDelete)
        XCTAssertEqual(record.detail, "origin/main")
        XCTAssertEqual(record.headBefore, "main")
        XCTAssertEqual(record.changes.map(\.ref), ["refs/heads/feature/payment", "refs/heads/fix/fast-forward"])
        XCTAssertEqual(record.changes.map(\.before), [paymentHash, fixHash])
        XCTAssertEqual(record.branchConfig, [
            "branch.feature/payment.remote": "origin", "branch.feature/payment.merge": "refs/heads/feature/payment",
        ])
        XCTAssertEqual(Set(outcome.deleted.map(\.recordID)), [record.id])
        let kept = try await undoRefs()
        XCTAssertEqual(kept, [UndoRefs.name(recordID: record.id, index: 0), UndoRefs.name(recordID: record.id, index: 1)])
        let keptHash = try await tipHash(kept[0])
        XCTAssertEqual(keptHash, paymentHash)

        // リモート側は何も変わっていない。
        let remoteAfter = try await sandbox.runner.run(["for-each-ref", "--format=%(refname) %(objectname)"], in: remote)
        XCTAssertEqual(remoteAfter.stdout, remoteBefore.stdout)

        // 1 個だけ戻す。
        try await history.restoreDeletedBranch("feature/payment", recordID: record.id, journal: journal)
        let restoredHash = try await tipHash("refs/heads/feature/payment")
        XCTAssertEqual(restoredHash, paymentHash)
        let restoredRemote = try await git(["config", "--get", "branch.feature/payment.remote"])
        let restoredMerge = try await git(["config", "--get", "branch.feature/payment.merge"])
        XCTAssertEqual(restoredRemote, "origin")
        XCTAssertEqual(restoredMerge, "refs/heads/feature/payment")
        let upstream = try await git(["rev-parse", "--abbrev-ref", "feature/payment@{upstream}"])
        XCTAssertEqual(upstream, "origin/feature/payment")
        let afterFirst = try XCTUnwrap(try journal.record(id: record.id, for: ops.root))
        XCTAssertNotNil(afterFirst.changes[0].undoneAt)
        XCTAssertNil(afterFirst.changes[1].undoneAt)
        XCTAssertNil(afterFirst.undoneAt)
        let keptAfterFirst = try await undoRefs()
        XCTAssertEqual(keptAfterFirst, [UndoRefs.name(recordID: record.id, index: 1)])

        // 2 回目は断る。同じ名前のブランチがあるときも断る。
        let again = await expectError {
            try await self.history.restoreDeletedBranch("feature/payment", recordID: record.id, journal: self.journal)
        }
        XCTAssertEqual(again as? BranchCleanupError, .alreadyRestored(branch: "feature/payment"))
        try await git(["branch", "fix/fast-forward", "main"])
        let exists = await expectError {
            try await self.history.restoreDeletedBranch("fix/fast-forward", recordID: record.id, journal: self.journal)
        }
        XCTAssertEqual(exists as? BranchCleanupError, .branchExists(branch: "fix/fast-forward"))
        try await git(["branch", "-D", "fix/fast-forward"])

        // 残りも戻すと、控え全体が「戻した」になり、参照は残らない。上流の無かったブランチには上流を付けない。
        try await history.restoreDeletedBranch("fix/fast-forward", recordID: record.id, journal: journal)
        let fixRestored = try await tipHash("refs/heads/fix/fast-forward")
        XCTAssertEqual(fixRestored, fixHash)
        let fixConfig = try await branchConfig("fix/fast-forward")
        XCTAssertEqual(fixConfig, [:])
        XCTAssertNotNil(try journal.record(id: record.id, for: ops.root)?.undoneAt)
        let keptAtEnd = try await undoRefs()
        XCTAssertEqual(keptAtEnd, [])

        let missing = await expectError {
            try await self.history.restoreDeletedBranch("wip/cart", recordID: record.id, journal: self.journal)
        }
        XCTAssertEqual(missing as? BranchCleanupError, .recordNotFound(branch: "wip/cart"))
    }

    func testFailureStopsAndReportsWhatWasDone() async throws {
        for name in ["feature/a", "feature/b", "feature/c"] {
            try await makeBranch(name)
            try await mergeIntoMain(name)
        }
        let listing = try await history.branchCleanupListing()
        XCTAssertEqual(listing.deletable.map(\.name), ["feature/a", "feature/b", "feature/c"])
        // 一覧を作ったあとで、2 個目を別の作業ツリーで使い始める（先端は動かない）。git は使用中のブランチを消さない。
        try await git(["worktree", "add", sandbox.path("wt-b"), "feature/b"])

        let outcome = await history.deleteBranches(listing.deletable, base: originMain, journal: journal)
        XCTAssertEqual(outcome.deleted.map(\.name), ["feature/a"])
        XCTAssertEqual(outcome.failure?.name, "feature/b")
        XCTAssertNotNil(outcome.failure?.error as? GitError)
        XCTAssertEqual(outcome.notAttempted, ["feature/c"])
        let aExists = await branchExists("feature/a")
        let bExists = await branchExists("feature/b")
        let cExists = await branchExists("feature/c")
        XCTAssertFalse(aExists)
        XCTAssertTrue(bExists)
        XCTAssertTrue(cExists)

        // 消せなかったブランチの控えは残さない。
        let record = try XCTUnwrap(try journal.records(for: ops.root).first)
        XCTAssertEqual(record.changes.map(\.ref), ["refs/heads/feature/a"])
        let kept = try await undoRefs()
        XCTAssertEqual(kept, [UndoRefs.name(recordID: record.id, index: 0)])
    }

    func testFailureOnFirstBranchLeavesNoRecord() async throws {
        try await makeBranch("feature/a")
        try await mergeIntoMain("feature/a")
        let listing = try await history.branchCleanupListing()
        try await git(["worktree", "add", sandbox.path("wt-a"), "feature/a"])

        let outcome = await history.deleteBranches(listing.deletable, base: originMain, journal: journal)
        XCTAssertTrue(outcome.deleted.isEmpty)
        XCTAssertEqual(outcome.failure?.name, "feature/a")
        XCTAssertEqual(try journal.records(for: ops.root), [])
        let kept = try await undoRefs()
        XCTAssertEqual(kept, [])
    }

    func testMovedOrNoLongerMergedBranchesAreNotDeleted() async throws {
        for name in ["feature/a", "feature/b", "feature/c"] {
            try await makeBranch(name)
            try await mergeIntoMain(name)
        }
        try await makeBranch("feature/gone", push: true)
        try await deleteOnRemote("feature/gone")
        let before = try await tipHash("origin/main~1")
        let listing = try await history.branchCleanupListing()
        XCTAssertEqual(listing.deletable.map(\.name), ["feature/a", "feature/b", "feature/c", "feature/gone"])

        // 一覧を作ったあとに: a にコミットが増えた、b は消えた、取り込み先が c を取り込む前に戻った。
        try await git(["checkout", "-q", "feature/a"])
        try ops.write("late.txt", "late\n")
        try await git(["add", "-A"])
        try await git(["commit", "-m", "late"])
        try await git(["checkout", "-q", "main"])
        try await git(["branch", "-D", "feature/b"])
        try await git(["update-ref", "refs/remotes/origin/main", before])

        let outcome = await history.deleteBranches(listing.deletable, base: originMain, journal: journal)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.skipped, [
            BranchCleanupDeletion.Skipped(name: "feature/a", reason: .moved),
            BranchCleanupDeletion.Skipped(name: "feature/b", reason: .moved),
            BranchCleanupDeletion.Skipped(name: "feature/c", reason: .noLongerMerged),
        ])
        // 要確認のブランチ（取り込み先から辿れない）は、先端が同じなら消す。
        XCTAssertEqual(outcome.deleted.map(\.name), ["feature/gone"])
        let aExists = await branchExists("feature/a")
        let cExists = await branchExists("feature/c")
        XCTAssertTrue(aExists)
        XCTAssertTrue(cExists)
    }

    func testOldRecordsAreDroppedWithTheirRefs() async throws {
        var ids: [String] = []
        for index in 0...OperationJournal.maximumRecords {
            try await git(["branch", "temp/\(index)", "main"])
            let listing = try await history.branchCleanupListing()
            let outcome = await history.deleteBranches(listing.deletable, base: originMain, journal: journal)
            ids.append(try XCTUnwrap(outcome.deleted.first?.recordID))
        }
        let records = try journal.records(for: ops.root)
        XCTAssertEqual(records.count, OperationJournal.maximumRecords)
        XCTAssertEqual(records.map(\.id), ids.dropFirst().reversed())
        let kept = try await undoRefs()
        XCTAssertEqual(kept.count, OperationJournal.maximumRecords)
        XCTAssertFalse(kept.contains(UndoRefs.name(recordID: ids[0], index: 0)))
    }

    // MARK: - 控えの参照

    func testUndoRefsStayOutOfBranchListsLogAndPush() async throws {
        try await makeBranch("feature/receipt", commits: 2, push: true)
        try await squashIntoMain("feature/receipt")
        try await deleteOnRemote("feature/receipt")
        let tip = try await tipHash("feature/receipt")
        let listing = try await history.branchCleanupListing()
        let outcome = await history.deleteBranches(listing.deletable, base: originMain, journal: journal)
        XCTAssertEqual(outcome.deleted.map(\.name), ["feature/receipt"])
        let kept = try await undoRefs()
        XCTAssertEqual(kept.count, 1)

        // ブランチの一覧（git branch と、Browse All Refs・Log が読む一覧）に出ない。
        let branches = try await git(["branch", "--all", "--format=%(refname)"])
        XCTAssertFalse(branches.contains("terrapin"), branches)
        let list = try await LogService(runner: sandbox.runner).branches(root: ops.root)
        XCTAssertEqual(list.local.map(\.name), ["main"])
        XCTAssertEqual(list.remote.map(\.name), ["origin/main"])
        let tags = try await history.tags()
        XCTAssertTrue(tags.isEmpty)

        // 素の `git log --all` は控えの参照からも辿る。Log の「すべてのブランチ」は除く。
        let raw = try await git(["log", "--all", "--format=%H"])
        XCTAssertTrue(raw.contains(tip))
        let service = LogService(runner: sandbox.runner)
        let commits = try await service.commits(root: ops.root, query: LogQuery(scope: .all))
        XCTAssertFalse(commits.map(\.hash).contains(tip))
        let headCount = try await ops.commitCount()
        XCTAssertEqual(commits.count, headCount)
        XCTAssertFalse(commits.flatMap(\.refs).contains { $0.name.contains("terrapin") })
        // Revision Graph は `--branches`・`--tags`・`--remotes` だけを読む。
        let graph = try await RevisionGraphService(runner: sandbox.runner).load(
            root: ops.root, options: RevisionGraphOptions(includeTags: true, includeRemoteBranches: true)
        )
        XCTAssertNil(graph.node(tip))
        XCTAssertEqual(graph.totalCommitCount, headCount)

        // Push の「すべてのブランチを送る」（--all）と「すべてのタグ」（--tags）は、控えの参照を送らない。
        for options in [
            PushOptions(remote: "origin", allBranches: true), PushOptions(remote: "origin", tags: .all),
            PushOptions(remote: "origin", allBranches: true, tags: .follow),
        ] {
            let arguments = try PushOptions.arguments(options, currentBranch: "main")
            let dryRun = try await sandbox.runner.run(arguments + ["--dry-run", "--porcelain"], in: ops.root)
            XCTAssertFalse(String(decoding: dryRun.stdout, as: UTF8.self).contains("refs/terrapin"))
            try await sandbox.runner.run(arguments, in: ops.root)
        }
        try await ops.push()
        let remoteRefs = try await sandbox.runner.run(["for-each-ref", "--format=%(refname)"], in: remote)
        XCTAssertEqual(String(decoding: remoteRefs.stdout, as: UTF8.self), "refs/heads/main\n")

        // ほかの人が clone しても、控えの参照は渡らない。
        let cloned = sandbox.path("clone")
        try await sandbox.runner.run(["clone", "-q", ops.root, cloned], in: sandbox.base.path)
        let clonedRefs = try await sandbox.runner.run(["for-each-ref", "--format=%(refname)"], in: cloned)
        XCTAssertFalse(String(decoding: clonedRefs.stdout, as: UTF8.self).contains("terrapin"))
    }

    func testRestoreWorksAfterGarbageCollection() async throws {
        try await makeBranch("feature/receipt", commits: 2, push: true)
        try await squashIntoMain("feature/receipt")
        try await deleteOnRemote("feature/receipt")
        try await makeBranch("feature/label", commits: 1, push: true)
        try await squashIntoMain("feature/label")
        try await deleteOnRemote("feature/label")
        let receipt = try await tipHash("feature/receipt")
        let label = try await tipHash("feature/label")
        let listing = try await history.branchCleanupListing()
        let outcome = await history.deleteBranches(listing.deletable, base: originMain, journal: journal)
        XCTAssertEqual(Set(outcome.deleted.map(\.name)), ["feature/receipt", "feature/label"])
        let record = try XCTUnwrap(try journal.records(for: ops.root).first)

        // 片方は、結んだ参照を外から消しておく（参照が無いと gc に消されることを確かめるため）。
        let labelIndex = try XCTUnwrap(record.changes.firstIndex { $0.ref == "refs/heads/feature/label" })
        try await git(["update-ref", "-d", UndoRefs.name(recordID: record.id, index: labelIndex)])
        // reflog からも辿れなくしてから、猶予なしで片付ける。
        try await git(["reflog", "expire", "--expire=now", "--all"])
        try await git(["gc", "--prune=now", "--quiet"])

        try await history.restoreDeletedBranch("feature/receipt", recordID: record.id, journal: journal)
        let restored = try await tipHash("refs/heads/feature/receipt")
        XCTAssertEqual(restored, receipt)
        let count = try await git(["rev-list", "--count", "origin/main..feature/receipt"])
        XCTAssertEqual(count, "2")

        let lost = await expectError {
            try await self.history.restoreDeletedBranch("feature/label", recordID: record.id, journal: self.journal)
        }
        XCTAssertEqual(lost as? BranchCleanupError, .commitMissing(branch: "feature/label", hash: label))
        let labelExists = await branchExists("feature/label")
        XCTAssertFalse(labelExists)
    }

    // MARK: - 日本語の名前

    /// 濁点つきの名前。合成済み（NFC）と分解した形（NFD）の両方で、一覧・削除・元に戻す、が通ること。
    /// macOS の git は `core.precomposeunicode=true` のとき引数を NFC に直すので、作った名前そのものではなく、
    /// git が返した名前で比べる。
    func testJapaneseBranchNamesWithVoicedMarks() async throws {
        let composed = "機能/ガード追加"
        let decomposed = "修正/バグ".decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(Array(decomposed.utf8), Array("修正/バグ".utf8))
        for name in [composed, decomposed] {
            try await makeBranch(name, push: true)
            try await mergeIntoMain(name)
        }
        let names = try await git(["for-each-ref", "--format=%(refname:short)", "refs/heads"]).split(separator: "\n").map(String.init)
        let actual = names.filter { $0 != "main" }
        XCTAssertEqual(actual.count, 2)
        var tips: [String: String] = [:]
        for name in actual { tips[name] = try await tipHash("refs/heads/" + name) }

        let listing = try await history.branchCleanupListing()
        XCTAssertEqual(listing.deletable.map { Array($0.name.utf8) }.sorted { $0.lexicographicallyPrecedes($1) },
                       actual.map { Array($0.utf8) }.sorted { $0.lexicographicallyPrecedes($1) })
        XCTAssertTrue(listing.deletable.allSatisfy { $0.verdict == .merged && $0.upstream == "origin/" + $0.name })

        let outcome = await history.deleteBranches(listing.deletable, base: originMain, journal: journal)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.deleted.count, 2)
        let remaining = try await git(["for-each-ref", "--format=%(refname:short)", "refs/heads"])
        XCTAssertEqual(remaining, "main")

        for deleted in outcome.deleted {
            try await history.restoreDeletedBranch(deleted.name, recordID: deleted.recordID, journal: journal)
            let restored = try await tipHash("refs/heads/" + deleted.name)
            XCTAssertEqual(restored, tips[deleted.name])
            let upstream = try await git(["rev-parse", "--abbrev-ref", deleted.name + "@{upstream}"])
            XCTAssertEqual(upstream.precomposedStringWithCanonicalMapping, ("origin/" + deleted.name).precomposedStringWithCanonicalMapping)
        }
        let after = try await history.branchCleanupListing()
        XCTAssertEqual(after.deletable.count, 2)
        let kept = try await undoRefs()
        XCTAssertEqual(kept, [])
    }

    // MARK: - mirror のリモート

    private func remoteRefs(_ repository: String) async throws -> [String] {
        let result = try await sandbox.runner.run(["for-each-ref", "--format=%(refname)"], in: repository)
        return String(decoding: result.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    func testMirrorRemotesAreReadFromConfig() async throws {
        let none = try await UndoRefs.mirrorRemotes(runner: sandbox.runner, root: ops.root)
        XCTAssertEqual(none, [])
        try await git(["remote", "add", "backup", sandbox.path("backup.git")])
        try await git(["remote", "add", "archive.example", sandbox.path("archive.git")])
        try await git(["config", "remote.backup.mirror", "yes"])        // 真の書き方は true だけではない
        try await git(["config", "remote.archive.example.mirror", "1"])
        try await git(["config", "remote.origin.mirror", "false"])
        let mirrors = try await UndoRefs.mirrorRemotes(runner: sandbox.runner, root: ops.root)
        XCTAssertEqual(Set(mirrors), ["backup", "archive.example"])
        let listing = try await history.branchCleanupListing()
        XCTAssertEqual(Set(listing.mirrorRemotes), ["backup", "archive.example"])

        XCTAssertEqual(
            try UndoRefs.parseMirrorRemotes(Data("remote.a.mirror\ntrue\u{0}remote.b.c.mirror\nfalse\u{0}remote.a.mirror\nfalse\u{0}".utf8)), []
        )
        XCTAssertEqual(try UndoRefs.parseMirrorRemotes(Data("remote.b.c.mirror\ntrue\u{0}".utf8)), ["b.c"])
        XCTAssertThrowsError(try UndoRefs.parseMirrorRemotes(Data("remote.a.mirror\nmaybe\u{0}".utf8)))
    }

    /// mirror のリモートがあると、控えの参照を作らない。gc の前なら戻せる。Push しても `refs/terrapin/` は 1 つも送られない。
    func testMirrorRemoteMeansNoUndoRefsAndNothingIsSent() async throws {
        let mirror = try await sandbox.makeBareRepository("mirror.git")
        try await git(["remote", "add", "--mirror=push", "backup", mirror])
        let configured = try await git(["config", "--type=bool", "--get", "remote.backup.mirror"])
        XCTAssertEqual(configured, "true")
        try await makeBranch("feature/payment", push: true)
        try await mergeIntoMain("feature/payment")
        try await makeBranch("feature/receipt", commits: 2, push: true)
        try await squashIntoMain("feature/receipt")
        try await deleteOnRemote("feature/receipt")
        let receipt = try await tipHash("feature/receipt")

        let listing = try await history.branchCleanupListing()
        XCTAssertEqual(listing.mirrorRemotes, ["backup"])
        let outcome = await history.deleteBranches(listing.deletable, base: originMain, journal: journal)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.mirrorRemotes, ["backup"])
        XCTAssertEqual(Set(outcome.deleted.map(\.name)), ["feature/payment", "feature/receipt"])
        let kept = try await undoRefs()
        XCTAssertEqual(kept, [], "mirror のリモートがあるのに、控えの参照を作っている")
        // 控えの JSON には、先端のハッシュと上流の設定がある。
        let record = try XCTUnwrap(try journal.records(for: ops.root).first)
        XCTAssertEqual(record.changes.first { $0.ref == "refs/heads/feature/receipt" }?.before, receipt)

        // Terrapin のふつうの Push（mirror のリモートへは refs/ の下が全部送られる）でも、控えの参照は行かない。
        try await ops.push(remote: "backup")
        try await ops.push(PushOptions(remote: "backup"))
        try await ops.push()
        let mirrored = try await remoteRefs(mirror)
        XCTAssertTrue(mirrored.contains("refs/heads/main"))
        XCTAssertFalse(mirrored.contains { $0.hasPrefix("refs/terrapin") }, "\(mirrored)")
        let originRefs = try await remoteRefs(remote)
        XCTAssertFalse(originRefs.contains { $0.hasPrefix("refs/terrapin") })

        // git の掃除の前なら、参照が無くても戻せる（コミットはまだリポジトリにある）。
        try await history.restoreDeletedBranch("feature/receipt", recordID: record.id, journal: journal)
        let restored = try await tipHash("refs/heads/feature/receipt")
        XCTAssertEqual(restored, receipt)
        let upstream = try await branchConfig("feature/receipt")
        XCTAssertEqual(upstream, ["remote": "origin", "merge": "refs/heads/feature/receipt"])

        // 掃除のあとは戻せないことがある（辿れなくなったコミットが消える）。
        try await git(["branch", "-D", "feature/receipt"])
        try await git(["reflog", "expire", "--expire=now", "--all"])
        try await git(["gc", "--prune=now", "--quiet"])
        let afterGC = try? await git(["cat-file", "-e", receipt + "^{commit}"])
        XCTAssertNil(afterGC, "参照に結んでいないコミットは、掃除で消えるはず")
    }

    /// 掃除のあとで mirror のリモートを足した場合。控えの参照が残っているあいだは Push を止め、リモートに送らない。
    func testPushIsStoppedWhenMirrorRemoteIsAddedAfterCleanup() async throws {
        try await makeBranch("feature/receipt", commits: 2, push: true)
        try await squashIntoMain("feature/receipt")
        try await deleteOnRemote("feature/receipt")
        let listing = try await history.branchCleanupListing()
        let outcome = await history.deleteBranches(listing.deletable, base: originMain, journal: journal)
        XCTAssertEqual(outcome.deleted.map(\.name), ["feature/receipt"])
        XCTAssertEqual(outcome.mirrorRemotes, [])
        let kept = try await undoRefs()
        XCTAssertEqual(kept.count, 1)

        let mirror = try await sandbox.makeBareRepository("mirror.git")
        try await git(["remote", "add", "--mirror=push", "backup", mirror])
        let expected = UndoRefsError.pushWouldSendUndoRefs(mirrorRemotes: ["backup"], count: 1)
        let simple = await expectError { try await self.ops.push(remote: "backup") }
        XCTAssertEqual(simple as? UndoRefsError, expected)
        let withOptions = await expectError { try await self.ops.push(PushOptions(remote: "backup")) }
        XCTAssertEqual(withOptions as? UndoRefsError, expected)
        let toOrigin = await expectError { try await self.ops.push() }
        XCTAssertEqual(toOrigin as? UndoRefsError, expected)
        XCTAssertTrue(expected.message.contains("backup"))
        XCTAssertTrue(expected.message.contains("\n" + UndoRefs.deleteAllCommand + "\n"))
        // 窓からも消せる（Undo Last Operation の「控えの参照を消す…」。Issue #89）。
        XCTAssertTrue(expected.message.hasSuffix("「控えの参照を消す…」でも消せます。"))
        // 参照を名指しする送り方（タグを 1 つ送る、リモート側のブランチを消す）は、mirror のリモートに対しては git が断る。
        try await ops.output(["tag", "v1"])
        let tagPush = await expectError { try await self.history.pushTag(name: "v1", remote: "backup") }
        XCTAssertNotNil(tagPush as? GitError)
        let branchDelete = await expectError { try await self.history.deleteRemoteBranch("main", remote: "backup") }
        XCTAssertNotNil(branchDelete as? GitError)
        let nothing = try await remoteRefs(mirror)
        XCTAssertEqual(nothing, [], "止めたはずの Push が、mirror のリモートに何かを送っている")

        // ブランチを元に戻すと参照が無くなり、Push できる。
        let record = try XCTUnwrap(try journal.records(for: ops.root).first)
        try await history.restoreDeletedBranch("feature/receipt", recordID: record.id, journal: journal)
        try await ops.push(remote: "backup")
        let mirrored = try await remoteRefs(mirror)
        XCTAssertTrue(mirrored.contains("refs/heads/feature/receipt"))
        XCTAssertFalse(mirrored.contains { $0.hasPrefix("refs/terrapin") })
    }
}
