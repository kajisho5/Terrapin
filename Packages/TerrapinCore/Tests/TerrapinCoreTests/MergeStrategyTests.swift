import Foundation
import XCTest
@testable import TerrapinCore

/// Merge の戦略（`-s`・`-X`）と、マージを保つ Rebase（`--rebase-merges`）の引数・画面の言葉・判定（Issue #41・#42）。
final class MergeStrategyArgumentTests: XCTestCase {
    func testMergeArgumentsWithStrategyAndOptions() {
        XCTAssertEqual(
            HistoryOperations.mergeArguments(ref: "feature/coupon", options: .init(strategy: .ours)),
            ["merge", "--no-edit", "--ff", "-s", "ours", "--end-of-options", "feature/coupon"]
        )
        XCTAssertEqual(
            HistoryOperations.mergeArguments(
                ref: "feature/coupon",
                options: .init(fastForward: .never, strategy: .subtree, strategyOptions: [.theirs, .patience])
            ),
            [
                "merge", "--no-edit", "--no-ff", "-s", "subtree", "-X", "theirs", "-X", "diff-algorithm=patience",
                "--end-of-options", "feature/coupon",
            ]
        )
        // 戦略を選ばなければ、今までと同じ引数。
        XCTAssertEqual(
            HistoryOperations.mergeArguments(ref: "main", options: .init(strategyOptions: [.ignoreAllSpace])),
            ["merge", "--no-edit", "--ff", "-X", "ignore-all-space", "--end-of-options", "main"]
        )
    }

    func testStrategyOptionArgumentsAreGitNames() {
        XCTAssertEqual(
            HistoryOperations.MergeStrategyOption.allCases.map(\.argument),
            ["ours", "theirs", "ignore-space-change", "ignore-all-space", "renormalize", "diff-algorithm=patience"]
        )
        XCTAssertEqual(HistoryOperations.MergeStrategy.allCases.map(\.name), ["ort", "resolve", "ours", "subtree"])
        XCTAssertEqual(HistoryOperations.MergeStrategy.allCases.filter(\.acceptsOptions), [.ort, .subtree])
        XCTAssertEqual(HistoryOperations.MergeStrategy.allCases.filter(\.alwaysCreatesMergeCommit), [.ours, .subtree])
    }

    /// nil は何も付けない、true は `--rebase-merges`、false は `--no-rebase-merges`（設定 rebase.rebaseMerges より優先）。
    func testRebaseArgumentsRebaseMerges() {
        XCTAssertEqual(
            HistoryOperations.rebaseArguments(onto: nil, upstream: "main", options: .init(rebaseMerges: true, updateRefs: true)),
            ["rebase", "--no-autosquash", "--rebase-merges", "--update-refs", "--end-of-options", "main"]
        )
        XCTAssertEqual(
            HistoryOperations.rebaseArguments(onto: nil, upstream: "main", options: .init(rebaseMerges: false)),
            ["rebase", "--no-autosquash", "--no-rebase-merges", "--end-of-options", "main"]
        )
        XCTAssertEqual(
            HistoryOperations.rebaseArguments(onto: nil, upstream: "main", options: .init(rebaseMerges: nil)),
            ["rebase", "--no-autosquash", "--end-of-options", "main"]
        )
    }

    func testRebaseMergesModeValues() {
        XCTAssertTrue(HistoryOperations.isRebaseMergesMode("rebase-cousins\n"))
        XCTAssertTrue(HistoryOperations.isRebaseMergesMode("no-rebase-cousins"))
        XCTAssertFalse(HistoryOperations.isRebaseMergesMode("cousins"))
        XCTAssertFalse(HistoryOperations.isRebaseMergesMode(""))
    }

    /// ours は Squash・Fast-forward only と、subtree は Fast-forward only と一緒に選べない。
    func testMergeProblemWithStrategies() {
        typealias Options = HistoryOperations.MergeOptions
        let oursSquash = HistoryDisplay.mergeProblem(source: "feature/coupon", options: Options(squash: true, strategy: .ours))
        XCTAssertEqual(oursSquash, "ours を選んだときは、Squash と Fast-forward only は使えません。")
        let oursOnly = HistoryDisplay.mergeProblem(source: "feature/coupon", options: Options(fastForward: .only, strategy: .ours))
        XCTAssertEqual(oursOnly, "ours を選んだときは、Squash と Fast-forward only は使えません。")
        let subtreeOnly = HistoryDisplay.mergeProblem(
            source: "feature/coupon", options: Options(fastForward: .only, strategy: .subtree)
        )
        XCTAssertEqual(subtreeOnly, "subtree を選んだときは、Fast-forward only は使えません。")
        XCTAssertNil(HistoryDisplay.mergeProblem(source: "feature/coupon", options: Options(squash: true, strategy: .subtree)))
        XCTAssertNil(HistoryDisplay.mergeProblem(source: "feature/coupon", options: Options(fastForward: .never, strategy: .ours)))
        XCTAssertNil(
            HistoryDisplay.mergeProblem(source: "feature/coupon", options: Options(fastForward: .only, strategyOptions: [.theirs]))
        )
    }

    func testStrategyWarnings() {
        XCTAssertEqual(
            HistoryDisplay.mergeStrategyWarning(strategy: nil, option: .theirs, ref: " feature/coupon "),
            "競合した箇所は、確かめずに feature/coupon の側の内容になります。"
        )
        XCTAssertEqual(
            HistoryDisplay.mergeStrategyWarning(strategy: .subtree, option: .ours, ref: "feature/coupon"),
            "競合した箇所は、確かめずに現在のブランチの内容になります。"
        )
        XCTAssertEqual(
            HistoryDisplay.mergeStrategyWarning(strategy: .ours, option: nil, ref: "feature/coupon"),
            "feature/coupon の変更は 1 つも取り込みません。マージしたという記録だけが残ります。"
        )
        XCTAssertEqual(
            HistoryDisplay.mergeStrategyWarning(strategy: .ours, option: nil, ref: ""),
            "マージ元の変更は 1 つも取り込みません。マージしたという記録だけが残ります。"
        )
        XCTAssertNil(HistoryDisplay.mergeStrategyWarning(strategy: nil, option: .patience, ref: "feature/coupon"))
        XCTAssertNil(HistoryDisplay.mergeStrategyWarning(strategy: .ort, option: nil, ref: "feature/coupon"))
        // オプションを受け取らない戦略では、オプションの注意は出さない（オプションは付けない）。
        XCTAssertNil(HistoryDisplay.mergeStrategyWarning(strategy: .resolve, option: .theirs, ref: "feature/coupon"))
    }

    func testFeatureVersions() {
        XCTAssertFalse(GitFeature.rebaseMergesConfig.isRequired)
        XCTAssertFalse(GitFeature.mergeTreeStrategyOption.isRequired)
        XCTAssertFalse(GitVersion(major: 2, minor: 40, patch: 9).supports(.rebaseMergesConfig))
        XCTAssertTrue(GitVersion(major: 2, minor: 41).supports(.rebaseMergesConfig))
        // macOS 付属の git（2.39 系）は merge-tree に -X を渡せない。
        XCTAssertFalse(GitVersion(major: 2, minor: 39, patch: 5).supports(.mergeTreeStrategyOption))
        XCTAssertTrue(GitVersion(major: 2, minor: 43).supports(.mergeTreeStrategyOption))
    }

    /// マージを保つときの一覧: 親が子より先の順に、マージの行も並べる。取り込んだブランチの側の行に印を付ける。
    func testMergeRows() {
        func commit(_ hash: String, _ parents: [String], _ subject: String) -> Commit {
            Commit(
                hash: hash, shortHash: String(hash.prefix(4)), parents: parents, authorName: "Test User",
                authorEmail: "test@example.invalid", authorDate: Date(timeIntervalSince1970: 0), subject: subject
            )
        }
        // base ← a ← c ← m(c, b)、a ← b
        let commits = [
            commit("m000", ["c000", "b000"], "Merge branch 'feature/receipt-number'"),
            commit("c000", ["a000"], "Show receipt"),
            commit("b000", ["a000"], "Add receipt number"),
            commit("a000", ["base"], "Add receipt"),
        ]
        let rows = RebaseEditor.mergeRows(commits, order: ["a000", "b000", "c000", "m000", "unknown"], head: "m000")
        XCTAssertEqual(rows.map(\.id), ["a000", "b000", "c000", "m000"])
        XCTAssertEqual(rows.map(\.isMerge), [false, false, false, true])
        XCTAssertEqual(rows.map(\.isOnMergedBranch), [false, true, false, false])
        XCTAssertEqual(RebaseEditor.mergeCount(newestFirst: commits), 1)
    }
}

/// 一時フォルダの本物のリポジトリで、戦略を付けた Merge と、マージを保つ Rebase を確かめる。名前はすべて架空。
/// 手元（Linux）の git 2.43.0 で通ることを確かめた。git 2.39.5 でも同じ結果になることを、同じ手順のシェルで確かめた
/// （docs/design/batch-67/DESIGN.md の 3 章・4 章の「実装で確かめたこと」）。
final class MergeStrategyIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var repo: RepositoryOperations!
    private var history: HistoryOperations!

    override func setUp() async throws {
        sandbox = try GitSandbox()
        repo = try await sandbox.makeRepository("sample-shop")
        history = HistoryOperations(root: repo.root, runner: sandbox.runner)
        try repo.write("coupon.txt", "base\n")
        try repo.write("README.md", "sample-shop\n")
        try await commitAll("Initial")
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    @discardableResult
    private func commitAll(_ message: String) async throws -> String {
        try await repo.output(["add", "-A"])
        try await repo.output(["commit", "-q", "-m", message])
        return try await repo.output(["rev-parse", "HEAD"])
    }

    private func version() async throws -> GitVersion {
        try await GitConfigService(runner: sandbox.runner).gitVersion(in: repo.root)
    }

    /// main と feature/coupon の両方で coupon.txt の同じ行を変え、feature/coupon では別のファイルも足す。main に戻る。
    private func makeConflictingBranches() async throws {
        try await repo.output(["checkout", "-q", "-b", "feature/coupon"])
        try repo.write("coupon.txt", "coupon side\n")
        try repo.write("Coupon.swift", "struct Coupon {}\n")
        try await commitAll("Change coupon")
        try await repo.output(["checkout", "-q", "main"])
        try repo.write("coupon.txt", "main side\n")
        try await commitAll("Change coupon on main")
    }

    /// `-X theirs` は、競合した箇所を相手の内容にして止まらずに終わる。競合しない変更（Coupon.swift）も取り込む。
    func testMergeStrategyOptionTheirsTakesTheirSideForConflicts() async throws {
        try await makeConflictingBranches()
        let result = try await history.merge(ref: "feature/coupon", options: .init(strategyOptions: [.theirs]))
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(try repo.read("coupon.txt"), "coupon side\n")
        XCTAssertTrue(repo.exists("Coupon.swift"))
        let parents = try await repo.output(["rev-list", "--parents", "-1", "HEAD"]).split(separator: " ")
        XCTAssertEqual(parents.count, 3, "マージコミット（親が 2 つ）")
    }

    /// `-s ours` は相手の変更を 1 つも取り込まず、親が 2 つのマージコミットだけを作る。
    func testMergeStrategyOursKeepsCurrentContent() async throws {
        try await makeConflictingBranches()
        let theirs = try await repo.output(["rev-parse", "feature/coupon"])
        let result = try await history.merge(ref: "feature/coupon", options: .init(strategy: .ours))
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(try repo.read("coupon.txt"), "main side\n")
        XCTAssertFalse(repo.exists("Coupon.swift"))
        let second = try await repo.output(["rev-parse", "HEAD^2"])
        XCTAssertEqual(second, theirs)
        let diff = try await repo.output(["diff", "--name-only", "HEAD^1", "HEAD"])
        XCTAssertEqual(diff, "", "中身は現在のブランチのまま")
    }

    /// git の動きの確認: ours は `--ff-only` を付けても早送りせずにマージコミットを作る（画面で一緒に選べなくする理由）。
    func testOursWithFastForwardOnlyStillCreatesMergeCommit() async throws {
        try await repo.output(["checkout", "-q", "-b", "feature/coupon"])
        try repo.write("Coupon.swift", "struct Coupon {}\n")
        let theirs = try await commitAll("Add coupon")
        try await repo.output(["checkout", "-q", "main"])
        _ = try await history.merge(ref: "feature/coupon", options: .init(fastForward: .only, strategy: .ours))
        let head = try await repo.output(["rev-parse", "HEAD"])
        XCTAssertNotEqual(head, theirs, "早送りしていない")
        let second = try await repo.output(["rev-parse", "HEAD^2"])
        XCTAssertEqual(second, theirs)
    }

    /// 見込みにも `-X` を渡す。`-X theirs` なら競合なし、付けなければ競合しそう（2.43 から）。
    func testPreviewPassesStrategyOption() async throws {
        guard try await version().supports(.mergeTreeStrategyOption) else {
            throw XCTSkip("merge-tree に -X が無い git")
        }
        try await makeConflictingBranches()
        let service = MergePreviewService(root: repo.root, runner: sandbox.runner)
        let plain = await service.merge("feature/coupon")
        guard case .conflicts = plain else { return XCTFail("-X なしでは競合しそうと出るはず: \(plain)") }
        let theirs = await service.merge("feature/coupon", strategyOption: .theirs)
        XCTAssertEqual(theirs, .clean)
    }

    /// 2.43 より前の git では、`-X` 付きの見込みは調べない（merge-tree を動かさない）。`-X` なしは今までどおり調べる。
    func testPreviewWithStrategyOptionNeedsNewerGit() async throws {
        try await makeConflictingBranches()
        let path = sandbox.path("fake-git.sh")
        let script = """
        #!/bin/sh
        for argument in "$@"; do
          case "$argument" in
            version) echo 'git version 2.39.5 (Apple Git-154)'; exit 0 ;;
            -X) echo 'error: unknown switch' >&2; exit 129 ;;
          esac
        done
        exec '\(sandbox.runner.gitPath)' "$@"
        """
        try Data(script.utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        let service = MergePreviewService(root: repo.root, runner: GitRunner(gitPath: path, environment: sandbox.runner.baseEnvironment))
        let withOption = await service.merge("feature/coupon", strategyOption: .theirs)
        XCTAssertEqual(
            withOption,
            .unavailable(.gitTooOld(GitVersion(major: 2, minor: 39, patch: 5), needed: GitVersion(major: 2, minor: 43)))
        )
        let plain = await service.merge("feature/coupon")
        guard case .conflicts = plain else { return XCTFail("2.39 でも -X なしの見込みは出る: \(plain)") }
    }

    // MARK: - マージを保つ Rebase

    /// feature/receipt に、feature/receipt-number を取り込んだマージを作る。main にも 1 つ足す。feature/receipt に戻る。
    private func makeBranchWithMerge() async throws {
        try await repo.output(["checkout", "-q", "-b", "feature/receipt"])
        try repo.write("Receipt.swift", "struct Receipt {}\n")
        try await commitAll("Add receipt")
        try await repo.output(["checkout", "-q", "-b", "feature/receipt-number"])
        try repo.write("ReceiptNumber.swift", "struct ReceiptNumber {}\n")
        try await commitAll("Add receipt number")
        try await repo.output(["checkout", "-q", "feature/receipt"])
        try repo.write("ReceiptView.swift", "struct ReceiptView {}\n")
        try await commitAll("Show receipt")
        try await repo.output(["merge", "-q", "--no-ff", "--no-edit", "feature/receipt-number"])
        try await repo.output(["checkout", "-q", "main"])
        try repo.write("README.md", "sample-shop v2\n")
        try await commitAll("Update readme on main")
        try await repo.output(["checkout", "-q", "feature/receipt"])
    }

    private func mergesAfterMain() async throws -> Int {
        let listed = try await repo.output(["rev-list", "--merges", "main..HEAD"])
        return listed.split(separator: "\n").count
    }

    func testRebaseMergesKeepsShapeAndNoRebaseMergesOverridesConfig() async throws {
        try await makeBranchWithMerge()
        let before = try await repo.output(["rev-parse", "HEAD"])
        _ = try await repo.output(["config", "rebase.rebaseMerges", "true"])

        // 設定が真でも、false（--no-rebase-merges）なら 1 本の履歴にする。
        var result = try await history.rebase(upstream: "main", options: .init(rebaseMerges: false))
        XCTAssertEqual(result, .completed)
        var merges = try await mergesAfterMain()
        XCTAssertEqual(merges, 0)

        try await repo.output(["reset", "-q", "--hard", before])
        result = try await history.rebase(upstream: "main", options: .init(rebaseMerges: true))
        XCTAssertEqual(result, .completed)
        merges = try await mergesAfterMain()
        XCTAssertEqual(merges, 1, "マージが保たれる")
        var onMain = true
        do {
            try await repo.output(["merge-base", "--is-ancestor", "main", "HEAD"])
        } catch {
            onMain = false
        }
        XCTAssertTrue(onMain, "main の上に載る")
        XCTAssertTrue(repo.exists("ReceiptNumber.swift"))
        XCTAssertEqual(try repo.read("README.md"), "sample-shop v2\n")
    }

    func testRebaseMergesConfigured() async throws {
        let absent = try await history.rebaseMergesConfigured()
        XCTAssertFalse(absent)
        for (value, expected) in [("true", true), ("false", false), ("rebase-cousins", true), ("no-rebase-cousins", true)] {
            _ = try await repo.output(["config", "rebase.rebaseMerges", value])
            let configured = try await history.rebaseMergesConfigured()
            XCTAssertEqual(configured, expected, "rebase.rebaseMerges=\(value)")
        }
        _ = try await repo.output(["config", "rebase.rebaseMerges", "sometimes"])
        do {
            _ = try await history.rebaseMergesConfigured()
            XCTFail("git の読めない値は失敗として伝える")
        } catch is GitError {}
    }

    /// 一覧の並び（親が子より先）と、取り込んだブランチの側の印。
    func testTopologicalOrderAndMergeRows() async throws {
        try await makeBranchWithMerge()
        let order = try await history.rebaseTopologicalOrder(upstream: "main")
        let commits = try await LogService(runner: sandbox.runner).commits(
            root: repo.root, query: LogQuery(scope: .ref("main..HEAD"))
        )
        let rows = RebaseEditor.mergeRows(commits, order: order, head: order.last)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.last?.isMerge, true)
        XCTAssertEqual(rows.first?.subject, "Add receipt")
        XCTAssertEqual(rows.filter(\.isOnMergedBranch).map(\.subject), ["Add receipt number"])
        XCTAssertEqual(Set(rows.prefix(3).map(\.subject)), ["Add receipt", "Add receipt number", "Show receipt"])
    }
}
