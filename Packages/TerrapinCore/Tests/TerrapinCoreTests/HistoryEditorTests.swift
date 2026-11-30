import XCTest
@testable import TerrapinCore

/// Rebase 画面の行の扱いと、履歴を作り替える画面の表示用の文字のテスト。名前はすべて架空。
final class HistoryEditorTests: XCTestCase {
    private func commit(_ number: Int, parents: Int = 1, body: String = "") -> Commit {
        let hash = String(repeating: String(number), count: 40)
        return Commit(
            hash: hash, shortHash: String(hash.prefix(7)),
            parents: (0..<parents).map { String(repeating: "p\($0)", count: 20) },
            authorName: "Sample", authorEmail: "sample@example.invalid", authorDate: Date(timeIntervalSince1970: 0),
            subject: "c\(number)", body: body
        )
    }

    private func row(_ number: Int, _ choice: RebaseChoice = .pick) -> RebaseEditorRow {
        let hash = String(repeating: String(number), count: 40)
        return RebaseEditorRow(id: hash, shortHash: String(hash.prefix(7)), subject: "c\(number)", originalMessage: "c\(number)", choice: choice)
    }

    // MARK: - 行の作成

    func testRowsAreOldestFirstAndSkipMerges() {
        let newestFirst = [commit(3), commit(2, parents: 2), commit(1, body: "本文")]
        let rows = RebaseEditor.rows(newestFirst: newestFirst)
        XCTAssertEqual(rows.map(\.subject), ["c1", "c3"])
        XCTAssertEqual(rows[0].originalMessage, "c1\n\n本文")
        XCTAssertEqual(rows[0].message, "c1\n\n本文", "reword の初期値は元のメッセージ")
        XCTAssertEqual(rows.map(\.choice), [.pick, .pick])
        XCTAssertEqual(RebaseEditor.mergeCount(newestFirst: newestFirst), 1)
    }

    // MARK: - 並べ替え

    func testMoveUpAndDown() {
        let rows = [row(1), row(2), row(3)]
        XCTAssertEqual(RebaseEditor.moved(rows, id: rows[2].id, by: -1).map(\.subject), ["c1", "c3", "c2"])
        XCTAssertEqual(RebaseEditor.moved(rows, id: rows[0].id, by: 1).map(\.subject), ["c2", "c1", "c3"])
    }

    func testMoveBeyondEdgesDoesNothing() {
        let rows = [row(1), row(2)]
        XCTAssertFalse(RebaseEditor.canMove(rows, id: rows[0].id, by: -1))
        XCTAssertFalse(RebaseEditor.canMove(rows, id: rows[1].id, by: 1))
        XCTAssertFalse(RebaseEditor.canMove(rows, id: "unknown", by: 1))
        XCTAssertFalse(RebaseEditor.canMove(rows, id: rows[0].id, by: 0))
        XCTAssertTrue(RebaseEditor.canMove(rows, id: rows[0].id, by: 1))
        XCTAssertEqual(RebaseEditor.moved(rows, id: rows[0].id, by: -1), rows)
    }

    // MARK: - 検証

    func testValidRowsHaveNoProblems() {
        XCTAssertEqual(RebaseEditor.problems([row(1), row(2, .squash), row(3, .fixup), row(4, .drop)]), [])
    }

    func testNoCommits() {
        XCTAssertEqual(RebaseEditor.problems([]), [.noCommits])
    }

    func testFirstRowCannotBeSquashOrFixup() {
        XCTAssertEqual(RebaseEditor.problems([row(1, .squash), row(2)]), [.firstKeptCannotCombine(shortHash: "1111111", choice: .squash)])
        XCTAssertEqual(RebaseEditor.problems([row(1, .fixup), row(2)]), [.firstKeptCannotCombine(shortHash: "1111111", choice: .fixup)])
    }

    func testFirstKeptRowAfterDropsCannotBeSquash() {
        let problems = RebaseEditor.problems([row(1, .drop), row(2, .fixup), row(3)])
        XCTAssertEqual(problems, [.firstKeptCannotCombine(shortHash: "2222222", choice: .fixup)])
        XCTAssertTrue(problems[0].message.contains("Fixup"))
    }

    func testAllDropped() {
        XCTAssertEqual(RebaseEditor.problems([row(1, .drop), row(2, .drop)]), [.nothingKept])
    }

    func testEmptyRewordMessage() {
        var reword = row(2, .reword)
        reword.message = "  \n"
        XCTAssertEqual(RebaseEditor.problems([row(1), reword]), [.emptyRewordMessage(shortHash: "2222222")])
    }

    // MARK: - 変更の有無と指示

    func testIsUnchanged() {
        let rows = [row(1), row(2)]
        let order = rows.map(\.id)
        XCTAssertTrue(RebaseEditor.isUnchanged(rows, originalOrder: order))
        XCTAssertFalse(RebaseEditor.isUnchanged(RebaseEditor.moved(rows, id: rows[1].id, by: -1), originalOrder: order))
        XCTAssertFalse(RebaseEditor.isUnchanged([row(1), row(2, .edit)], originalOrder: order))
    }

    func testPlanKeepsOrderAndActions() {
        var reword = row(2, .reword)
        reword.message = "新しい件名"
        let plan = RebaseEditor.plan([row(3, .drop), reword, row(1, .squash)], upstream: "main")
        XCTAssertEqual(plan.upstream, "main")
        XCTAssertNil(plan.onto)
        XCTAssertEqual(plan.steps, [
            RebaseStep(commit: row(3).id, action: .drop),
            RebaseStep(commit: row(2).id, action: .reword(message: "新しい件名")),
            RebaseStep(commit: row(1).id, action: .squash),
        ])
    }

    func testSummary() {
        XCTAssertEqual(RebaseEditor.summary([row(1), row(2), row(3, .squash), row(4, .drop)]), "Pick 2・Squash 1・Drop 1")
        XCTAssertEqual(RebaseEditor.summary([]), "")
    }

    // MARK: - autosquash

    /// 件名を指定した行（ハッシュは番号を 40 文字並べたもの）。
    private func titled(_ number: Int, _ subject: String, _ choice: RebaseChoice = .pick) -> RebaseEditorRow {
        let hash = String(repeating: String(number), count: 40)
        return RebaseEditorRow(id: hash, shortHash: String(hash.prefix(7)), subject: subject, originalMessage: subject, choice: choice)
    }

    private func layout(_ rows: [RebaseEditorRow]) -> [String] {
        rows.map { "\($0.choice.title) \($0.subject)" }
    }

    func testAutosquashMovesFixupAndSquashAfterTarget() {
        let rows = [
            titled(1, "Add payment model"),
            titled(2, "Add cart view"),
            titled(3, "fixup! Add payment model"),
            titled(4, "squash! Add cart view"),
        ]
        XCTAssertEqual(layout(RebaseEditor.autosquashed(rows)), [
            "Pick Add payment model", "Fixup fixup! Add payment model",
            "Pick Add cart view", "Squash squash! Add cart view",
        ])
    }

    func testAutosquashKeepsOriginalOrderAmongFixupsOfSameTarget() {
        let rows = [
            titled(1, "Add payment model"),
            titled(2, "squash! Add payment model"),
            titled(3, "Add cart view"),
            titled(4, "fixup! Add payment model"),
        ]
        XCTAssertEqual(layout(RebaseEditor.autosquashed(rows)), [
            "Pick Add payment model", "Squash squash! Add payment model", "Fixup fixup! Add payment model",
            "Pick Add cart view",
        ])
    }

    func testAutosquashRepeatedMarkersUseFirstMarkerForChoice() {
        let rows = [titled(1, "Add payment model"), titled(2, "Add cart view"), titled(3, "fixup! squash! Add payment model")]
        XCTAssertEqual(layout(RebaseEditor.autosquashed(rows)), [
            "Pick Add payment model", "Fixup fixup! squash! Add payment model", "Pick Add cart view",
        ])
    }

    func testAutosquashMatchesExactTitleBeforeHashAndPrefix() {
        // 「Add cart」は 2 行目の件名と完全に一致するので、先頭一致する 1 行目ではなく 2 行目へ。
        let rows = [titled(1, "Add cart view"), titled(2, "Add cart"), titled(3, "Add receipt"), titled(4, "fixup! Add cart")]
        XCTAssertEqual(layout(RebaseEditor.autosquashed(rows)), [
            "Pick Add cart view", "Pick Add cart", "Fixup fixup! Add cart", "Pick Add receipt",
        ])
    }

    func testAutosquashMatchesHashAndTitlePrefix() {
        let rows = [
            titled(1, "Add payment model"),
            titled(2, "Add cart view"),
            titled(3, "Add receipt"),
            titled(4, "fixup! 1111111"),
            titled(5, "squash! Add cart"),
        ]
        XCTAssertEqual(layout(RebaseEditor.autosquashed(rows)), [
            "Pick Add payment model", "Fixup fixup! 1111111",
            "Pick Add cart view", "Squash squash! Add cart",
            "Pick Add receipt",
        ])
    }

    func testAutosquashLeavesUnmatchedLaterTargetAmendAndNonPickRows() {
        let rows = [
            titled(1, "fixup! Add cart view"),        // 対象が後ろにしかない
            titled(2, "Add cart view"),
            titled(3, "amend! Add cart view"),        // fixup -C に当たる扱いが無いので動かさない
            titled(4, "Add receipt"),
            titled(5, "fixup! Add cart view", .drop), // 利用者が Drop にした行は動かさない
            titled(6, "fixup! Unknown"),
        ]
        XCTAssertEqual(RebaseEditor.autosquashed(rows), rows)
    }

    func testAutosquashIgnoresMarkerWithoutSpace() {
        let rows = [titled(1, "Add cart view"), titled(2, "Add receipt"), titled(3, "fixup!Add cart view")]
        XCTAssertEqual(RebaseEditor.autosquashed(rows), rows)
    }

    // MARK: - Cherry-pick の並び

    func testOldestFirstInsertionIndex() {
        XCTAssertEqual(HistoryDisplay.oldestFirstInsertionIndex(isAncestorOfExisting: []), 0)
        XCTAssertEqual(HistoryDisplay.oldestFirstInsertionIndex(isAncestorOfExisting: [false, false]), 2, "子孫が無ければ末尾")
        XCTAssertEqual(HistoryDisplay.oldestFirstInsertionIndex(isAncestorOfExisting: [false, true, true]), 1, "最初の子孫の前")
        XCTAssertEqual(HistoryDisplay.oldestFirstInsertionIndex(isAncestorOfExisting: [true]), 0)
    }

    // MARK: - 状態の表示

    func testOngoingOperation() {
        XCTAssertEqual(HistoryDisplay.ongoingOperation(.merging), .merge)
        XCTAssertEqual(HistoryDisplay.ongoingOperation(.rebasing(RebaseProgress(isInteractive: true))), .rebase)
        XCTAssertEqual(HistoryDisplay.ongoingOperation(.cherryPicking), .cherryPick)
        XCTAssertEqual(HistoryDisplay.ongoingOperation(.reverting), .revert)
        XCTAssertNil(HistoryDisplay.ongoingOperation(.normal))
        XCTAssertNil(HistoryDisplay.ongoingOperation(.bisecting))
        XCTAssertNil(HistoryDisplay.ongoingOperation(.applyingPatches))
        XCTAssertTrue(OngoingOperation.rebase.canSkip)
        XCTAssertTrue(OngoingOperation.cherryPick.canSkip)
        XCTAssertFalse(OngoingOperation.merge.canSkip)
        XCTAssertFalse(OngoingOperation.revert.canSkip)
    }

    func testStateTitle() {
        XCTAssertEqual(HistoryDisplay.stateTitle(.rebasing(RebaseProgress(isInteractive: true, current: 2, total: 5))), "リベース中（5 件中 2 件目）")
        XCTAssertEqual(HistoryDisplay.stateTitle(.rebasing(RebaseProgress(isInteractive: false))), "リベース中")
        XCTAssertEqual(HistoryDisplay.stateTitle(.merging), "マージ中")
        XCTAssertEqual(HistoryDisplay.stateTitle(.cherryPicking), "Cherry-pick 中")
        XCTAssertEqual(HistoryDisplay.stateTitle(.reverting), "Revert 中")
    }

    func testOursTheirsNoteMentionsReversalOnlyForRebase() {
        let rebase = HistoryDisplay.oursTheirsNote(.rebasing(RebaseProgress(isInteractive: true)))
        XCTAssertTrue(rebase?.contains("逆") == true)
        XCTAssertFalse(HistoryDisplay.oursTheirsNote(.merging)?.contains("逆") ?? true)
        XCTAssertNil(HistoryDisplay.oursTheirsNote(.normal))
    }

    func testResetExplanationWarnsOnlyForHard() {
        XCTAssertTrue(HistoryDisplay.resetExplanation(.hard).contains("取り消せません"))
        XCTAssertFalse(HistoryDisplay.resetExplanation(.soft).contains("取り消せません"))
        XCTAssertFalse(HistoryDisplay.resetExplanation(.mixed).contains("取り消せません"))
    }

    func testShortHashAndReflogDescription() {
        XCTAssertEqual(HistoryDisplay.shortHash("0123456789abcdef"), "0123456")
        XCTAssertEqual(HistoryDisplay.reflogDescription("  "), "（説明なし）")
        XCTAssertEqual(HistoryDisplay.reflogDescription("commit: c1\n"), "commit: c1")
    }

    // MARK: - Merge の入力

    func testMergeProblem() {
        typealias Options = HistoryOperations.MergeOptions
        XCTAssertNotNil(HistoryDisplay.mergeProblem(source: " ", options: Options()))
        XCTAssertNil(HistoryDisplay.mergeProblem(source: "feature/cart", options: Options()))
        XCTAssertNotNil(HistoryDisplay.mergeProblem(source: "feature/cart", options: Options(fastForward: .never, squash: true)))
        XCTAssertNotNil(HistoryDisplay.mergeProblem(source: "feature/cart", options: Options(fastForward: .only, squash: true)))
        XCTAssertNotNil(HistoryDisplay.mergeProblem(source: "feature/cart", options: Options(message: "")))
        XCTAssertNil(HistoryDisplay.mergeProblem(source: "feature/cart", options: Options(fastForward: .never, noCommit: true, message: "取り込み")))
    }

    func testMergeSourcesExcludeCurrentBranchAndDuplicates() {
        let branches = BranchList(
            current: "main",
            local: [
                Branch(name: "main", fullName: "refs/heads/main", isRemote: false, commitHash: "a", isCurrent: true),
                Branch(name: "feature/cart", fullName: "refs/heads/feature/cart", isRemote: false, commitHash: "b"),
            ],
            remote: [Branch(name: "origin/main", fullName: "refs/remotes/origin/main", isRemote: true, commitHash: "a")]
        )
        XCTAssertEqual(
            HistoryDisplay.mergeSources(branches: branches, tagNames: ["v1.0.0", "feature/cart"]),
            ["feature/cart", "origin/main", "v1.0.0"]
        )
    }

    // MARK: - 親の指定

    func testMainlineChoices() {
        XCTAssertEqual(HistoryDisplay.mainlineChoices(parentCounts: [1, 1]), [])
        XCTAssertEqual(HistoryDisplay.mainlineChoices(parentCounts: [1, 2]), [1, 2])
        XCTAssertEqual(HistoryDisplay.mainlineChoices(parentCounts: [3, 2]), [1, 2, 3])
    }

    func testMainlineProblem() {
        XCTAssertNil(HistoryDisplay.mainlineProblem(parentCounts: [1, 1], mainline: nil))
        XCTAssertNotNil(HistoryDisplay.mainlineProblem(parentCounts: [2], mainline: nil), "マージコミットは親の指定が必須")
        XCTAssertNil(HistoryDisplay.mainlineProblem(parentCounts: [2], mainline: 2))
        XCTAssertNil(HistoryDisplay.mainlineProblem(parentCounts: [1, 2], mainline: 1), "マージではないコミットにも -m 1 は付けられる")
        XCTAssertNotNil(HistoryDisplay.mainlineProblem(parentCounts: [1, 2], mainline: 2))
        XCTAssertNotNil(HistoryDisplay.mainlineProblem(parentCounts: [2, 3], mainline: 3))
        XCTAssertNotNil(HistoryDisplay.mainlineProblem(parentCounts: [2], mainline: 0))
    }

    func testHistoryErrorMessage() {
        XCTAssertTrue(HistoryDisplay.message(for: .invalidRebasePlan(reason: "理由")).contains("理由"))
    }

    // MARK: - 競合の解決の引数

    func testConflictArgumentsPutPathAfterDoubleDash() {
        XCTAssertEqual(
            HistoryOperations.takeSideArguments(.ours, path: "-a [b].txt"),
            ["checkout", "--ours", "--", ":(literal)-a [b].txt"]
        )
        XCTAssertEqual(HistoryOperations.takeSideArguments(.theirs, path: "x")[1], "--theirs")
        XCTAssertEqual(HistoryOperations.markResolvedArguments(path: "x"), ["add", "--", ":(literal)x"])
    }
}

/// 本物のリポジトリで、Rebase 画面の指示と競合の解決を確かめる。
final class HistoryEditorIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var repo: RepositoryOperations!
    private var history: HistoryOperations!

    override func setUp() async throws {
        sandbox = try GitSandbox()
        repo = try await sandbox.makeRepository()
        history = HistoryOperations(root: repo.root, runner: sandbox.runner)
        try repo.write("base.txt", "base\n")
        _ = try await repo.commit(message: "base", paths: ["base.txt"])
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private func commitFile(_ name: String, _ text: String, message: String) async throws {
        try repo.write(name, text)
        _ = try await repo.commit(message: message, paths: [name])
    }

    private func subjects() async throws -> [String] {
        try await LogService(runner: sandbox.runner).commits(root: repo.root).map(\.subject)
    }

    func testRowsFromLogDriveRebasePlan() async throws {
        try await repo.output(["switch", "-q", "-c", "feature/cart"])
        try await commitFile("a.txt", "a\n", message: "add a")
        try await commitFile("b.txt", "b\n", message: "add b")
        try await commitFile("c.txt", "c\n", message: "add c")

        let commits = try await LogService(runner: sandbox.runner).commits(root: repo.root, query: LogQuery(scope: .ref("main..HEAD")))
        var rows = RebaseEditor.rows(newestFirst: commits)
        XCTAssertEqual(rows.map(\.subject), ["add a", "add b", "add c"])
        let original = rows.map(\.id)

        // c を先頭へ移し、b を a にまとめる。
        rows = RebaseEditor.moved(rows, id: rows[2].id, by: -2)
        rows[2].choice = .fixup
        XCTAssertEqual(rows.map(\.subject), ["add c", "add a", "add b"])
        XCTAssertEqual(RebaseEditor.problems(rows), [])
        XCTAssertFalse(RebaseEditor.isUnchanged(rows, originalOrder: original))

        let result = try await history.rebase(plan: RebaseEditor.plan(rows, upstream: "main"))
        XCTAssertEqual(result, .completed)
        let after = try await subjects()
        XCTAssertEqual(after, ["add a", "add c", "base"])
        XCTAssertTrue(repo.exists("b.txt"))
    }

    private func makeConflict() async throws {
        try await commitFile("cart.txt", "base\n", message: "cart")
        try await repo.output(["switch", "-q", "-c", "feature/cart"])
        try await commitFile("cart.txt", "feature\n", message: "feature change")
        try await repo.output(["switch", "-q", "main"])
        try await commitFile("cart.txt", "main\n", message: "main change")
    }

    func testTakeOursDuringMergeThenContinue() async throws {
        try await makeConflict()
        let merged = try await history.merge(ref: "feature/cart")
        XCTAssertEqual(merged, .conflicted(["cart.txt"]))

        try await history.takeSide(.ours, path: "cart.txt")
        let remaining = try await history.conflictedPaths()
        XCTAssertEqual(remaining, [])
        XCTAssertEqual(try repo.read("cart.txt"), "main\n")
        let continued = try await history.mergeContinue()
        XCTAssertEqual(continued, .completed)
    }

    func testTakeTheirsDuringRebaseIsOwnCommit() async throws {
        try await makeConflict()
        try await repo.output(["switch", "-q", "feature/cart"])
        let rebased = try await history.rebase(upstream: "main")
        XCTAssertEqual(rebased, .conflicted(["cart.txt"]))
        let state = try await history.state()
        XCTAssertEqual(HistoryDisplay.ongoingOperation(state), .rebase)

        // リベース中の theirs は、載せ替えている自分のコミット（feature 側）。
        try await history.takeSide(.theirs, path: "cart.txt")
        XCTAssertEqual(try repo.read("cart.txt"), "feature\n")
        let continued = try await history.rebaseContinue()
        XCTAssertEqual(continued, .completed)
        let after = try await subjects()
        XCTAssertEqual(after.prefix(2), ["feature change", "main change"])
    }

    func testMarkResolvedAfterManualEdit() async throws {
        try await makeConflict()
        _ = try await history.merge(ref: "feature/cart")
        try repo.write("cart.txt", "main + feature\n")
        try await history.markResolved(path: "cart.txt")
        let remaining = try await history.conflictedPaths()
        XCTAssertEqual(remaining, [])
    }

    // MARK: - 競合の印が残っていたら解決済みにしない

    func testMarkResolvedRefusesWhenGitMarkersRemain() async throws {
        try await makeConflict()
        _ = try await history.merge(ref: "feature/cart")
        // git が書いた印のまま（直していない）。
        do {
            try await history.markResolved(path: "cart.txt")
            XCTFail("印が残ったまま解決済みにできてしまった")
        } catch let error as ConflictMarkersRemainError {
            XCTAssertEqual(error, ConflictMarkersRemainError(path: "cart.txt", lines: [1, 3, 5]))
            XCTAssertTrue(error.message.contains("cart.txt の 1, 3, 5 行目"), error.message)
        }
        let stillConflicted = try await history.conflictedPaths()
        XCTAssertEqual(stillConflicted, ["cart.txt"], "git add されてはいけない")

        // 利用者が確かめたうえでなら、解決済みにできる（git add と同じ）。
        try await history.markResolved(path: "cart.txt", allowConflictMarkers: true)
        let remaining = try await history.conflictedPaths()
        XCTAssertEqual(remaining, [])
    }

    func testMarkResolvedRefusesDiff3MarkersAndReportsLines() async throws {
        try await makeConflict()
        try await repo.output(["config", "merge.conflictStyle", "diff3"])
        _ = try await history.merge(ref: "feature/cart")
        let lines = try await history.remainingConflictMarkerLines(path: "cart.txt")
        XCTAssertEqual(lines, [1, 3, 5, 7], "祖先の印（|||||||）も数える")
    }

    func testMarkResolvedAcceptsRulesThatLookLikeMarkers() async throws {
        try await makeConflict()
        _ = try await history.merge(ref: "feature/cart")
        // 見出しの下線（区切りの印と同じ形）だけが残っている文書。
        try repo.write("cart.txt", "Cart\n=======\n\nmain + feature\n")
        try await history.markResolved(path: "cart.txt")
        let remaining = try await history.conflictedPaths()
        XCTAssertEqual(remaining, [])
    }

    func testMarkResolvedSkipsBinaryFiles() async throws {
        try await makeConflict()
        _ = try await history.merge(ref: "feature/cart")
        // 先頭に NUL があるファイルは、印に見えるバイトがあってもバイナリとして扱う。
        try Data([0, 1, 2] + Array("\n<<<<<<< ours\nx\n=======\ny\n>>>>>>> theirs\n".utf8))
            .write(to: URL(fileURLWithPath: repo.root + "/cart.txt"))
        try await history.markResolved(path: "cart.txt")
        let remaining = try await history.conflictedPaths()
        XCTAssertEqual(remaining, [])
    }

    func testMarkResolvedFollowsAttributes() async throws {
        try await makeConflict()
        _ = try await history.merge(ref: "feature/cart")
        let attributes = repo.root + "/.git/info/attributes"
        // `-diff`（binary の属性と同じ）なら確かめない。
        try Data("cart.txt -diff\n".utf8).write(to: URL(fileURLWithPath: attributes))
        let unchecked = try await history.remainingConflictMarkerLines(path: "cart.txt")
        XCTAssertEqual(unchecked, [])
        // conflict-marker-size に合わせる（git も同じ長さの印を書く）。
        try Data("cart.txt conflict-marker-size=10\n".utf8).write(to: URL(fileURLWithPath: attributes))
        try repo.write("cart.txt", "<<<<<<<<<< ours\nm\n==========\nf\n>>>>>>>>>> theirs\n<<<<<<< not a marker\n")
        let sized = try await history.remainingConflictMarkerLines(path: "cart.txt")
        XCTAssertEqual(sized, [1, 3, 5])
    }

    func testMarkResolvedAfterDeletingFile() async throws {
        try await makeConflict()
        _ = try await history.merge(ref: "feature/cart")
        try repo.delete("cart.txt")
        let lines = try await history.remainingConflictMarkerLines(path: "cart.txt")
        XCTAssertEqual(lines, [], "消したファイルは確かめる中身が無い")
    }

    func testTakeSideIsNotAffectedByMarkerCheck() async throws {
        try await makeConflict()
        _ = try await history.merge(ref: "feature/cart")
        // 作業ツリーには git の書いた印が残っているが、片方を採る解決はその中身で置き換えるので止めない。
        let before = try await history.remainingConflictMarkerLines(path: "cart.txt")
        XCTAssertFalse(before.isEmpty)
        try await history.takeSide(.ours, path: "cart.txt")
        XCTAssertEqual(try repo.read("cart.txt"), "main\n")
        let remaining = try await history.conflictedPaths()
        XCTAssertEqual(remaining, [])
    }
}
