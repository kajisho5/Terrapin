import Foundation
import XCTest
@testable import TerrapinCore

/// 合わせる前の試し合わせ（`git merge-tree --write-tree`）を、一時フォルダの本物のリポジトリで確かめるテスト。
/// 試し合わせの答えを、実際に Merge・Cherry-pick・Revert・Rebase した結果（競合するか・どのファイルか）と突き合わせる。
/// 手元（Linux）の git 2.43.0 で通ることを確かめた。名前はすべて架空。
final class MergePreviewIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var repo: RepositoryOperations!

    override func setUp() async throws {
        sandbox = try GitSandbox()
        repo = try await sandbox.makeRepository()
        let version = try await GitConfigService(runner: sandbox.runner).gitVersion(in: repo.root)
        guard version.supports(.mergeTreeMergeBase) else {
            throw XCTSkip("git \(version) には merge-tree --merge-base が無い")
        }
        try repo.write("README.md", "sample-shop\n")
        try repo.write("商品 一覧.txt", "りんご\nみかん\nぶどう\n")
        try repo.write("old name.txt", "line 1\nline 2\nline 3\nline 4\nline 5\n")
        try await commitAll("Initial")
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private var service: MergePreviewService { MergePreviewService(root: repo.root, runner: sandbox.runner) }

    @discardableResult
    private func commitAll(_ message: String) async throws -> String {
        try await repo.output(["add", "-A"])
        try await repo.output(["commit", "-q", "-m", message])
        return try await repo.output(["rev-parse", "HEAD"])
    }

    /// 実際の操作で競合したファイル（索引に競合の段があるもの）。
    private func unmergedPaths() async throws -> [String] {
        let result = try await sandbox.runner.run(["diff", "--name-only", "--diff-filter=U", "-z"], in: repo.root)
        return result.stdout.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }.sorted()
    }

    /// 実際に git を実行し、成功したら true、失敗（競合を含む）なら false。
    private func runReal(_ arguments: [String]) async -> Bool {
        do {
            try await sandbox.runner.run(arguments, in: repo.root)
            return true
        } catch {
            return false
        }
    }

    private func conflictPaths(_ preview: MergePreview, file: StaticString = #filePath, line: UInt = #line) -> [String]? {
        guard case .conflicts(let paths, _) = preview else { return nil }
        return paths.sorted()
    }

    /// 作業ツリー・索引・HEAD の写し（1 バイトでも変われば違う値になる）。
    private func snapshot() async throws -> [String] {
        let status = try await sandbox.runner.run(["status", "--porcelain=v1", "-z", "--untracked-files=all"], in: repo.root, readOnly: true)
        let index = try Data(contentsOf: URL(fileURLWithPath: repo.root + "/.git/index"))
        let head = try await repo.output(["rev-parse", "HEAD"])
        let symbolic = try await repo.output(["symbolic-ref", "HEAD"])
        let files = try FileManager.default.contentsOfDirectory(atPath: repo.root + "/.git").sorted()
            .filter { $0 != "objects" && $0 != "index" }
        return [
            status.stdout.base64EncodedString(), index.base64EncodedString(), head, symbolic,
            files.joined(separator: ","), try repo.read("商品 一覧.txt"), try repo.read("README.md"),
        ]
    }

    /// main と feature/payment を作る。`conflicting` のとき、両方で「商品 一覧.txt」の同じ行と、
    /// 名前を変えたファイルの同じ行を変える（feature/payment で「old name.txt」を「新しい 名前.txt」に変える）。
    private func makeBranches(conflicting: Bool) async throws {
        try await repo.output(["checkout", "-q", "-b", "feature/payment"])
        try repo.write("商品 一覧.txt", "りんご\nバナナ\nぶどう\n")
        try await repo.output(["mv", "old name.txt", "新しい 名前.txt"])
        try repo.write("新しい 名前.txt", "line 1\nline 2\nline three\nline 4\nline 5\n")
        try await commitAll("Change on payment")
        try await repo.output(["checkout", "-q", "main"])
        if conflicting {
            try repo.write("商品 一覧.txt", "りんご\nメロン\nぶどう\n")
            try repo.write("old name.txt", "line 1\nline 2\nline 3 (main)\nline 4\nline 5\n")
        } else {
            try repo.write("README.md", "sample-shop v2\n")
        }
        try await commitAll("Change on main")
    }

    // MARK: - Merge

    func testMergeWithoutConflictIsClean() async throws {
        try await makeBranches(conflicting: false)
        let preview = await service.merge("feature/payment")
        XCTAssertEqual(preview, .clean)
        let realMerged = await runReal(["merge", "--no-edit", "feature/payment"])
        XCTAssertTrue(realMerged, "実際のマージも競合しない")
    }

    /// 日本語と空白を含む名前、名前の変更を含む競合。名前は実際にマージしたときの競合のファイルと一致する
    /// （名前を変えたファイルは、変えた後の名前で出る）。
    func testMergeConflictListsSameFilesAsRealMerge() async throws {
        try await makeBranches(conflicting: true)
        let preview = await service.merge("feature/payment")
        guard case .conflicts(_, let commit) = preview else { return XCTFail("競合しそうと出ない: \(preview)") }
        XCTAssertNil(commit)
        XCTAssertEqual(conflictPaths(preview), ["商品 一覧.txt", "新しい 名前.txt"])

        let realMerged = await runReal(["merge", "--no-edit", "feature/payment"])
        XCTAssertFalse(realMerged, "実際のマージは競合する")
        let real = try await unmergedPaths()
        XCTAssertEqual(conflictPaths(preview), real)
        try await repo.output(["merge", "--abort"])
    }

    /// 片方でファイルを消し、もう片方で変えた（変更と削除の競合。中身に印の付かない競合も拾う）。
    func testMergeModifyDeleteConflict() async throws {
        try await repo.output(["checkout", "-q", "-b", "feature/payment"])
        try await repo.output(["rm", "-q", "README.md"])
        try await commitAll("Remove readme")
        try await repo.output(["checkout", "-q", "main"])
        try repo.write("README.md", "sample-shop changed\n")
        try await commitAll("Edit readme")

        let preview = await service.merge("feature/payment")
        XCTAssertEqual(conflictPaths(preview), ["README.md"])
        let realMerged = await runReal(["merge", "--no-edit", "feature/payment"])
        XCTAssertFalse(realMerged)
        let realConflicts = try await unmergedPaths()
        XCTAssertEqual(realConflicts, ["README.md"])
        try await repo.output(["merge", "--abort"])
    }

    /// 調べたあと、作業ツリー・索引・HEAD・`.git` 直下が 1 バイトも変わっていない（オブジェクトだけが増える）。
    func testPreviewDoesNotTouchWorkingTreeOrIndex() async throws {
        try await makeBranches(conflicting: true)
        // 未コミットの変更と、索引に載せた変更も置いておく（触られないことを確かめるため）。
        try repo.write("README.md", "sample-shop (editing)\n")
        try repo.write("メモ.txt", "未追跡\n")
        try await repo.output(["add", "README.md"])
        try repo.write("README.md", "sample-shop (editing more)\n")
        let objectsBefore = try await repo.output(["count-objects"])
        let before = try await snapshot()

        let payment = try await repo.output(["rev-parse", "feature/payment"])
        _ = await service.merge("feature/payment")
        _ = await service.cherryPick([payment])
        _ = await service.revert(["HEAD"])
        _ = await service.rebase(onto: "feature/payment", commits: ["HEAD"])

        let after = try await snapshot()
        XCTAssertEqual(after, before, "試し合わせで作業ツリー・索引・HEAD が変わった")
        let objectsAfter = try await repo.output(["count-objects"])
        // オブジェクトを書き込むこと（文書の事実）も記録しておく。
        XCTAssertNotEqual(objectsAfter, objectsBefore, "merge-tree はオブジェクトを書くはず")
    }

    // MARK: - Cherry-pick・Revert

    func testCherryPickPreviewMatchesRealCherryPick() async throws {
        try await makeBranches(conflicting: true)
        try await repo.output(["checkout", "-q", "feature/payment"])
        try repo.write("Receipt.swift", "struct Receipt {}\n")
        let receipt = try await commitAll("Add receipt")
        let change = try await repo.output(["rev-parse", "HEAD~1"])
        try await repo.output(["checkout", "-q", "main"])

        // 競合しない 1 つ。
        let receiptPreview = await service.cherryPick([receipt])
        XCTAssertEqual(receiptPreview, .clean)
        // 競合する 1 つ。
        let preview = await service.cherryPick([change])
        guard case .conflicts(_, let commit) = preview else { return XCTFail("競合しそうと出ない: \(preview)") }
        XCTAssertEqual(commit, change)

        let receiptPicked = await runReal(["cherry-pick", receipt])
        XCTAssertTrue(receiptPicked, "競合しないほうは実際にも通る")
        let changePicked = await runReal(["cherry-pick", change])
        XCTAssertFalse(changePicked, "競合するほうは実際にも競合する")
        let realConflicts = try await unmergedPaths()
        XCTAssertEqual(conflictPaths(preview), realConflicts)
        try await repo.output(["cherry-pick", "--abort"])
    }

    /// 複数を順に取り込むとき、2 つ目が 1 つ目の結果の上で競合することを当てる（1 つ目だけを見ると分からない）。
    func testCherryPickSequenceFindsConflictAgainstEarlierPick() async throws {
        try await repo.output(["checkout", "-q", "-b", "feature/payment"])
        try repo.write("README.md", "sample-shop A\n")
        let first = try await commitAll("A")
        try await repo.output(["checkout", "-q", "-b", "feature/other", "main"])
        try repo.write("README.md", "sample-shop B\n")
        let second = try await commitAll("B")
        try await repo.output(["checkout", "-q", "main"])

        let firstPreview = await service.cherryPick([first])
        XCTAssertEqual(firstPreview, .clean)
        let secondPreview = await service.cherryPick([second])
        XCTAssertEqual(secondPreview, .clean)
        let preview = await service.cherryPick([first, second])
        XCTAssertEqual(preview, .conflicts(paths: ["README.md"], commit: second))

        let realPicked = await runReal(["cherry-pick", first, second])
        XCTAssertFalse(realPicked)
        let stoppedAt = try await repo.output(["rev-parse", "CHERRY_PICK_HEAD"])
        XCTAssertEqual(stoppedAt, second)
        let realConflicts = try await unmergedPaths()
        XCTAssertEqual(realConflicts, ["README.md"])
        try await repo.output(["cherry-pick", "--abort"])
    }

    func testRevertPreviewMatchesRealRevert() async throws {
        try repo.write("商品 一覧.txt", "りんご\nバナナ\nぶどう\n")
        let banana = try await commitAll("Banana")
        try repo.write("README.md", "sample-shop v2\n")
        let readme = try await commitAll("Readme v2")
        try repo.write("商品 一覧.txt", "りんご\nバナナ（大）\nぶどう\n")
        try await commitAll("Bigger banana")

        // README の変更は後で触っていないので、打ち消しても競合しない。
        let readmePreview = await service.revert([readme])
        XCTAssertEqual(readmePreview, .clean)
        // バナナの行は後で変えたので、打ち消すと競合する。
        let preview = await service.revert([banana])
        XCTAssertEqual(preview, .conflicts(paths: ["商品 一覧.txt"], commit: banana))

        let bananaReverted = await runReal(["revert", "--no-edit", banana])
        XCTAssertFalse(bananaReverted)
        let realConflicts = try await unmergedPaths()
        XCTAssertEqual(realConflicts, ["商品 一覧.txt"])
        try await repo.output(["revert", "--abort"])
        let readmeReverted = await runReal(["revert", "--no-edit", readme])
        XCTAssertTrue(readmeReverted)
    }

    /// マージコミットは、基準にする親を指定したときだけ模す（指定が無ければ「分からない」）。
    func testMergeCommitNeedsMainline() async throws {
        try await makeBranches(conflicting: false)
        try await repo.output(["merge", "-q", "--no-ff", "--no-edit", "feature/payment"])
        let merge = try await repo.output(["rev-parse", "HEAD"])
        let withoutMainline = await service.revert([merge])
        XCTAssertEqual(withoutMainline, .unavailable(.unsupported))
        let withMainline = await service.revert([merge], mainline: 1)
        XCTAssertEqual(withMainline, .clean)
        let realReverted = await runReal(["revert", "--no-edit", "-m", "1", merge])
        XCTAssertTrue(realReverted)
    }

    // MARK: - Rebase

    /// 3 つのうち 2 つ目が載せ替え先と競合する。最初に競合するコミットとファイルが、実際の Rebase と一致する。
    func testRebaseReportsFirstConflictingCommit() async throws {
        try await repo.output(["checkout", "-q", "-b", "feature/payment"])
        try repo.write("Payment.swift", "struct Payment {}\n")
        let first = try await commitAll("Add payment")
        try repo.write("商品 一覧.txt", "りんご\nバナナ\nぶどう\n")
        let second = try await commitAll("Banana")
        try repo.write("README.md", "sample-shop payment\n")
        let third = try await commitAll("Readme")
        try await repo.output(["checkout", "-q", "main"])
        try repo.write("商品 一覧.txt", "りんご\nメロン\nぶどう\n")
        try repo.write("README.md", "sample-shop main\n")
        try await commitAll("Main changes")
        try await repo.output(["checkout", "-q", "feature/payment"])

        let preview = await service.rebase(onto: "main", commits: [first, second, third])
        XCTAssertEqual(preview, .conflicts(paths: ["商品 一覧.txt"], commit: second))

        let realRebased = await runReal(["rebase", "main"])
        XCTAssertFalse(realRebased)
        let stoppedAt = try await repo.output(["rev-parse", "REBASE_HEAD"])
        XCTAssertEqual(stoppedAt, second)
        let realConflicts = try await unmergedPaths()
        XCTAssertEqual(realConflicts, ["商品 一覧.txt"])
        try await repo.output(["rebase", "--abort"])
    }

    func testRebaseWithoutConflictIsClean() async throws {
        try await makeBranches(conflicting: false)
        try await repo.output(["checkout", "-q", "feature/payment"])
        let commit = try await repo.output(["rev-parse", "HEAD"])
        let rebasePreview = await service.rebase(onto: "main", commits: [commit])
        XCTAssertEqual(rebasePreview, .clean)
        let realRebased = await runReal(["rebase", "main"])
        XCTAssertTrue(realRebased)
    }

    // MARK: - 使えない git・時間切れ

    /// `git` を包むスクリプトを作る。`version` には `versionLine` を返し、`merge-tree` には `mergeTree` の
    /// シェルの断片を実行させる。ほかは本物の git に渡す。
    private func fakeGit(versionLine: String, mergeTree: String) throws -> GitRunner {
        let path = sandbox.path("fake-git.sh")
        let script = """
        #!/bin/sh
        for argument in "$@"; do
          case "$argument" in
            version) echo '\(versionLine)'; exit 0 ;;
            merge-tree) \(mergeTree) ;;
          esac
        done
        exec '\(sandbox.runner.gitPath)' "$@"
        """
        try Data(script.utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return GitRunner(gitPath: path, environment: sandbox.runner.baseEnvironment)
    }

    func testOldGitIsUnknownWithoutRunningMergeTree() async throws {
        try await makeBranches(conflicting: true)
        let runner = try fakeGit(versionLine: "git version 2.37.1", mergeTree: "echo called >&2; exit 99")
        let old = MergePreviewService(root: repo.root, runner: runner)
        let oldPreview = await old.merge("feature/payment")
        XCTAssertEqual(
            oldPreview,
            .unavailable(.gitTooOld(GitVersion(major: 2, minor: 37, patch: 1), needed: GitVersion(major: 2, minor: 38)))
        )
        // 2.39（macOS 付属の git と同じ系列）は Merge は調べられるが、Cherry-pick などは調べない。
        let apple = MergePreviewService(
            root: repo.root, runner: try fakeGit(versionLine: "git version 2.39.5 (Apple Git-154)", mergeTree: ":")
        )
        let appleMerge = await apple.merge("feature/payment")
        guard case .conflicts = appleMerge else { return XCTFail("2.39 で Merge を調べられない: \(appleMerge)") }
        let applePick = await apple.cherryPick(["feature/payment"])
        XCTAssertEqual(
            applePick,
            .unavailable(.gitTooOld(GitVersion(major: 2, minor: 39, patch: 5), needed: GitVersion(major: 2, minor: 40)))
        )
    }

    /// バージョンは足りると答えるのに、merge-tree が使えない（古い git の「unknown option」の出力）。
    /// 終了コードが 129 なら「分からない」。終了コード 1 でも、出力の先頭が木のハッシュでなければ「分からない」
    /// （2.45 より前に木を渡したときの「expected commit type」は終了コード 1 になる）。
    func testUnusableMergeTreeIsUnknown() async throws {
        try await makeBranches(conflicting: true)
        let usage = try fakeGit(
            versionLine: "git version 2.45.0",
            mergeTree: "echo \"error: unknown option \\`write-tree'\" >&2; echo 'usage: git merge-tree' >&2; exit 129"
        )
        let usagePreview = await MergePreviewService(root: repo.root, runner: usage).merge("feature/payment")
        XCTAssertEqual(usagePreview, .unavailable(.failed(exitCode: 129)))
        let notTree = try fakeGit(
            versionLine: "git version 2.45.0",
            mergeTree: "echo 'merge-tree: not something we can merge' >&2; exit 1"
        )
        let notTreePreview = await MergePreviewService(root: repo.root, runner: notTree).merge("feature/payment")
        XCTAssertEqual(notTreePreview, .unavailable(.failed(exitCode: 1)))
    }

    func testTimeoutStopsAndReportsNothing() async throws {
        try await makeBranches(conflicting: true)
        let slow = try fakeGit(versionLine: "git version 2.45.0", mergeTree: "exec sleep 20")
        let started = Date()
        let preview = await MergePreviewService(root: repo.root, runner: slow, timeout: 0.5).merge("feature/payment")
        XCTAssertEqual(preview, .unavailable(.timedOut))
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "時間切れで git を止めていない")
    }

    func testCancelledPreviewReportsCancelled() async throws {
        try await makeBranches(conflicting: true)
        let slow = try fakeGit(versionLine: "git version 2.45.0", mergeTree: "exec sleep 20")
        let service = MergePreviewService(root: repo.root, runner: slow, timeout: 30)
        let task = Task { await service.merge("feature/payment") }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        let started = Date()
        let cancelled = await task.value
        XCTAssertEqual(cancelled, .unavailable(.cancelled))
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "取り消しで git を止めていない")
    }

    func testUnknownReferenceIsUnknown() async throws {
        let preview = await service.merge("feature/missing")
        guard case .unavailable(.failed) = preview else {
            return XCTFail("無い参照で「分からない」にならない: \(preview)")
        }
    }
}

/// 出力の読み方（文書の OUTPUT の形）。
final class MergePreviewParseTests: XCTestCase {
    private let tree = String(repeating: "a", count: 40)

    private func data(_ records: [String]) -> Data {
        Data(records.joined(separator: "\0").utf8) + Data([0])
    }

    func testCleanOutputIsTreeOnly() {
        XCTAssertEqual(MergePreviewService.parseMergeTree(stdout: data([tree]), exitCode: 0), .clean(tree: tree))
    }

    func testConflictOutputListsNamesOnceInOrder() {
        let parsed = MergePreviewService.parseMergeTree(
            stdout: data([tree, "b c.txt", "日本語 名前.txt", "b c.txt"]), exitCode: 1
        )
        XCTAssertEqual(parsed, .conflicted(paths: ["b c.txt", "日本語 名前.txt"]))
    }

    /// 名前に結び付かない競合（終了コード 1 で一覧が空）も競合として扱う。
    func testConflictWithoutNamesIsStillConflict() {
        XCTAssertEqual(MergePreviewService.parseMergeTree(stdout: data([tree]), exitCode: 1), .conflicted(paths: []))
    }

    func testUnexpectedOutputIsRejected() {
        XCTAssertNil(MergePreviewService.parseMergeTree(stdout: Data(), exitCode: 1))
        XCTAssertNil(MergePreviewService.parseMergeTree(stdout: Data("usage: git merge-tree\n".utf8), exitCode: 1))
        XCTAssertNil(MergePreviewService.parseMergeTree(stdout: data([tree]), exitCode: 129))
        XCTAssertNil(MergePreviewService.parseMergeTree(stdout: data([tree, "extra"]), exitCode: 0))
        XCTAssertTrue(MergePreviewService.isObjectName(String(repeating: "0", count: 64)))
        XCTAssertFalse(MergePreviewService.isObjectName(String(repeating: "A", count: 40)))
    }

    func testFeatureVersions() {
        XCTAssertFalse(GitFeature.mergeTreeWriteTree.isRequired)
        XCTAssertFalse(GitFeature.mergeTreeMergeBase.isRequired)
        XCTAssertFalse(GitVersion(major: 2, minor: 37, patch: 9).supports(.mergeTreeWriteTree))
        XCTAssertTrue(GitVersion(major: 2, minor: 38).supports(.mergeTreeWriteTree))
        XCTAssertFalse(GitVersion(major: 2, minor: 39, patch: 5).supports(.mergeTreeMergeBase))
        XCTAssertTrue(GitVersion(major: 2, minor: 40).supports(.mergeTreeMergeBase))
    }
}

/// 画面の言葉。調べられなかったときに「なさそう」と出さないこと。
final class MergePreviewTextTests: XCTestCase {
    func testHeadlines() {
        XCTAssertEqual(MergePreview.clean.headline, "競合はなさそうです")
        XCTAssertEqual(
            MergePreview.conflicts(paths: ["a.txt", "b c.txt", "日本語.txt"], commit: nil).headline,
            "競合しそうです: 3 個のファイル"
        )
        let hash = "0123456789abcdef0123456789abcdef01234567"
        XCTAssertEqual(MergePreview.conflicts(paths: ["a.txt"], commit: hash).headline, "競合しそうです: 0123456 で 1 個のファイル")
        XCTAssertEqual(MergePreview.conflicts(paths: [], commit: nil).headline, "競合しそうです: ファイルの名前は分かりません")
    }

    func testUnavailableShowsNothing() {
        let reasons: [MergePreviewUnavailable] = [
            .gitTooOld(GitVersion(major: 2, minor: 37), needed: GitVersion(major: 2, minor: 38)),
            .unknownGitVersion, .unsupported, .failed(exitCode: 129), .timedOut, .cancelled,
        ]
        for reason in reasons {
            XCTAssertNil(MergePreview.unavailable(reason).headline, "\(reason) で何か出している")
        }
    }

    func testNoteMentionsLimits() {
        XCTAssertTrue(MergePreview.limitationNote(sequential: false).contains("未コミットの変更は含めていません"))
        XCTAssertFalse(MergePreview.limitationNote(sequential: false).contains("最初に競合しそうなコミット"))
        XCTAssertTrue(MergePreview.limitationNote(sequential: true).contains("最初に競合しそうなコミット"))
    }
}
