import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 一時フォルダに本物のリポジトリを作って、履歴を作り替える操作と参照の管理を確かめるテスト。名前はすべて架空。
final class HistoryIntegrationTests: XCTestCase {
    private var base = ""
    private var root = ""
    private var gitPath = ""
    private var environment: [String: String] = [:]
    private var runner: GitRunner!
    private var sut: HistoryOperations!
    private var minute = 0

    /// コミットの日時の基準（1 件ごとに 1 分ずつ進める）。
    private let baseTime = 1_700_000_000

    override func setUp() async throws {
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
        gitPath = git
        self.environment = environment
        runner = GitRunner(gitPath: git, environment: environment)

        let baseURL = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        let repo = baseURL.appendingPathComponent("サンプル 店舗")   // 空白と日本語を含む場所に作る
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        root = PathKey.normalize(repo)
        base = (root as NSString).deletingLastPathComponent
        try await runner.run(["init", "-q", "-b", "main"], in: root)
        sut = HistoryOperations(root: root, runner: datedRunner())
    }

    override func tearDown() async throws {
        if !base.isEmpty { try? FileManager.default.removeItem(atPath: base) }
    }

    // MARK: - 準備

    /// 実行のたびに 1 分進めた日時を使う runner（コミットの順番を確実に決めるため）。
    private func datedRunner() -> GitRunner {
        minute += 1
        var dated = environment
        let stamp = "@\(baseTime + minute * 60) +0000"
        dated["GIT_AUTHOR_DATE"] = stamp
        dated["GIT_COMMITTER_DATE"] = stamp
        return GitRunner(gitPath: gitPath, environment: dated)
    }

    /// 日時を進めた操作の対象（コミットを作る操作の前に使う）。
    private func ops(in directory: String? = nil) -> HistoryOperations {
        HistoryOperations(root: directory ?? root, runner: datedRunner())
    }

    private func write(_ relativePath: String, _ text: String, in directory: String? = nil) throws {
        let url = URL(fileURLWithPath: directory ?? root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ relativePath: String) throws -> String {
        try String(contentsOfFile: root + "/" + relativePath, encoding: .utf8)
    }

    private func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: root + "/" + relativePath)
    }

    private func git(_ arguments: [String], in directory: String? = nil) async throws -> String {
        let result = try await datedRunner().run(arguments, in: directory ?? root)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func commitAll(_ message: String, in directory: String? = nil) async throws {
        _ = try await git(["add", "-A"], in: directory)
        _ = try await git(["commit", "-q", "-m", message], in: directory)
    }

    private func hash(_ ref: String) async throws -> String {
        try await git(["rev-parse", ref])
    }

    private func history(_ ref: String = "HEAD") async throws -> [Commit] {
        try await LogService(runner: runner).commits(root: root, query: LogQuery(scope: .ref(ref)))
    }

    private func subjects(_ ref: String = "HEAD") async throws -> [String] {
        try await history(ref).map(\.subject)
    }

    private func status() async throws -> StatusReport {
        let result = try await runner.run(["status", "--porcelain=v2", "-z"], in: root, readOnly: true)
        return try StatusParser.parse(result.stdout)
    }

    /// main と feature/cart-badge が同じファイルの同じ行を変えた状態を作る。
    private func makeDivergedBranches() async throws {
        try write("cart.txt", "base\n")
        try write("other.txt", "v1\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        try write("cart.txt", "feature\n")
        try await commitAll("feature: バッジ")
        _ = try await git(["checkout", "-q", "main"])
        try write("cart.txt", "main\n")
        try await commitAll("main: 文言")
    }

    // MARK: - 状態の検出

    func testStateIsNormalInFreshRepository() async throws {
        let state = try await sut.state()
        XCTAssertEqual(state, .normal)
    }

    func testBisectState() async throws {
        try write("a.txt", "1\n")
        try await commitAll("first")
        try write("a.txt", "2\n")
        try await commitAll("second")
        _ = try await git(["bisect", "start", "HEAD", "HEAD~1"])
        var state = try await sut.state()
        XCTAssertEqual(state, .bisecting)
        _ = try await git(["bisect", "reset"])
        state = try await sut.state()
        XCTAssertEqual(state, .normal)
    }

    func testStateInLinkedWorktreeUsesItsOwnGitDirectory() async throws {
        try await makeDivergedBranches()
        let other = base + "/sample-shop-worktree"
        _ = try await git(["worktree", "add", "-q", "-b", "hotfix/cart", other, "main~1"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: other + "/.git/MERGE_HEAD"))
        let worktreeOps = ops(in: other)
        try write("cart.txt", "hotfix\n", in: other)
        try await commitAll("hotfix", in: other)

        let result = try await worktreeOps.merge(ref: "main")
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        let worktreeState = try await worktreeOps.state()
        XCTAssertEqual(worktreeState, .merging)
        let mainState = try await sut.state()
        XCTAssertEqual(mainState, .normal, "別の作業ツリーのマージは、元の作業ツリーの状態に出ない")
        try await worktreeOps.mergeAbort()
        let after = try await worktreeOps.state()
        XCTAssertEqual(after, .normal)
    }

    // MARK: - Merge

    func testMergeConflictThenContinue() async throws {
        try await makeDivergedBranches()
        let result = try await ops().merge(ref: "feature/cart-badge")
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        var state = try await sut.state()
        XCTAssertEqual(state, .merging)

        // 解決しないまま続行しても、競合ありのまま。
        let early = try await ops().mergeContinue()
        XCTAssertEqual(early, .conflicted(["cart.txt"]))

        try write("cart.txt", "main + feature\n")
        _ = try await git(["add", "cart.txt"])
        let continued = try await ops().mergeContinue()
        XCTAssertEqual(continued, .completed)
        state = try await sut.state()
        XCTAssertEqual(state, .normal)
        let head = try await history().first
        XCTAssertEqual(head?.parents.count, 2)
        XCTAssertEqual(try read("cart.txt"), "main + feature\n")
    }

    func testMergeAbortRestoresHead() async throws {
        try await makeDivergedBranches()
        let before = try await hash("HEAD")
        let result = try await ops().merge(ref: "feature/cart-badge")
        guard case .conflicted = result else { return XCTFail("競合するはず: \(result)") }
        try await sut.mergeAbort()
        let after = try await hash("HEAD")
        XCTAssertEqual(after, before)
        XCTAssertEqual(try read("cart.txt"), "main\n")
        let state = try await sut.state()
        XCTAssertEqual(state, .normal)
    }

    func testMergeOptions() async throws {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        try write("badge.txt", "badge\n")
        try await commitAll("feature: バッジ")
        _ = try await git(["checkout", "-q", "main"])

        // 早送りできる状態で --no-ff とメッセージ指定。
        var result = try await ops().merge(
            ref: "feature/cart-badge", options: .init(fastForward: .never, message: "バッジを取り込む")
        )
        XCTAssertEqual(result, .completed)
        var head = try await history().first
        XCTAssertEqual(head?.parents.count, 2)
        XCTAssertEqual(head?.subject, "バッジを取り込む")

        // 分かれた状態で --ff-only は失敗する（競合ではないので例外）。
        _ = try await git(["reset", "-q", "--hard", "HEAD~1"])
        try write("main.txt", "main\n")
        try await commitAll("main: 別の変更")
        do {
            _ = try await ops().merge(ref: "feature/cart-badge", options: .init(fastForward: .only))
            XCTFail("早送りできないので失敗するはず")
        } catch let error as GitError {
            XCTAssertNotEqual(error.exitCode, 0)
        }

        // --no-commit はマージ中のまま止まる。
        result = try await ops().merge(ref: "feature/cart-badge", options: .init(noCommit: true))
        XCTAssertEqual(result, .paused(.merging))
        try await sut.mergeAbort()

        // --squash は索引に載せるだけで、マージ中にもならない。
        let before = try await hash("HEAD")
        result = try await ops().merge(ref: "feature/cart-badge", options: .init(squash: true))
        XCTAssertEqual(result, .completed)
        let after = try await hash("HEAD")
        XCTAssertEqual(after, before)
        let state = try await sut.state()
        XCTAssertEqual(state, .normal)
        let staged = try await status().entries.first { $0.path == "badge.txt" }
        XCTAssertEqual(staged?.xy, "A.")
        head = try await history().first
        XCTAssertEqual(head?.subject, "main: 別の変更")
    }

    // MARK: - Rebase

    func testRebaseConflictContinueAndAbort() async throws {
        try await makeDivergedBranches()
        _ = try await git(["checkout", "-q", "feature/cart-badge"])
        let original = try await hash("HEAD")

        var result = try await ops().rebase(upstream: "main")
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        var state = try await sut.state()
        // 通常のリベースも git は対話式の目印を付ける（RebaseProgress.isInteractive の説明を参照）。
        XCTAssertEqual(state, .rebasing(RebaseProgress(isInteractive: true, current: 1, total: 1)))

        try await sut.rebaseAbort()
        state = try await sut.state()
        XCTAssertEqual(state, .normal)
        let afterAbort = try await hash("HEAD")
        XCTAssertEqual(afterAbort, original)

        result = try await ops().rebase(upstream: "main")
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        try write("cart.txt", "resolved\n")
        _ = try await git(["add", "cart.txt"])
        result = try await ops().rebaseContinue()
        XCTAssertEqual(result, .completed)
        let log = try await subjects()
        XCTAssertEqual(log, ["feature: バッジ", "main: 文言", "base"])
        state = try await sut.state()
        XCTAssertEqual(state, .normal)
    }

    func testRebaseSkip() async throws {
        try await makeDivergedBranches()
        _ = try await git(["checkout", "-q", "feature/cart-badge"])
        let result = try await ops().rebase(upstream: "main")
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        let skipped = try await ops().rebaseSkip()
        XCTAssertEqual(skipped, .completed)
        let log = try await subjects()
        XCTAssertEqual(log, ["main: 文言", "base"])
    }

    func testRebaseOnto() async throws {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/cart"])
        try write("cart-a.txt", "a\n")
        try await commitAll("cart: a")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        try write("badge.txt", "badge\n")
        try await commitAll("badge")
        _ = try await git(["checkout", "-q", "main"])
        try write("main.txt", "main\n")
        try await commitAll("main: 別の変更")
        _ = try await git(["checkout", "-q", "feature/cart-badge"])

        // feature/cart より後のコミット（badge）だけを main の上へ。
        let result = try await ops().rebase(onto: "main", upstream: "feature/cart")
        XCTAssertEqual(result, .completed)
        let log = try await subjects()
        XCTAssertEqual(log, ["badge", "main: 別の変更", "base"])
    }

    func testRebaseAutosquash() async throws {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        try write("badge.txt", "v1\n")
        try await commitAll("バッジを追加")
        try write("label.txt", "label\n")
        try await commitAll("ラベルを追加")
        try write("badge.txt", "v2\n")
        try await commitAll("fixup! バッジを追加")

        let result = try await ops().rebase(upstream: "main", options: .init(autosquash: true))
        XCTAssertEqual(result, .completed)
        let log = try await subjects()
        XCTAssertEqual(log, ["ラベルを追加", "バッジを追加", "base"])
        XCTAssertEqual(try read("badge.txt"), "v2\n")
    }

    /// 画面の autosquash（`RebaseEditor.autosquashed` で作った指示）が、git の `--autosquash` と同じ履歴になる。
    func testAutosquashedPlanMatchesGitAutosquash() async throws {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        try write("badge.txt", "v1\n")
        try await commitAll("バッジを追加")
        try write("label.txt", "label\n")
        try await commitAll("ラベルを追加")
        try write("badge.txt", "v2\n")
        try await commitAll("fixup! バッジを追加")
        try write("label.txt", "label 2\n")
        try await commitAll("squash! ラベル")
        try write("badge.txt", "v3\n")
        try await commitAll("fixup! fixup! バッジを追加")
        _ = try await git(["branch", "-q", "compare/git-autosquash"])

        let rows = RebaseEditor.rows(newestFirst: try await history("main..HEAD"))
        let plan = RebaseEditor.plan(RebaseEditor.autosquashed(rows), upstream: "main")
        let planned = try await ops().rebase(plan: plan)
        XCTAssertEqual(planned, .completed)
        let ours = try await git(["log", "--format=%B%x00", "main..HEAD"])
        let oursTree = try await hash("HEAD^{tree}")

        _ = try await git(["checkout", "-q", "compare/git-autosquash"])
        let byGit = try await ops().rebase(upstream: "main", options: .init(autosquash: true))
        XCTAssertEqual(byGit, .completed)
        let theirs = try await git(["log", "--format=%B%x00", "main..HEAD"])
        XCTAssertEqual(ours, theirs, "メッセージと並びが git の --autosquash と違う")
        let theirsTree = try await hash("HEAD^{tree}")
        XCTAssertEqual(oursTree, theirsTree)
        let log = try await subjects("main..HEAD")
        XCTAssertEqual(log, ["ラベルを追加", "バッジを追加"])
    }

    func testIsAncestor() async throws {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        let first = try await hash("HEAD")
        try write("cart.txt", "next\n")
        try await commitAll("next")
        let isAncestor = try await sut.isAncestor(first, of: "HEAD")
        XCTAssertTrue(isAncestor)
        let reversed = try await sut.isAncestor("HEAD", of: first)
        XCTAssertFalse(reversed)
        let same = try await sut.isAncestor("HEAD", of: "HEAD")
        XCTAssertTrue(same, "同じコミットは祖先に含める")
        do {
            _ = try await sut.isAncestor("no-such-branch", of: "HEAD")
            XCTFail("解決できない名前は失敗にすること")
        } catch is GitError {}
    }

    func testDetectFromRootMatchesStateInLinkedWorktree() async throws {
        try await makeDivergedBranches()
        let other = base + "/sample-shop-worktree"
        _ = try await git(["worktree", "add", "-q", "-b", "hotfix/cart", other, "main~1"])
        try write("cart.txt", "hotfix\n", in: other)
        try await commitAll("hotfix", in: other)
        let worktreeOps = ops(in: other)
        _ = try await worktreeOps.merge(ref: "main")
        XCTAssertEqual(RepositoryState.detect(root: other), .merging)
        XCTAssertEqual(RepositoryState.detect(root: root), .normal)
        try await worktreeOps.mergeAbort()
        XCTAssertEqual(RepositoryState.detect(root: other), .normal)
    }

    func testRebaseMergesKeepsMergeCommit() async throws {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        try write("badge.txt", "badge\n")
        try await commitAll("badge")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-label"])
        try write("label.txt", "label\n")
        try await commitAll("label")
        _ = try await git(["checkout", "-q", "feature/cart-badge"])
        try write("icon.txt", "icon\n")
        try await commitAll("icon")
        _ = try await git(["merge", "-q", "--no-ff", "-m", "ラベルを取り込む", "feature/cart-label"])
        _ = try await git(["checkout", "-q", "main"])
        try write("main.txt", "main\n")
        try await commitAll("main: 別の変更")
        _ = try await git(["checkout", "-q", "feature/cart-badge"])

        let result = try await ops().rebase(upstream: "main", options: .init(rebaseMerges: true))
        XCTAssertEqual(result, .completed)
        let commits = try await history()
        XCTAssertEqual(commits.first?.subject, "ラベルを取り込む")
        XCTAssertEqual(commits.first?.parents.count, 2, "マージが保たれる")
        let mainHash = try await hash("main")
        let base = try await sut.mergeBase("HEAD", "main")
        XCTAssertEqual(base, mainHash)
    }

    /// base の上に c1〜c5 を積んだ feature/cart-badge を作り、各コミットのハッシュを返す。
    private func makeFiveCommits() async throws -> [String] {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        var hashes: [String] = []
        for number in 1...5 {
            try write("c\(number).txt", "\(number)\n")
            try await commitAll("c\(number)")
            hashes.append(try await hash("HEAD"))
        }
        return hashes
    }

    func testInteractiveRebasePlan() async throws {
        let c = try await makeFiveCommits()
        let plan = RebasePlan(upstream: "main", steps: [
            RebaseStep(commit: c[3], action: .pick),
            RebaseStep(commit: c[0], action: .reword(message: "改名した件名\n\n本文の 1 行目\n# 記号で始まる行も残る\n")),
            RebaseStep(commit: c[1], action: .squash),
            RebaseStep(commit: c[4], action: .fixup),
            RebaseStep(commit: c[2], action: .drop),
        ])
        let result = try await ops().rebase(plan: plan)
        XCTAssertEqual(result, .completed)

        let commits = try await history()
        XCTAssertEqual(commits.map(\.subject), ["改名した件名", "c4", "base"])
        let body = commits[0].body
        XCTAssertTrue(body.hasPrefix("本文の 1 行目"), body)
        XCTAssertTrue(body.contains("c2"), "squash はメッセージをつなげる: \(body)")
        XCTAssertFalse(body.contains("c5"), "fixup はメッセージを残さない: \(body)")
        XCTAssertTrue(exists("c1.txt") && exists("c2.txt") && exists("c4.txt") && exists("c5.txt"))
        XCTAssertFalse(exists("c3.txt"), "drop したコミットの変更は無い")
        let state = try await sut.state()
        XCTAssertEqual(state, .normal)
        let workDirectory = try await sut.rebaseWorkDirectory()
        XCTAssertFalse(FileManager.default.fileExists(atPath: workDirectory), "用意したファイルは片付ける")
    }

    // MARK: - 上に積んだブランチ（--update-refs。Issue #85）

    /// `--update-refs` の無い git（2.38 より前）では、この組のテストを飛ばす。
    private func requireUpdateRefs() async throws {
        let version = try await GitConfigService(runner: runner).gitVersion(in: root)
        guard version.supports(.rebaseUpdateRefs) else {
            throw XCTSkip("git \(version) には rebase --update-refs が無い")
        }
    }

    /// main（base、main の変更）と、base から積んだ c1・c2（feature/payment）・c3・c4（feature/payment-ui。現在のブランチ）を作る。
    /// - Returns: c1〜c4 のハッシュ。
    private func makeStackedBranches() async throws -> [String] {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/payment"])
        var hashes: [String] = []
        for number in 1...4 {
            if number == 3 { _ = try await git(["checkout", "-q", "-b", "feature/payment-ui"]) }
            try write("c\(number).txt", "\(number)\n")
            try await commitAll("c\(number)")
            hashes.append(try await hash("HEAD"))
        }
        _ = try await git(["checkout", "-q", "main"])
        try write("main.txt", "main\n")
        try await commitAll("main: 文言")
        _ = try await git(["checkout", "-q", "feature/payment-ui"])
        return hashes
    }

    func testStackedBranchesListsOnlyBranchesGitWouldMove() async throws {
        let c = try await makeStackedBranches()
        // 範囲の外（main）、現在のブランチ、別のワークツリーで開いているブランチは動かない。
        _ = try await git(["branch", "feature/payment-copy", c[1]])
        _ = try await git(["branch", "feature/first-step", c[0]])
        _ = try await git(["branch", "feature/open-elsewhere", c[2]])
        _ = try await git(["worktree", "add", "-q", base + "/sample-shop-worktree", "feature/open-elsewhere"])

        let stacked = try await sut.stackedBranches(upstream: "main")
        XCTAssertEqual(stacked, [
            StackedBranch(name: "feature/first-step", commit: c[0]),
            StackedBranch(name: "feature/payment", commit: c[1]),
            StackedBranch(name: "feature/payment-copy", commit: c[1]),
        ])
        XCTAssertEqual(stacked.first?.refName, "refs/heads/feature/first-step")
        let none = try await sut.stackedBranches(upstream: "HEAD")
        XCTAssertEqual(none, [], "載せ替えるコミットが無ければ空")
    }

    func testRebaseUpdateRefsMovesStackedBranch() async throws {
        try await requireUpdateRefs()
        let c = try await makeStackedBranches()
        let result = try await ops().rebase(upstream: "main", options: .init(updateRefs: true))
        XCTAssertEqual(result, .completed)

        let mainHash = try await hash("main")
        let payment = try await hash("feature/payment")
        XCTAssertNotEqual(payment, c[1], "積んだブランチも動く")
        let head2 = try await hash("HEAD~2")
        XCTAssertEqual(payment, head2, "載せ替えた後の c2 を指す")
        let base = try await sut.mergeBase("feature/payment", "main")
        XCTAssertEqual(base, mainHash, "積んだブランチも main の上に載る")
        let paymentSubjects = try await subjects("feature/payment")
        XCTAssertEqual(paymentSubjects, ["c2", "c1", "main: 文言", "base"])
        let headSubjects = try await subjects()
        XCTAssertEqual(headSubjects, ["c4", "c3", "c2", "c1", "main: 文言", "base"])
    }

    func testRebaseNoUpdateRefsLeavesStackedBranchEvenWhenConfigured() async throws {
        try await requireUpdateRefs()
        let c = try await makeStackedBranches()
        _ = try await git(["config", "rebase.updateRefs", "true"])
        let configured = try await sut.rebaseUpdateRefsConfigured()
        XCTAssertTrue(configured)

        let result = try await ops().rebase(upstream: "main", options: .init(updateRefs: false))
        XCTAssertEqual(result, .completed)
        let payment = try await hash("feature/payment")
        XCTAssertEqual(payment, c[1], "--no-update-refs は設定より優先され、積んだブランチは元のコミットのまま")
    }

    func testRebaseUpdateRefsConfiguredIsFalseWithoutSetting() async throws {
        try await makeDivergedBranches()
        let configured = try await sut.rebaseUpdateRefsConfigured()
        XCTAssertFalse(configured)
    }

    /// 競合で止まっている間は積んだブランチは動かず、続行して終わったときに動く。
    func testRebaseUpdateRefsMovesBranchAfterConflictIsResolved() async throws {
        try await requireUpdateRefs()
        let c = try await makeStackedBranches()
        // 現在のブランチの先頭が、main と同じファイルの同じ行を変えるようにする。
        try write("main.txt", "feature\n")
        try await commitAll("c5: main.txt")

        var result = try await ops().rebase(upstream: "main", options: .init(updateRefs: true))
        XCTAssertEqual(result, .conflicted(["main.txt"]))
        var payment = try await hash("feature/payment")
        XCTAssertEqual(payment, c[1], "止まっている間は動かない")

        try write("main.txt", "resolved\n")
        _ = try await git(["add", "main.txt"])
        result = try await ops().rebaseContinue()
        XCTAssertEqual(result, .completed)
        payment = try await hash("feature/payment")
        let head3 = try await hash("HEAD~3")
        XCTAssertEqual(payment, head3)
    }

    /// 中止すると、積んだブランチも元のまま。
    func testRebaseUpdateRefsAbortLeavesStackedBranch() async throws {
        try await requireUpdateRefs()
        let c = try await makeStackedBranches()
        try write("main.txt", "feature\n")
        try await commitAll("c5: main.txt")
        let result = try await ops().rebase(upstream: "main", options: .init(updateRefs: true))
        XCTAssertEqual(result, .conflicted(["main.txt"]))
        try await sut.rebaseAbort()
        let payment = try await hash("feature/payment")
        XCTAssertEqual(payment, c[1])
    }

    /// 対話式の指示（Reword・Fixup）でも、積んだブランチが「まとめた後のコミット」を指す。
    func testInteractiveRebasePlanUpdateRefsMovesStackedBranch() async throws {
        try await requireUpdateRefs()
        let c = try await makeStackedBranches()
        let plan = RebasePlan(upstream: "main", steps: [
            RebaseStep(commit: c[0], action: .pick),
            RebaseStep(commit: c[1], action: .reword(message: "c2 の新しい件名")),
            RebaseStep(commit: c[2], action: .fixup),
            RebaseStep(commit: c[3], action: .pick),
        ], updateRefs: true)
        let result = try await ops().rebase(plan: plan)
        XCTAssertEqual(result, .completed)

        let headSubjects = try await subjects()
        XCTAssertEqual(headSubjects, ["c4", "c2 の新しい件名", "c1", "main: 文言", "base"])
        let payment = try await hash("feature/payment")
        let head1 = try await hash("HEAD~1")
        XCTAssertEqual(payment, head1, "Reword と Fixup を終えた後のコミットを指す")
        XCTAssertNotEqual(payment, c[1])
        let state = try await sut.state()
        XCTAssertEqual(state, .normal)
    }

    /// 対話式の指示で `updateRefs` を false にすると、設定が真でも積んだブランチは動かない。
    func testInteractiveRebasePlanWithoutUpdateRefsLeavesStackedBranch() async throws {
        try await requireUpdateRefs()
        let c = try await makeStackedBranches()
        _ = try await git(["config", "rebase.updateRefs", "true"])
        let plan = RebasePlan(upstream: "main", steps: [
            RebaseStep(commit: c[1], action: .pick),
            RebaseStep(commit: c[0], action: .pick),
            RebaseStep(commit: c[2], action: .pick),
            RebaseStep(commit: c[3], action: .pick),
        ], updateRefs: false)
        let result = try await ops().rebase(plan: plan)
        XCTAssertEqual(result, .completed)
        let payment = try await hash("feature/payment")
        XCTAssertEqual(payment, c[1])
    }

    func testInteractiveRebaseEditStopsAndContinues() async throws {
        let c = try await makeFiveCommits()
        let plan = RebasePlan(upstream: "feature/cart-badge~3", steps: [
            RebaseStep(commit: c[2], action: .pick),
            RebaseStep(commit: c[3], action: .edit),
            RebaseStep(commit: c[4], action: .reword(message: "c5 の新しい件名")),
        ])
        var result = try await ops().rebase(plan: plan)
        XCTAssertEqual(result, .paused(.rebasing(RebaseProgress(isInteractive: true, current: 2, total: 4))))
        let stoppedAt = try await subjects()
        XCTAssertEqual(stoppedAt.first, "c4")

        // 止まっている間に手を加えてから続ける。
        try write("c4.txt", "edited\n")
        _ = try await git(["commit", "-q", "--amend", "-a", "--no-edit"])
        result = try await ops().rebaseContinue()
        XCTAssertEqual(result, .completed)
        let log = try await subjects()
        XCTAssertEqual(log, ["c5 の新しい件名", "c4", "c3", "c2", "c1", "base"])
        XCTAssertEqual(try read("c4.txt"), "edited\n")
    }

    func testInteractiveRebaseRewordAfterConflict() async throws {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        try write("cart.txt", "feature\n")
        try await commitAll("feature: 文言")
        let picked = try await hash("HEAD")
        _ = try await git(["checkout", "-q", "main"])
        try write("cart.txt", "main\n")
        try await commitAll("main: 文言")
        _ = try await git(["checkout", "-q", "feature/cart-badge"])

        let plan = RebasePlan(upstream: "main", steps: [RebaseStep(commit: picked, action: .reword(message: "解決後の件名"))])
        let result = try await ops().rebase(plan: plan)
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        try write("cart.txt", "resolved\n")
        _ = try await git(["add", "cart.txt"])
        let continued = try await ops().rebaseContinue()
        XCTAssertEqual(continued, .completed, "止まった後もメッセージのファイルが残っていて、reword が効く")
        let log = try await subjects()
        XCTAssertEqual(log, ["解決後の件名", "main: 文言", "base"])
    }

    func testInvalidRebasePlanIsRejectedBeforeRunning() async throws {
        let c = try await makeFiveCommits()
        let before = try await hash("HEAD")
        let missing = RebasePlan(upstream: "main", steps: c.prefix(4).map { RebaseStep(commit: $0, action: .pick) })
        do {
            _ = try await ops().rebase(plan: missing)
            XCTFail("足りないコミットがあるので失敗するはず")
        } catch let error as HistoryError {
            guard case .invalidRebasePlan = error else { return XCTFail("\(error)") }
        }
        let squashFirst = RebasePlan(upstream: "main", steps: c.map { RebaseStep(commit: $0, action: $0 == c[0] ? .squash : .pick) })
        do {
            _ = try await ops().rebase(plan: squashFirst)
            XCTFail("最初が squash なので失敗するはず")
        } catch let error as HistoryError {
            guard case .invalidRebasePlan = error else { return XCTFail("\(error)") }
        }
        let after = try await hash("HEAD")
        XCTAssertEqual(after, before)
        let state = try await sut.state()
        XCTAssertEqual(state, .normal)
    }

    // MARK: - Cherry-pick / Revert

    func testCherryPickSeveralCommitsWithOrigin() async throws {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        try write("badge.txt", "badge\n")
        try await commitAll("badge")
        let first = try await hash("HEAD")
        try write("label.txt", "label\n")
        try await commitAll("label")
        let second = try await hash("HEAD")
        _ = try await git(["checkout", "-q", "main"])

        let result = try await ops().cherryPick([first, second], options: .init(recordOrigin: true))
        XCTAssertEqual(result, .completed)
        let commits = try await history()
        XCTAssertEqual(commits.map(\.subject), ["label", "badge", "base"])
        XCTAssertTrue(commits[0].body.contains(second), commits[0].body)
        XCTAssertTrue(commits[1].body.contains(first), commits[1].body)
    }

    func testCherryPickConflictContinueSkipAbort() async throws {
        try await makeDivergedBranches()
        let feature = try await hash("feature/cart-badge")
        let before = try await hash("HEAD")

        var result = try await ops().cherryPick([feature])
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        var state = try await sut.state()
        XCTAssertEqual(state, .cherryPicking)
        try await sut.cherryPickAbort()
        var head = try await hash("HEAD")
        XCTAssertEqual(head, before)

        result = try await ops().cherryPick([feature])
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        result = try await ops().cherryPickSkip()
        XCTAssertEqual(result, .completed)
        head = try await hash("HEAD")
        XCTAssertEqual(head, before)

        result = try await ops().cherryPick([feature])
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        try write("cart.txt", "resolved\n")
        _ = try await git(["add", "cart.txt"])
        result = try await ops().cherryPickContinue()
        XCTAssertEqual(result, .completed)
        let log = try await subjects()
        XCTAssertEqual(log.first, "feature: バッジ")
        state = try await sut.state()
        XCTAssertEqual(state, .normal)
    }

    func testCherryPickAndRevertMergeCommitWithMainline() async throws {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        try write("badge.txt", "badge\n")
        try await commitAll("badge")
        _ = try await git(["checkout", "-q", "-b", "release/sample-shop", "main"])
        try write("release.txt", "release\n")
        try await commitAll("release")
        _ = try await git(["merge", "-q", "--no-ff", "-m", "バッジを取り込む", "feature/cart-badge"])
        let mergeCommit = try await hash("HEAD")
        _ = try await git(["checkout", "-q", "main"])

        // 親を指定しないマージコミットは取り込めない（競合ではないので例外）。
        do {
            _ = try await ops().cherryPick([mergeCommit])
            XCTFail("親の指定が要るはず")
        } catch is GitError {}
        let afterFailure = try await sut.state()
        XCTAssertEqual(afterFailure, .normal)

        let picked = try await ops().cherryPick([mergeCommit], options: .init(mainline: 1))
        XCTAssertEqual(picked, .completed)
        XCTAssertTrue(exists("badge.txt"))
        XCTAssertFalse(exists("release.txt"), "1 番目の親との差（バッジの変更）だけが入る")

        _ = try await git(["checkout", "-q", "release/sample-shop"])
        let reverted = try await ops().revert([mergeCommit], options: .init(mainline: 1))
        XCTAssertEqual(reverted, .completed)
        XCTAssertFalse(exists("badge.txt"))
        XCTAssertTrue(exists("release.txt"))
    }

    func testRevertAndRevertConflict() async throws {
        try write("cart.txt", "v1\n")
        try await commitAll("v1")
        try write("cart.txt", "v2\n")
        try await commitAll("v2")
        let v2 = try await hash("HEAD")
        try write("cart.txt", "v3\n")
        try await commitAll("v3")

        // v2 を打ち消すと、v3 と同じ行がぶつかる。
        var result = try await ops().revert([v2])
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        var state = try await sut.state()
        XCTAssertEqual(state, .reverting)
        try await sut.revertAbort()
        state = try await sut.state()
        XCTAssertEqual(state, .normal)
        XCTAssertEqual(try read("cart.txt"), "v3\n")

        result = try await ops().revert([v2])
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        try write("cart.txt", "v1 と v3\n")
        _ = try await git(["add", "cart.txt"])
        result = try await ops().revertContinue()
        XCTAssertEqual(result, .completed)
        let commits = try await history()
        XCTAssertEqual(commits.count, 4)

        // 競合しない打ち消し。
        let head = try await hash("HEAD")
        result = try await ops().revert([head])
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(try read("cart.txt"), "v3\n")

        // 競合した打ち消しを飛ばす。
        result = try await ops().revert([v2])
        XCTAssertEqual(result, .conflicted(["cart.txt"]))
        result = try await ops().revertSkip()
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(try read("cart.txt"), "v3\n")
    }

    // MARK: - Reset

    func testResetModes() async throws {
        try write("cart.txt", "v1\n")
        try await commitAll("v1")
        let v1 = try await hash("HEAD")
        try write("cart.txt", "v2\n")
        try await commitAll("v2")
        let v2 = try await hash("HEAD")

        try await sut.reset(to: v1, mode: .soft)
        var head = try await hash("HEAD")
        XCTAssertEqual(head, v1)
        var entry = try await status().entries.first { $0.path == "cart.txt" }
        XCTAssertEqual(entry?.xy, "M.", "soft は変更がステージ済みで残る")

        try await sut.reset(to: v2, mode: .soft)
        try await sut.reset(to: "HEAD~1", mode: .mixed)
        head = try await hash("HEAD")
        XCTAssertEqual(head, v1)
        entry = try await status().entries.first { $0.path == "cart.txt" }
        XCTAssertEqual(entry?.xy, ".M", "mixed は変更が未ステージで残る")
        XCTAssertEqual(try read("cart.txt"), "v2\n")

        try await sut.reset(to: v1, mode: .hard)
        let entries = try await status().entries
        XCTAssertTrue(entries.isEmpty, "hard は作業ツリーまで戻す")
        XCTAssertEqual(try read("cart.txt"), "v1\n")
    }

    /// Keep は、まだコミットしていない変更を残して先端を動かす。その変更が戻す先との差と重なるときは、何も変えずに止まり、
    /// 重なったファイルを `HistoryError.resetKeepBlocked` で知らせる。
    func testResetKeepKeepsLocalChangesAndStopsOnOverlap() async throws {
        try write("cart.txt", "v1\n")
        try write("payment.txt", "p1\n")
        try await commitAll("v1")
        let v1 = try await hash("HEAD")
        try write("cart.txt", "v2\n")
        try await commitAll("v2")
        let v2 = try await hash("HEAD")

        // 重なる: cart.txt は v1 と v2 で違い、手元でも変えている。
        try write("cart.txt", "手元の変更\n")
        let error = await expectError { try await self.sut.reset(to: v1, mode: .keep) }
        guard case .resetKeepBlocked(let paths, let underlying)? = error as? HistoryError else {
            return XCTFail("resetKeepBlocked になっていない: \(String(describing: error))")
        }
        XCTAssertEqual(paths, ["cart.txt"])
        XCTAssertNotEqual(underlying.exitCode, 0)
        var head = try await hash("HEAD")
        XCTAssertEqual(head, v2, "止まったら先端は動かない")
        XCTAssertEqual(try read("cart.txt"), "手元の変更\n", "止まったら手元の変更はそのまま")
        let message = HistoryDisplay.message(for: .resetKeepBlocked(paths: paths, underlying: underlying))
        XCTAssertTrue(message.contains("cart.txt") && message.contains("何も変わっていません"), message)

        // 重ならない: 手元の変更は payment.txt だけ（v1 と v2 で同じ）。未追跡のファイルも残る。
        // cart.txt は中身を先端と同じに戻すが、時刻は索引の記録とずらす（保存し直しただけのファイルで Keep が止まらないこと）。
        try write("cart.txt", "v2\n")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: 120)],
            ofItemAtPath: URL(fileURLWithPath: root).appendingPathComponent("cart.txt").path
        )
        try write("payment.txt", "手元の変更\n")
        try write("memo.txt", "未追跡\n")
        try await sut.reset(to: v1, mode: .keep)
        head = try await hash("HEAD")
        XCTAssertEqual(head, v1)
        XCTAssertEqual(try read("cart.txt"), "v1\n", "戻す先との差のあるファイルは書き換わる")
        XCTAssertEqual(try read("payment.txt"), "手元の変更\n", "手元の変更は残る")
        XCTAssertEqual(try read("memo.txt"), "未追跡\n")
        let codes = Dictionary(uniqueKeysWithValues: try await status().entries.map { ($0.path, $0.xy) })
        XCTAssertEqual(codes, ["payment.txt": ".M", "memo.txt": "??"])
        XCTAssertEqual(HistoryDisplay.resetTitle(.keep), "Keep")
        XCTAssertFalse(HistoryDisplay.resetExplanation(.keep).contains("取り消せません"))
    }

    // MARK: - Reflog

    func testReflog() async throws {
        try write("cart.txt", "v1\n")
        try await commitAll("v1")
        let v1 = try await hash("HEAD")
        try write("cart.txt", "v2\n")
        try await commitAll("v2")
        let v2 = try await hash("HEAD")
        try await ops().reset(to: v1, mode: .hard)
        let resetMinute = minute

        let entries = try await sut.reflog(ref: "HEAD", limit: 2)
        XCTAssertEqual(entries.map(\.selector), ["HEAD@{0}", "HEAD@{1}"])
        XCTAssertEqual(entries.map(\.hash), [v1, v2])
        XCTAssertTrue(entries[0].message.hasPrefix("reset:"), entries[0].message)
        XCTAssertTrue(entries[1].message.hasPrefix("commit:"), entries[1].message)
        XCTAssertEqual(entries[0].date, Date(timeIntervalSince1970: TimeInterval(baseTime + resetMinute * 60)))

        let all = try await sut.reflog(ref: "main")
        XCTAssertEqual(all.map(\.selector), ["main@{0}", "main@{1}", "main@{2}"])
        XCTAssertEqual(all.map(\.hash), [v1, v2, v1])
    }

    // MARK: - タグ

    func testTagsLocalAndRemote() async throws {
        let remote = base + "/sample-shop.git"
        _ = try await git(["init", "-q", "--bare", remote], in: base)
        try write("cart.txt", "v1\n")
        try await commitAll("v1")
        let v1 = try await hash("HEAD")
        try write("cart.txt", "v2\n")
        try await commitAll("v2")
        let v2 = try await hash("HEAD")

        try await sut.createTag(name: "v0.1.0", target: v1, kind: .lightweight)
        let tagOps = ops()
        let tagMinute = minute
        try await tagOps.createTag(name: "v0.2.0", kind: .annotated(message: "2 番目の公開\n\n本文の行"))
        let tags = try await sut.tags()
        XCTAssertEqual(tags.count, 2)
        XCTAssertEqual(tags[0], HistoryOperations.Tag(name: "v0.1.0", targetHash: v1, isAnnotated: false))
        XCTAssertEqual(tags[1].name, "v0.2.0")
        XCTAssertEqual(tags[1].targetHash, v2)
        XCTAssertTrue(tags[1].isAnnotated)
        XCTAssertEqual(tags[1].message, "2 番目の公開\n\n本文の行")
        XCTAssertEqual(tags[1].taggerName, "Test User")
        XCTAssertEqual(tags[1].taggerEmail, "test@example.invalid")
        XCTAssertEqual(tags[1].date, Date(timeIntervalSince1970: TimeInterval(baseTime + tagMinute * 60)))

        try await sut.addRemote(name: "origin", url: remote)
        try await sut.pushTag(name: "v0.2.0", remote: "origin")
        var remoteTags = try await git(["tag", "--list"], in: remote)
        XCTAssertEqual(remoteTags, "v0.2.0")
        try await sut.deleteRemoteTag(name: "v0.2.0", remote: "origin")
        remoteTags = try await git(["tag", "--list"], in: remote)
        XCTAssertEqual(remoteTags, "")

        try await sut.deleteTag(name: "v0.1.0")
        let remaining = try await sut.tags()
        XCTAssertEqual(remaining.map(\.name), ["v0.2.0"])
    }

    /// 署名の道具（gpg.program）が使えないとき、署名つきタグは git のエラーで失敗し、タグは作られない。
    func testSignedTagFailsWithGitErrorWhenSigningIsUnavailable() async throws {
        try write("cart.txt", "v1\n")
        try await commitAll("v1")
        var unsigned = environment
        unsigned["GIT_CONFIG_COUNT"] = "1"
        unsigned["GIT_CONFIG_KEY_0"] = "gpg.program"
        unsigned["GIT_CONFIG_VALUE_0"] = base + "/存在しない-gpg"
        let signing = HistoryOperations(root: root, runner: GitRunner(gitPath: gitPath, environment: unsigned))

        do {
            try await signing.createTag(name: "v1.0.0", kind: .signed(message: "公開", keyID: nil))
            XCTFail("署名できないのにタグが作られた")
        } catch let error as GitError {
            XCTAssertFalse(error.stderr.isEmpty, "git のエラーの文面が返る")
        }
        let tags = try await sut.tags()
        XCTAssertEqual(tags, [])
    }

    // MARK: - ブランチ

    func testBranchManagement() async throws {
        let remote = base + "/sample-shop.git"
        _ = try await git(["init", "-q", "--bare", remote], in: base)
        try write("cart.txt", "v1\n")
        try await commitAll("v1")
        _ = try await git(["branch", "feature/cart-badge"])
        _ = try await git(["checkout", "-q", "-b", "feature/unmerged"])
        try write("wip.txt", "wip\n")
        try await commitAll("wip")
        _ = try await git(["checkout", "-q", "main"])

        try await sut.renameBranch("feature/cart-badge", to: "feature/cart-label")
        var branches = try await LogService(runner: runner).branches(root: root)
        XCTAssertEqual(branches.local.map(\.name).sorted(), ["feature/cart-label", "feature/unmerged", "main"])

        // マージ済みでないブランチは force なしでは消せず、それを見分けられる。
        do {
            try await sut.deleteBranch("feature/unmerged")
            XCTFail("マージ済みでないので失敗するはず")
        } catch let error as HistoryError {
            guard case .branchNotFullyMerged(let name, let underlying) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(name, "feature/unmerged")
            XCTAssertNotEqual(underlying.exitCode, 0)
        }
        // 存在しないブランチは別の失敗。
        do {
            try await sut.deleteBranch("feature/missing")
            XCTFail("存在しないので失敗するはず")
        } catch is GitError {}
        try await sut.deleteBranch("feature/unmerged", force: true)
        try await sut.deleteBranch("feature/cart-label")
        branches = try await LogService(runner: runner).branches(root: root)
        XCTAssertEqual(branches.local.map(\.name), ["main"])

        // 上流の設定と解除、リモート側のブランチの削除。
        try await sut.addRemote(name: "origin", url: remote)
        _ = try await git(["push", "-q", "origin", "main", "main:feature/remote-only"])
        _ = try await git(["fetch", "-q", "origin"])
        try await sut.setUpstream(branch: "main", upstream: "origin/main")
        branches = try await LogService(runner: runner).branches(root: root)
        XCTAssertEqual(branches.local.first?.upstream, "origin/main")
        try await sut.unsetUpstream(branch: "main")
        branches = try await LogService(runner: runner).branches(root: root)
        XCTAssertNil(branches.local.first?.upstream)

        try await sut.deleteRemoteBranch("feature/remote-only", remote: "origin")
        let remoteBranches = try await git(["for-each-ref", "--format=%(refname)", "refs/heads"], in: remote)
        XCTAssertEqual(remoteBranches, "refs/heads/main")
    }

    func testDeleteBranchMergedIntoUpstreamButNotHead() async throws {
        // 上流に取り込まれていれば、HEAD に取り込まれていなくても force なしで消せる（git と同じ基準）。
        let remote = base + "/sample-shop.git"
        _ = try await git(["init", "-q", "--bare", remote], in: base)
        try write("cart.txt", "v1\n")
        try await commitAll("v1")
        try await sut.addRemote(name: "origin", url: remote)
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        try write("badge.txt", "badge\n")
        try await commitAll("badge")
        _ = try await git(["push", "-q", "-u", "origin", "feature/cart-badge"])
        _ = try await git(["checkout", "-q", "main"])
        try await sut.deleteBranch("feature/cart-badge")
    }

    func testDeleteBranchMergedIntoHeadButNotUpstreamIsNotFullyMerged() async throws {
        // 上流があれば、HEAD に取り込まれていても、上流に取り込まれていなければ「マージ済みでない」（git と同じ基準。Issue #107）。
        let remote = base + "/sample-shop.git"
        _ = try await git(["init", "-q", "--bare", remote], in: base)
        try write("cart.txt", "v1\n")
        try await commitAll("v1")
        try await sut.addRemote(name: "origin", url: remote)
        _ = try await git(["checkout", "-q", "-b", "feature/payment"])
        try write("payment.txt", "pay\n")
        try await commitAll("payment")
        _ = try await git(["push", "-q", "-u", "origin", "feature/payment"])
        try write("payment.txt", "pay 2\n")
        try await commitAll("payment 2")
        _ = try await git(["checkout", "-q", "main"])
        _ = try await git(["merge", "-q", "--ff-only", "feature/payment"])
        let tip = try await hash("feature/payment")

        do {
            try await sut.deleteBranch("feature/payment")
            XCTFail("上流に取り込まれていないので失敗するはず")
        } catch let error as HistoryError {
            guard case .branchNotFullyMerged(let name, let underlying) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(name, "feature/payment")
            XCTAssertNotEqual(underlying.exitCode, 0)
        }
        let kept = try await hash("refs/heads/feature/payment")
        XCTAssertEqual(kept, tip, "force なしでは消えないこと")

        try await sut.deleteBranch("feature/payment", force: true)
        let left = try await git(["for-each-ref", "--format=%(refname)", "refs/heads/feature"])
        XCTAssertEqual(left, "")
    }

    func testDeleteBranchWithGoneUpstreamComparesWithHead() async throws {
        // 上流の参照が消えていれば（fetch --prune のあとなど）、git と同じく HEAD と比べる。
        let remote = base + "/sample-shop.git"
        _ = try await git(["init", "-q", "--bare", remote], in: base)
        try write("cart.txt", "v1\n")
        try await commitAll("v1")
        try await sut.addRemote(name: "origin", url: remote)
        _ = try await git(["checkout", "-q", "-b", "feature/payment"])
        try write("payment.txt", "pay\n")
        try await commitAll("payment")
        _ = try await git(["push", "-q", "-u", "origin", "feature/payment"])
        _ = try await git(["checkout", "-q", "main"])
        _ = try await git(["update-ref", "-d", "refs/remotes/origin/feature/payment"])
        let upstream = try await git(["for-each-ref", "--format=%(upstream)", "refs/heads/feature/payment"])
        XCTAssertEqual(upstream, "refs/remotes/origin/feature/payment", "事前準備: 上流の設定は残っている")

        do {
            try await sut.deleteBranch("feature/payment")
            XCTFail("HEAD に取り込まれていないので失敗するはず")
        } catch let error as HistoryError {
            guard case .branchNotFullyMerged(let name, _) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(name, "feature/payment")
        }
    }

    // MARK: - リモート

    func testRemoteManagement() async throws {
        var remotes = try await sut.remotes()
        XCTAssertEqual(remotes, [])

        try await sut.addRemote(name: "origin", url: base + "/sample-shop.git")
        try await sut.addRemote(name: "mirror.backup", url: "https://git.example.invalid/sample-shop.git")
        remotes = try await sut.remotes()
        XCTAssertEqual(remotes, [
            .init(name: "origin", fetchURL: base + "/sample-shop.git", pushURL: base + "/sample-shop.git"),
            .init(
                name: "mirror.backup", fetchURL: "https://git.example.invalid/sample-shop.git",
                pushURL: "https://git.example.invalid/sample-shop.git"
            ),
        ])

        try await sut.setRemoteURL(name: "origin", url: "https://git.example.invalid/sample-shop-fetch.git")
        try await sut.setRemoteURL(name: "origin", url: "https://git.example.invalid/sample-shop-push.git", push: true)
        try await sut.renameRemote("mirror.backup", to: "backup")
        remotes = try await sut.remotes()
        XCTAssertEqual(remotes.map(\.name), ["origin", "backup"])
        XCTAssertEqual(remotes[0].fetchURL, "https://git.example.invalid/sample-shop-fetch.git")
        XCTAssertEqual(remotes[0].pushURL, "https://git.example.invalid/sample-shop-push.git")

        // 送信用の指定を消すと、送信にも取得用の URL を使う状態に戻る。
        try await sut.clearRemotePushURL(name: "origin")
        remotes = try await sut.remotes()
        XCTAssertEqual(remotes[0].pushURL, "https://git.example.invalid/sample-shop-fetch.git")
        try await sut.setRemoteURL(name: "origin", url: "https://git.example.invalid/sample-shop-moved.git")
        remotes = try await sut.remotes()
        XCTAssertEqual(remotes[0].pushURL, "https://git.example.invalid/sample-shop-moved.git", "取得用を変えたら送信用も付いてくること")

        try await sut.removeRemote("origin")
        remotes = try await sut.remotes()
        XCTAssertEqual(remotes.map(\.name), ["backup"])
    }

    // MARK: - 比較

    func testAheadBehindAndMergeBase() async throws {
        try write("cart.txt", "base\n")
        try await commitAll("base")
        let baseHash = try await hash("HEAD")
        _ = try await git(["checkout", "-q", "-b", "feature/cart-badge"])
        for number in 1...3 {
            try write("badge\(number).txt", "\(number)\n")
            try await commitAll("badge \(number)")
        }
        _ = try await git(["checkout", "-q", "main"])
        try write("main.txt", "main\n")
        try await commitAll("main")

        let counts = try await sut.aheadBehind("feature/cart-badge", "main")
        XCTAssertEqual(counts, .init(ahead: 3, behind: 1))
        let mergeBase = try await sut.mergeBase("feature/cart-badge", "main")
        XCTAssertEqual(mergeBase, baseHash)

        // 共通の祖先が無い履歴。
        _ = try await git(["checkout", "-q", "--orphan", "docs/site"])
        _ = try await git(["rm", "-q", "-rf", "."])
        try write("index.html", "site\n")
        try await commitAll("site")
        let none = try await sut.mergeBase("docs/site", "main")
        XCTAssertNil(none)
    }

    func testAheadBehindUpstream() async throws {
        // 上流との差は、上流の完全な名前を読んでから数える（Issue #107）。
        let remote = base + "/sample-shop.git"
        _ = try await git(["init", "-q", "--bare", remote], in: base)
        try write("cart.txt", "v1\n")
        try await commitAll("v1")
        try await sut.addRemote(name: "origin", url: remote)
        _ = try await git(["push", "-q", "-u", "origin", "main"])
        _ = try await git(["checkout", "-q", "-b", "feature/payment"])
        try write("payment.txt", "pay\n")
        try await commitAll("payment")
        _ = try await git(["push", "-q", "-u", "origin", "feature/payment"])
        _ = try await git(["reset", "-q", "--hard", "HEAD~1"])
        for number in 1...2 {
            try write("local\(number).txt", "\(number)\n")
            try await commitAll("local \(number)")
        }
        _ = try await git(["checkout", "-q", "main"])
        _ = try await git(["branch", "feature/no-upstream"])

        let counts = try await sut.aheadBehindUpstream(ofBranch: "feature/payment")
        XCTAssertEqual(counts, .init(ahead: 2, behind: 1))
        let even = try await sut.aheadBehindUpstream(ofBranch: "main")
        XCTAssertEqual(even, .init(ahead: 0, behind: 0))
        let none = try await sut.aheadBehindUpstream(ofBranch: "feature/no-upstream")
        XCTAssertNil(none, "上流が無ければ nil")
        let missing = try await sut.aheadBehindUpstream(ofBranch: "feature/missing")
        XCTAssertNil(missing, "ブランチが無ければ nil")

        // 上流の参照が消えていれば、git のエラーになる（一覧では行に印を付ける）。
        _ = try await git(["update-ref", "-d", "refs/remotes/origin/feature/payment"])
        do {
            _ = try await sut.aheadBehindUpstream(ofBranch: "feature/payment")
            XCTFail("上流の参照が無いので失敗するはず")
        } catch is GitError {}
    }
}
