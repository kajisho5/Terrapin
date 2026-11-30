import XCTest
@testable import TerrapinCore

/// 一時フォルダの共有用（bare）リポジトリをリモートに見立てて、通信する操作を確かめる。ネットワークには出ない。
final class RepositoryRemoteTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var remote = ""

    override func setUp() async throws {
        sandbox = try GitSandbox()
        remote = try await sandbox.makeBareRepository()
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private func clone(_ name: String, onOutput: @escaping @Sendable (GitOutputLine) -> Void = { _ in }) async throws -> RepositoryOperations {
        try await RepositoryOperations.clone(url: remote, into: sandbox.path(name), runner: sandbox.runner, onOutput: onOutput)
    }

    /// 1 人目が最初のコミットを送り、2 人目が複製した状態を作る。
    private func makeTwoClones() async throws -> (first: RepositoryOperations, second: RepositoryOperations) {
        let first = try await clone("作業 1 人目")
        try first.write("README.md", "v1\n")
        try await first.commit(message: "最初のコミット", paths: ["README.md"])
        try await first.push(setUpstream: true)
        let second = try await clone("作業 2 人目")
        return (first, second)
    }

    func testCloneCommitPushFetchPull() async throws {
        let cloneOutput = LineCollector()
        let first = try await clone("作業 1 人目") { cloneOutput.add($0) }
        XCTAssertEqual(first.root, sandbox.path("作業 1 人目"))
        XCTAssertTrue(first.exists(".git"))
        XCTAssertFalse(cloneOutput.lines.isEmpty, "複製中の出力が届く")

        try first.write("README.md", "v1\n")
        try first.write("ドキュメント/設計 メモ.md", "メモ\n")
        try await first.commit(message: "最初のコミット", paths: ["README.md", "ドキュメント"])

        let pushOutput = LineCollector()
        try await first.push { pushOutput.add($0) }
        XCTAssertFalse(pushOutput.lines.filter { $0.source == .standardError }.isEmpty, "送信中の出力が届く")

        // 新しく作ったブランチは、上流が未設定のままでは送れない（git の既定の動作）。
        try await first.createBranch(name: "feature/一覧", switchTo: true)
        let noUpstream = await expectError { try await first.push() }
        XCTAssertNotNil(noUpstream as? GitError)
        try await first.push(setUpstream: true)
        let upstream = try await first.output(["rev-parse", "--abbrev-ref", "feature/一覧@{upstream}"])
        XCTAssertEqual(upstream, "origin/feature/一覧")
        try await first.switchBranch(name: "main")

        let second = try await clone("作業 2 人目")
        XCTAssertEqual(try second.read("ドキュメント/設計 メモ.md"), "メモ\n")

        try first.write("README.md", "v2\n")
        try await first.commit(message: "2 つ目", paths: ["README.md"])
        try await first.push()   // 上流を設定済みなので、指定なしで送れる

        let fetchOutput = LineCollector()
        try await second.fetch { fetchOutput.add($0) }
        XCTAssertFalse(fetchOutput.lines.isEmpty, "取得中の出力が届く")
        let firstHead = try await first.output(["rev-parse", "HEAD"])
        let fetched = try await second.output(["rev-parse", "origin/main"])
        XCTAssertEqual(fetched, firstHead)
        XCTAssertEqual(try second.read("README.md"), "v1\n", "fetch だけでは作業ツリーは変わらない")

        try await second.pull()
        XCTAssertEqual(try second.read("README.md"), "v2\n")
        let secondHead = try await second.output(["rev-parse", "HEAD"])
        XCTAssertEqual(secondHead, firstHead)
    }

    func testPullMergesOrRebasesDivergedHistory() async throws {
        for rebase in [false, true] {
            let name = rebase ? "rebase" : "merge"
            let first = try await clone("\(name) 1 人目")
            let branch = "work/\(name)"
            try await first.createBranch(name: branch, switchTo: true)
            try first.write("\(name)-a.txt", "a1\n")
            try await first.commit(message: "土台", paths: ["\(name)-a.txt"])
            try await first.push(setUpstream: true)

            let second = try await clone("\(name) 2 人目")
            try await second.createTrackingBranch(remoteBranch: "origin/" + branch)
            try second.write("\(name)-b.txt", "b1\n")
            try await second.commit(message: "2 人目の変更", paths: ["\(name)-b.txt"])
            try first.write("\(name)-a.txt", "a2\n")
            try await first.commit(message: "1 人目の変更", paths: ["\(name)-a.txt"])
            try await first.push()

            try await second.pull(rebase: rebase)

            XCTAssertEqual(try second.read("\(name)-a.txt"), "a2\n")
            XCTAssertEqual(try second.read("\(name)-b.txt"), "b1\n")
            let merges = try await second.output(["rev-list", "--count", "--merges", "HEAD"])
            XCTAssertEqual(merges, rebase ? "0" : "1", name)
            if rebase {
                let subject = try await second.output(["log", "-1", "--format=%s"])
                XCTAssertEqual(subject, "2 人目の変更", "自分の変更がいちばん上に付け替えられる")
            }
        }
    }

    func testFetchFromUnknownRemoteFails() async throws {
        let (first, _) = try await makeTwoClones()
        let collector = LineCollector()
        let error = await expectError { try await first.fetch(remote: "存在しないリモート") { collector.add($0) } }
        let gitError = try XCTUnwrap(error as? GitError)
        XCTAssertNotEqual(gitError.exitCode, 0)
        XCTAssertFalse(gitError.stderr.isEmpty)
        XCTAssertTrue(gitError.arguments.contains("fetch"))
        XCTAssertFalse(collector.lines.filter { $0.source == .standardError }.isEmpty, "失敗の理由も逐次届く")

        let invalid = await expectError { try await first.fetch(remote: "--upload-pack=touch x") }
        XCTAssertEqual(invalid as? RepositoryOperationError, .invalidArgument("--upload-pack=touch x"))
    }

    func testCloneFromMissingRepositoryFails() async throws {
        let destination = sandbox.path("複製先")
        let error = await expectError {
            try await RepositoryOperations.clone(url: sandbox.path("どこにも無い.git"), into: destination, runner: sandbox.runner)
        }
        let gitError = try XCTUnwrap(error as? GitError)
        XCTAssertNotEqual(gitError.exitCode, 0)
        XCTAssertFalse(gitError.stderr.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination))
    }

    func testFetchPruneRemovesDeletedRemoteBranch() async throws {
        let (first, second) = try await makeTwoClones()
        try await first.createBranch(name: "feature/cart-badge", switchTo: true)
        try await first.push(setUpstream: true)
        try await second.fetch()
        var branches = try await second.output(["branch", "-r", "--format=%(refname:short)"])
        XCTAssertTrue(branches.split(separator: "\n").contains("origin/feature/cart-badge"))

        try await first.output(["push", "origin", "--delete", "feature/cart-badge"])
        try await second.fetch(remote: "origin", prune: false)
        branches = try await second.output(["branch", "-r", "--format=%(refname:short)"])
        XCTAssertTrue(branches.split(separator: "\n").contains("origin/feature/cart-badge"), "prune なしでは残る")

        try await second.fetch(remote: "origin", prune: true)
        branches = try await second.output(["branch", "-r", "--format=%(refname:short)"])
        XCTAssertFalse(branches.split(separator: "\n").contains("origin/feature/cart-badge"))
    }

    func testCreateTrackingBranchFromRemoteBranch() async throws {
        let (first, second) = try await makeTwoClones()
        try await first.createBranch(name: "feature/cart-badge", switchTo: true)
        try first.write("badge.txt", "b1\n")
        try await first.commit(message: "バッジ", paths: ["badge.txt"])
        try await first.push(setUpstream: true)
        try await second.fetch()

        let name = try await second.createTrackingBranch(remoteBranch: "origin/feature/cart-badge")
        XCTAssertEqual(name, "feature/cart-badge")
        let current = try await second.output(["branch", "--show-current"])
        XCTAssertEqual(current, "feature/cart-badge")
        XCTAssertEqual(try second.read("badge.txt"), "b1\n")
        let upstream = try await second.output(["rev-parse", "--abbrev-ref", "@{upstream}"])
        XCTAssertEqual(upstream, "origin/feature/cart-badge")

        try await second.switchBranch(name: "main")
        let other = try await second.createTrackingBranch(
            remoteBranch: "origin/feature/cart-badge", localName: "review/badge", switchTo: false
        )
        XCTAssertEqual(other, "review/badge")
        let stillMain = try await second.output(["branch", "--show-current"])
        XCTAssertEqual(stillMain, "main")
        let otherUpstream = try await second.output(["rev-parse", "--abbrev-ref", "review/badge@{upstream}"])
        XCTAssertEqual(otherUpstream, "origin/feature/cart-badge")

        // 手元のブランチ名や、存在しないリモートブランチは受け付けない。
        let local = await expectError { try await second.createTrackingBranch(remoteBranch: "main") }
        XCTAssertEqual(local as? RepositoryOperationError, .invalidArgument("main"))
        let missing = await expectError { try await second.createTrackingBranch(remoteBranch: "origin/どこにも無い") }
        XCTAssertNotNil(missing as? GitError)
    }

    func testCreateBranchFromRemoteBranchDoesNotTrack() async throws {
        let (_, second) = try await makeTwoClones()
        try await second.createBranch(name: "topic/独立", from: "origin/main", switchTo: true)
        let error = await expectError { try await second.output(["rev-parse", "--abbrev-ref", "@{upstream}"]) }
        XCTAssertNotNil(error as? GitError, "上流は設定されない")
    }

    func testForceWithLeaseOverwritesAmendedCommit() async throws {
        let (first, second) = try await makeTwoClones()
        try first.write("README.md", "書き直し\n")
        try await first.commit(message: "最初のコミット（修正）", paths: ["README.md"], amend: true)

        let rejected = await expectError("履歴を書き換えたので、そのままでは送れない") { try await first.push() }
        XCTAssertNotNil(rejected as? GitError)
        try await first.push(forceWithLease: true)

        try await second.fetch()
        let firstHead = try await first.output(["rev-parse", "HEAD"])
        let fetched = try await second.output(["rev-parse", "origin/main"])
        XCTAssertEqual(fetched, firstHead)
    }

    /// タグだけを送ると、リモートにタグが増え、まだ送っていないブランチのコミットは送られない。
    func testPushSingleExistingTag() async throws {
        let (first, _) = try await makeTwoClones()
        let remoteMain = try await first.output(["rev-parse", "origin/main"])
        try first.write("README.md", "v2\n")
        try await first.commit(message: "公開前", paths: ["README.md"])
        try await first.output(["tag", "--no-sign", "v1.0"])
        let tagged = try await first.output(["rev-parse", "v1.0^{commit}"])

        try await first.push(PushOptions(remote: "origin", tag: "v1.0"))

        let remoteTag = try await sandbox.runner.run(["rev-parse", "v1.0^{commit}"], in: remote)
        XCTAssertEqual(String(decoding: remoteTag.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), tagged)
        let remoteBranch = try await sandbox.runner.run(["rev-parse", "main"], in: remote)
        XCTAssertEqual(
            String(decoding: remoteBranch.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), remoteMain,
            "ブランチは送られない"
        )
    }

    func testPushSetUpstreamNeedsBranchAndRemote() async throws {
        let (first, _) = try await makeTwoClones()
        let head = try await first.output(["rev-parse", "HEAD"])
        try await first.output(["checkout", "-q", "--detach", head])
        let detached = await expectError { try await first.push(setUpstream: true) }
        XCTAssertEqual(detached as? RepositoryOperationError, .detachedHead)

        let lonely = try await sandbox.makeRepository("リモートなし")
        try lonely.write("a.txt", "a\n")
        try await lonely.commit(message: "最初", paths: ["a.txt"])
        let noRemote = await expectError { try await lonely.push(setUpstream: true) }
        XCTAssertEqual(noRemote as? RepositoryOperationError, .remoteNotDetermined([]))

        // origin という名前でなくても、1 つだけなら送り先に使う。
        try await lonely.output(["remote", "add", "保管先", remote])
        try await lonely.createBranch(name: "別の履歴", switchTo: true)
        try await lonely.push(setUpstream: true)
        let upstream = try await lonely.output(["rev-parse", "--abbrev-ref", "@{upstream}"])
        XCTAssertEqual(upstream, "保管先/別の履歴")
    }
}
