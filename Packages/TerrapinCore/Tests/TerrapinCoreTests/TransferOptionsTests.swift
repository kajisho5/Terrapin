import XCTest
@testable import TerrapinCore

/// Push / Pull / Fetch の詳細オプションの引数の組み立て（git を呼ばない）。
final class TransferOptionsArgumentTests: XCTestCase {
    func testPushDefaultsToPlainPush() throws {
        XCTAssertEqual(try PushOptions.arguments(PushOptions(), currentBranch: "main"), ["push", "--progress"])
    }

    func testPushWithAllDetails() throws {
        let options = PushOptions(
            remote: "origin", localBranch: "feature/一覧", remoteBranch: "release/一覧", tags: .follow,
            setUpstream: true, force: .forceWithLease, recurseSubmodules: .onDemand
        )
        XCTAssertEqual(try PushOptions.arguments(options, currentBranch: "main"), [
            "push", "--progress", "--force-with-lease", "--follow-tags", "--set-upstream",
            "--recurse-submodules=on-demand", "origin", "refs/heads/feature/一覧:refs/heads/release/一覧",
        ])
    }

    func testPushUsesCurrentBranchAndSameName() throws {
        let options = PushOptions(remote: "upstream-mirror", setUpstream: true, force: .force)
        XCTAssertEqual(try PushOptions.arguments(options, currentBranch: "topic/カート"), [
            "push", "--progress", "--force", "--set-upstream", "upstream-mirror", "refs/heads/topic/カート:refs/heads/topic/カート",
        ])
        XCTAssertEqual(
            try PushOptions.arguments(PushOptions(remote: "origin", tags: .all, recurseSubmodules: .check), currentBranch: nil),
            ["push", "--progress", "--tags", "--recurse-submodules=check", "origin"]
        )
    }

    func testPushAllBranches() throws {
        XCTAssertEqual(
            try PushOptions.arguments(PushOptions(remote: "origin", allBranches: true, tags: .follow), currentBranch: "main"),
            ["push", "--progress", "--follow-tags", "--all", "origin"]
        )
    }

    func testPushRejectsConflictsBeforeRunning() {
        XCTAssertThrowsError(try PushOptions.arguments(PushOptions(remote: "origin", allBranches: true, tags: .all), currentBranch: "main")) {
            XCTAssertEqual($0 as? TransferOptionsError, .conflicting("--all", "--tags"))
        }
        XCTAssertThrowsError(try PushOptions.arguments(PushOptions(remote: "origin", localBranch: "main", allBranches: true), currentBranch: "main")) {
            XCTAssertEqual($0 as? TransferOptionsError, .conflicting("--all", "ブランチの指定"))
        }
        XCTAssertThrowsError(try PushOptions.arguments(PushOptions(remoteBranch: "release"), currentBranch: "main")) {
            XCTAssertEqual($0 as? TransferOptionsError, .remoteRequired)
        }
        XCTAssertThrowsError(try PushOptions.arguments(PushOptions(remote: "origin", setUpstream: true), currentBranch: nil)) {
            XCTAssertEqual($0 as? RepositoryOperationError, .detachedHead)
        }
        XCTAssertThrowsError(try PushOptions.arguments(PushOptions(remote: "--receive-pack=x"), currentBranch: "main")) {
            XCTAssertEqual($0 as? RepositoryOperationError, .invalidArgument("--receive-pack=x"))
        }
    }

    func testPushSingleTag() throws {
        XCTAssertEqual(
            try PushOptions.arguments(PushOptions(remote: "origin", tag: "v1.2.0"), currentBranch: "main"),
            ["push", "--progress", "origin", "refs/tags/v1.2.0:refs/tags/v1.2.0"]
        )
        XCTAssertEqual(
            try PushOptions.arguments(PushOptions(remote: "origin", force: .forceWithLease, tag: "リリース/春"), currentBranch: nil),
            ["push", "--progress", "--force-with-lease", "origin", "refs/tags/リリース/春:refs/tags/リリース/春"],
            "detached でもタグは送れる"
        )
        XCTAssertNil(PushOptions().tag, "既定はブランチを送る")
    }

    func testPushTagRejectsBranchOptions() {
        let cases: [(PushOptions, TransferOptionsError)] = [
            (PushOptions(remote: "origin", allBranches: true, tag: "v1"), .conflicting("--all", "タグの指定")),
            (PushOptions(remote: "origin", tags: .all, tag: "v1"), .conflicting("--tags", "タグの指定")),
            (PushOptions(remote: "origin", localBranch: "main", tag: "v1"), .conflicting("タグの指定", "ブランチの指定")),
            (PushOptions(remote: "origin", setUpstream: true, tag: "v1"), .conflicting("タグの指定", "ブランチの指定")),
            (PushOptions(tag: "v1"), .remoteRequired),
        ]
        for (options, expected) in cases {
            XCTAssertThrowsError(try PushOptions.arguments(options, currentBranch: "main")) {
                XCTAssertEqual($0 as? TransferOptionsError, expected)
            }
        }
        XCTAssertThrowsError(try PushOptions.arguments(PushOptions(remote: "origin", tag: "-v1"), currentBranch: "main")) {
            XCTAssertEqual($0 as? RepositoryOperationError, .invalidArgument("-v1"))
        }
    }

    func testPullArguments() throws {
        XCTAssertEqual(try PullOptions.arguments(PullOptions()), ["pull", "--progress", "--no-rebase", "--no-edit"])
        XCTAssertEqual(
            try PullOptions.arguments(PullOptions(remote: "origin", remoteBranch: "release/春", squash: true, noCommit: true, tags: .all, prune: true)),
            ["pull", "--progress", "--no-rebase", "--no-edit", "--squash", "--no-commit", "--tags", "--prune", "origin", "refs/heads/release/春"]
        )
        XCTAssertEqual(
            try PullOptions.arguments(PullOptions(remote: "origin", integration: .rebase, tags: .none)),
            ["pull", "--progress", "--rebase", "--no-tags", "origin"]
        )
        XCTAssertEqual(
            try PullOptions.arguments(PullOptions(integration: .fastForwardOnly)),
            ["pull", "--progress", "--no-rebase", "--ff-only"]
        )
    }

    func testPullRejectsConflicts() {
        let cases: [(PullOptions, TransferOptionsError)] = [
            (PullOptions(integration: .rebase, squash: true), .conflicting("--rebase", "--squash")),
            (PullOptions(integration: .rebase, noCommit: true), .conflicting("--rebase", "--no-commit")),
            (PullOptions(integration: .fastForwardOnly, squash: true), .conflicting("--ff-only", "--squash")),
            (PullOptions(integration: .fastForwardOnly, noCommit: true), .conflicting("--ff-only", "--no-commit")),
            (PullOptions(remoteBranch: "main"), .remoteRequired),
        ]
        for (options, expected) in cases {
            XCTAssertThrowsError(try PullOptions.arguments(options)) { XCTAssertEqual($0 as? TransferOptionsError, expected) }
        }
    }

    func testFetchArguments() throws {
        XCTAssertEqual(try FetchOptions.arguments(FetchOptions()), ["fetch", "--progress"])
        XCTAssertEqual(
            try FetchOptions.arguments(FetchOptions(remote: "origin", prune: true, tags: .all, depth: 3)),
            ["fetch", "--progress", "--prune", "--tags", "--depth=3", "origin"]
        )
        XCTAssertEqual(
            try FetchOptions.arguments(FetchOptions(allRemotes: true, tags: .none)),
            ["fetch", "--progress", "--no-tags", "--all"]
        )
        XCTAssertThrowsError(try FetchOptions.arguments(FetchOptions(remote: "origin", allRemotes: true))) {
            XCTAssertEqual($0 as? TransferOptionsError, .conflicting("--all", "リモートの指定"))
        }
        XCTAssertThrowsError(try FetchOptions.arguments(FetchOptions(depth: 0))) {
            XCTAssertEqual($0 as? TransferOptionsError, .invalidDepth(0))
        }
    }

    func testErrorMessagesAreReadable() {
        XCTAssertEqual(TransferOptionsError.conflicting("--rebase", "--squash").message, "--rebase と --squash は一緒に指定できません。")
        XCTAssertFalse(TransferOptionsError.remoteRequired.message.isEmpty)
    }
}

/// 一時フォルダの共有用（bare）リポジトリを相手に、詳細オプションつきの通信と送受信の予定を確かめる。
final class TransferOptionsIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var remote = ""

    override func setUp() async throws {
        sandbox = try GitSandbox()
        remote = try await sandbox.makeBareRepository()
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private func clone(_ name: String) async throws -> RepositoryOperations {
        try await RepositoryOperations.clone(url: remote, into: sandbox.path(name), runner: sandbox.runner)
    }

    private func remoteOutput(_ arguments: [String]) async throws -> String {
        let result = try await sandbox.runner.run(arguments, in: remote)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func makeTwoClones() async throws -> (first: RepositoryOperations, second: RepositoryOperations) {
        let first = try await clone("作業 1 人目")
        try first.write("README.md", "v1\n")
        try await first.commit(message: "最初のコミット", paths: ["README.md"])
        try await first.push(PushOptions(remote: "origin", setUpstream: true))
        let second = try await clone("作業 2 人目")
        return (first, second)
    }

    func testPushWithTagsAndFollowTags() async throws {
        let (first, _) = try await makeTwoClones()
        try await first.output(["tag", "v1.0-軽量"])
        try await first.push(PushOptions(remote: "origin"))
        var tags = try await remoteOutput(["tag", "--list"])
        XCTAssertEqual(tags, "", "指定しなければタグは送られない")

        let collector = LineCollector()
        try await first.push(PushOptions(remote: "origin", tags: .all)) { collector.add($0) }
        tags = try await remoteOutput(["tag", "--list"])
        XCTAssertEqual(tags, "v1.0-軽量")
        XCTAssertFalse(collector.lines.isEmpty, "送信中の出力が届く")

        // --follow-tags は、送るコミットに付いた注釈つきタグだけを送る。
        try first.write("README.md", "v2\n")
        try await first.commit(message: "2 つ目", paths: ["README.md"])
        try await first.output(["tag", "-a", "-m", "注釈", "v2.0"])
        try await first.output(["tag", "v2.0-軽量"])
        try await first.push(PushOptions(remote: "origin", tags: .follow))
        tags = try await remoteOutput(["tag", "--list"])
        XCTAssertEqual(Set(tags.split(separator: "\n").map(String.init)), ["v1.0-軽量", "v2.0"])
    }

    func testPushToDifferentRemoteBranchName() async throws {
        let (first, _) = try await makeTwoClones()
        try await first.createBranch(name: "feature/カート", switchTo: true)
        try first.write("cart.txt", "c\n")
        try await first.commit(message: "カート", paths: ["cart.txt"])
        try await first.push(PushOptions(remote: "origin", remoteBranch: "review/カート確認", setUpstream: true))

        let remoteHead = try await remoteOutput(["rev-parse", "refs/heads/review/カート確認"])
        let localHead = try await first.output(["rev-parse", "HEAD"])
        XCTAssertEqual(remoteHead, localHead)
        let missing = await expectError { try await self.remoteOutput(["rev-parse", "--verify", "refs/heads/feature/カート"]) }
        XCTAssertNotNil(missing as? GitError, "同じ名前では送られていない")
        let upstream = try await first.output(["rev-parse", "--abbrev-ref", "@{upstream}"])
        XCTAssertEqual(upstream, "origin/review/カート確認")

        // 別のローカルブランチを、現在のブランチを切り替えずに送る。
        try await first.switchBranch(name: "main")
        try await first.push(PushOptions(remote: "origin", localBranch: "feature/カート"))
        let sameName = try await remoteOutput(["rev-parse", "refs/heads/feature/カート"])
        XCTAssertEqual(sameName, localHead)
    }

    func testFastForwardOnlyPullFailsOnDivergedHistory() async throws {
        let (first, second) = try await makeTwoClones()
        try first.write("a.txt", "1 人目\n")
        try await first.commit(message: "1 人目の変更", paths: ["a.txt"])
        try await first.push(PushOptions())
        try second.write("b.txt", "2 人目\n")
        try await second.commit(message: "2 人目の変更", paths: ["b.txt"])
        let before = try await second.output(["rev-parse", "HEAD"])

        let error = await expectError { try await second.pull(PullOptions(integration: .fastForwardOnly)) }
        XCTAssertNotNil(error as? GitError)
        let after = try await second.output(["rev-parse", "HEAD"])
        XCTAssertEqual(after, before, "履歴が分かれているときは何も取り込まない")
        XCTAssertFalse(second.exists("a.txt"))

        // 分かれていなければ早送りで取り込める。
        let third = try await clone("作業 3 人目")
        try first.write("a.txt", "2 回目\n")
        try await first.commit(message: "さらに変更", paths: ["a.txt"])
        try await first.push(PushOptions())
        try await third.pull(PullOptions(remote: "origin", remoteBranch: "main", integration: .fastForwardOnly))
        XCTAssertEqual(try third.read("a.txt"), "2 回目\n")
    }

    func testFetchPruneAndAllRemotes() async throws {
        let (first, second) = try await makeTwoClones()
        try await first.createBranch(name: "feature/消す予定", switchTo: true)
        try await first.push(PushOptions(remote: "origin", setUpstream: true))
        try await second.fetch(FetchOptions(remote: "origin"))
        var branches = try await second.output(["branch", "-r", "--format=%(refname:short)"])
        XCTAssertTrue(branches.split(separator: "\n").contains("origin/feature/消す予定"))

        try await first.output(["push", "origin", "--delete", "feature/消す予定"])
        try await second.fetch(FetchOptions(allRemotes: true))
        branches = try await second.output(["branch", "-r", "--format=%(refname:short)"])
        XCTAssertTrue(branches.split(separator: "\n").contains("origin/feature/消す予定"), "prune なしでは残る")

        try await second.fetch(FetchOptions(allRemotes: true, prune: true))
        branches = try await second.output(["branch", "-r", "--format=%(refname:short)"])
        XCTAssertFalse(branches.split(separator: "\n").contains("origin/feature/消す予定"))
    }

    func testTransferPlanCountsOutgoingAndIncoming() async throws {
        let (first, second) = try await makeTwoClones()
        for index in 1...2 {
            try first.write("a.txt", "\(index)\n")
            try await first.commit(message: "入ってくる \(index)", paths: ["a.txt"])
        }
        try await first.push(PushOptions())
        try second.write("b.txt", "b\n")
        try await second.commit(message: "出ていく 1", paths: ["b.txt"])

        // 取得する前は、入ってくるものがまだ見えない。
        var plan = try await unwrapPlan(try await second.transferPlan())
        XCTAssertEqual(plan.outgoingCount, 1)
        XCTAssertEqual(plan.incomingCount, 0)

        try await second.fetch(FetchOptions())
        plan = try await unwrapPlan(try await second.transferPlan())
        XCTAssertEqual(plan.localBranch, "main")
        XCTAssertEqual(plan.upstream, "origin/main")
        XCTAssertEqual(plan.upstreamRef, "refs/remotes/origin/main")
        XCTAssertEqual(plan.outgoingCount, 1)
        XCTAssertEqual(plan.incomingCount, 2)
        XCTAssertEqual(plan.outgoing.map(\.subject), ["出ていく 1"])
        XCTAssertEqual(plan.incoming.map(\.subject), ["入ってくる 2", "入ってくる 1"])

        let limited = try await unwrapPlan(try await second.transferPlan(limit: 1))
        XCTAssertEqual(limited.incoming.count, 1)
        XCTAssertEqual(limited.incomingCount, 2, "件数は上限で切らない")

        // リモートとブランチを指定して比べる。
        let explicit = try await unwrapPlan(try await second.transferPlan(remote: "origin", remoteBranch: "main"))
        XCTAssertEqual(explicit.incomingCount, 2)

        // 上流の無いブランチ・リモートに無いブランチは nil（エラーにしない）。
        try await second.createBranch(name: "topic/上流なし", switchTo: true)
        let none = try await second.transferPlan()
        XCTAssertNil(none)
        let missing = try await second.transferPlan(remote: "origin")
        XCTAssertNil(missing)
        let detached = try await second.transferPlan(localBranch: "どこにも無い")
        XCTAssertNil(detached)
    }

    func testTransferPlanIsNilBeforeFirstCommit() async throws {
        let empty = try await sandbox.makeRepository()
        let plan = try await empty.transferPlan()
        XCTAssertNil(plan)
    }
}

/// async の式を受け取れる XCTUnwrap。
private func unwrapPlan<T>(
    _ expression: @autoclosure () async throws -> T?, file: StaticString = #filePath, line: UInt = #line
) async throws -> T {
    let value = try await expression()
    return try XCTUnwrap(value, file: file, line: line)
}
