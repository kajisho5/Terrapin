import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// サブモジュールのバッジ、追跡ファイル一覧の再利用、git の最低バージョンの表のテスト。名前はすべて架空。
final class SubmoduleStatusParserTests: XCTestCase {
    private func data(_ records: [String]) -> Data {
        Data(records.map { $0 + "\0" }.joined().utf8)
    }

    private func entry(_ sub: String, xy: String = ".M") throws -> StatusEntry {
        let report = try StatusParser.parse(data(["1 \(xy) \(sub) 160000 160000 160000 aaaa bbbb vendor/sample-lib"]))
        return try XCTUnwrap(report.entries.first)
    }

    func testCommitMovedInsideIsModified() throws {
        let sut = try entry("SC..")
        XCTAssertEqual(sut.state, .modified)
        XCTAssertEqual(sut.submodule, SubmoduleWorkState(commitChanged: true, trackedModified: false, hasUntracked: false))
    }

    func testTrackedChangeInsideIsModified() throws {
        let sut = try entry("S.M.")
        XCTAssertEqual(sut.state, .modified)
        XCTAssertEqual(sut.submodule, SubmoduleWorkState(commitChanged: false, trackedModified: true, hasUntracked: false))
    }

    func testOnlyUntrackedInsideIsUntracked() throws {
        let sut = try entry("S..U")
        XCTAssertEqual(sut.state, .untracked)
        XCTAssertEqual(sut.submodule, SubmoduleWorkState(commitChanged: false, trackedModified: false, hasUntracked: true))
        XCTAssertEqual(sut.xy, ".M")
    }

    func testUntrackedTogetherWithOtherChangesStaysModified() throws {
        XCTAssertEqual(try entry("SC.U").state, .modified)
        XCTAssertEqual(try entry("S.MU").state, .modified)
        XCTAssertEqual(try entry("SCMU").state, .modified)
    }

    func testStagedReferenceStaysModifiedEvenWithUntracked() throws {
        let sut = try entry("S...", xy: "M.")
        XCTAssertEqual(sut.state, .modified)
        XCTAssertEqual(sut.submodule, SubmoduleWorkState(commitChanged: false, trackedModified: false, hasUntracked: false))
        XCTAssertEqual(try entry("S..U", xy: "M.").state, .modified)
        XCTAssertEqual(try entry("S..U", xy: "MM").state, .modified)
    }

    func testNewlyStagedSubmoduleStaysAdded() throws {
        XCTAssertEqual(try entry("S..U", xy: "A.").state, .added)
    }

    func testOrdinaryFileHasNoSubmoduleInfo() throws {
        let report = try StatusParser.parse(data(["1 .M N... 100644 100644 100644 aaaa bbbb README.md"]))
        XCTAssertNil(report.entries[0].submodule)
        XCTAssertEqual(report.entries[0].state, .modified)
    }

    func testRenameAndConflictRowsKeepSubmoduleField() throws {
        let report = try StatusParser.parse(data([
            "2 R. S... 160000 160000 160000 aaaa bbbb R100 vendor/new-lib", "vendor/old-lib",
            "u UU S..U 160000 160000 160000 160000 aaaa bbbb cccc vendor/sample-lib",
        ]))
        XCTAssertEqual(report.entries[0].path, "vendor/new-lib")
        XCTAssertEqual(report.entries[0].originalPath, "vendor/old-lib")
        XCTAssertEqual(report.entries[0].submodule, SubmoduleWorkState(commitChanged: false, trackedModified: false, hasUntracked: false))
        XCTAssertEqual(report.entries[1].state, .conflict)
        XCTAssertEqual(report.entries[1].submodule?.hasUntracked, true)
    }

    func testUntrackedSubmoduleFollowsPropagationSetting() throws {
        let sub = try entry("S..U")
        let tracked = ["README.md", "vendor/sample-lib"]
        let on = RollUp.compute(tracked: tracked, entries: [sub], propagateUntracked: true)
        XCTAssertEqual(on.badges["vendor/sample-lib"], .untracked)
        XCTAssertEqual(on.badges["vendor"], .untracked)
        XCTAssertEqual(on.badges[""], .untracked)
        let off = RollUp.compute(tracked: tracked, entries: [sub], propagateUntracked: false)
        XCTAssertEqual(off.badges["vendor/sample-lib"], .untracked)
        XCTAssertEqual(off.badges["vendor"], .clean)
        XCTAssertEqual(off.badges[""], .clean)
    }
}

final class GitFeatureTests: XCTestCase {
    func testMinimumSupportedCoversEveryRequiredFeature() {
        for feature in GitFeature.allCases where feature.isRequired {
            XCTAssertTrue(
                GitVersion.minimumSupported.supports(feature),
                "\(feature) は \(feature.minimumVersion) 以上が必要なのに、最低バージョン \(GitVersion.minimumSupported) が下回っている"
            )
        }
    }

    func testMinimumSupportedIsTheNewestRequirement() {
        let newest = GitFeature.allCases.filter(\.isRequired).map(\.minimumVersion).max()
        XCTAssertEqual(newest, GitVersion.minimumSupported)
        XCTAssertEqual(GitFeature.worktreeListNUL.minimumVersion, GitVersion(major: 2, minor: 36))
    }

    /// `rebase --update-refs` は必須ではない（2.38 より前の git では、Rebase の画面の選択肢を無効にする）。
    func testRebaseUpdateRefsIsOptionalAndNeeds238() {
        XCTAssertFalse(GitFeature.rebaseUpdateRefs.isRequired)
        XCTAssertEqual(GitFeature.rebaseUpdateRefs.minimumVersion, GitVersion(major: 2, minor: 38))
        XCTAssertFalse(GitVersion(major: 2, minor: 37, patch: 7).supports(.rebaseUpdateRefs))
        XCTAssertTrue(GitVersion(major: 2, minor: 38).supports(.rebaseUpdateRefs))
    }

    /// 部分クローン（`clone --filter`、2.19）と、launchd を使う定期的な手入れ（2.31）は、最低バージョン（2.36）で必ず使える。
    /// そのため画面では切り替えない（必須の機能として扱う）。
    func testCloneFilterAndMaintenanceAreCoveredByTheMinimum() {
        XCTAssertTrue(GitFeature.cloneFilter.isRequired)
        XCTAssertEqual(GitFeature.cloneFilter.minimumVersion, GitVersion(major: 2, minor: 19))
        XCTAssertTrue(GitFeature.maintenanceLaunchctl.isRequired)
        XCTAssertEqual(GitFeature.maintenanceLaunchctl.minimumVersion, GitVersion(major: 2, minor: 31))
        XCTAssertFalse(GitVersion(major: 2, minor: 30, patch: 9).supports(.maintenanceLaunchctl))
    }

    /// 組み込みのファイル監視は必須ではない（2.36 の git でもアプリは動き、その機能だけを出さない）。
    func testBuiltinFSMonitorIsOptionalAndNeeds237() {
        XCTAssertFalse(GitFeature.builtinFSMonitor.isRequired)
        XCTAssertEqual(GitFeature.builtinFSMonitor.minimumVersion, GitVersion(major: 2, minor: 37))
        XCTAssertFalse(GitVersion(major: 2, minor: 36, patch: 9).supports(.builtinFSMonitor))
        XCTAssertTrue(GitVersion(major: 2, minor: 37).supports(.builtinFSMonitor))
    }

    func testSupportsComparesNumerically() {
        XCTAssertFalse(GitVersion(major: 2, minor: 35, patch: 9).supports(.worktreeListNUL))
        XCTAssertTrue(GitVersion(major: 2, minor: 36).supports(.worktreeListNUL))
        XCTAssertTrue(GitVersion(major: 2, minor: 30).supports(.endOfOptions))
        XCTAssertFalse(GitVersion(major: 2, minor: 29, patch: 3).supports(.endOfOptions))
        XCTAssertFalse(GitVersion(major: 2, minor: 30).supports(.diffMerges))
        XCTAssertTrue(GitVersion(major: 2, minor: 31).supports(.diffMerges))
        XCTAssertTrue(GitVersion(major: 3, minor: 0).supports(.worktreeListNUL))
    }
}

// MARK: - 実際のリポジトリ

final class SubmoduleStatusIntegrationTests: StructureIntegrationTestCase {
    private var shop = ""
    private let subPath = "vendor/sample-lib"
    private var inner: String { shop + "/" + subPath }

    override func setUp() async throws {
        try await super.setUp()
        let library = try await makeRepository("sample-lib", files: ["lib.txt": "v1\n"])
        shop = try await makeRepository("sample-shop")
        try await runner.run(allowFile + ["submodule", "add", library, subPath], in: shop)
        try await commitAll("add submodule", in: shop)
    }

    private func snapshot(propagateUntracked: Bool = true) async throws -> RepoSnapshot {
        try await StatusService(runner: runner, propagateUntracked: propagateUntracked).snapshot(root: shop)
    }

    private func moveCommitInside() async throws {
        try write("lib.txt", "v2\n", in: inner)
        try await commitAll("inner second", in: inner)
    }

    func testCleanSubmodule() async throws {
        let sut = try await snapshot()
        XCTAssertEqual(sut.badge(forRelativePath: subPath), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: "vendor"), .clean)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .clean)
    }

    func testUntrackedFileInsideShowsUntracked() async throws {
        try write("scratch.txt", "memo\n", in: inner)
        let sut = try await snapshot()
        XCTAssertEqual(sut.badge(forRelativePath: subPath), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: "vendor"), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .untracked)
        XCTAssertFalse(sut.hasChanges, "親ではコミットできるものが無い")

        let quiet = try await snapshot(propagateUntracked: false)
        XCTAssertEqual(quiet.badge(forRelativePath: subPath), .untracked)
        XCTAssertEqual(quiet.badge(forRelativePath: "vendor"), .clean)
        XCTAssertEqual(quiet.badge(forRelativePath: ""), .clean)
    }

    func testTrackedChangeInsideShowsModified() async throws {
        try write("lib.txt", "edited\n", in: inner)
        let sut = try await snapshot()
        XCTAssertEqual(sut.badge(forRelativePath: subPath), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "vendor"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .modified)
        XCTAssertTrue(sut.hasChanges)
    }

    func testTrackedChangeTogetherWithUntrackedStaysModified() async throws {
        try write("lib.txt", "edited\n", in: inner)
        try write("scratch.txt", "memo\n", in: inner)
        let sut = try await snapshot(propagateUntracked: false)
        XCTAssertEqual(sut.badge(forRelativePath: subPath), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .modified)
    }

    func testMovedCommitInsideShowsModified() async throws {
        try await moveCommitInside()
        let sut = try await snapshot()
        XCTAssertEqual(sut.badge(forRelativePath: subPath), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "vendor"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .modified)
    }

    func testMovedCommitTogetherWithUntrackedStaysModified() async throws {
        try await moveCommitInside()
        try write("scratch.txt", "memo\n", in: inner)
        let sut = try await snapshot(propagateUntracked: false)
        XCTAssertEqual(sut.badge(forRelativePath: subPath), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .modified)
    }

    func testStagedReferenceShowsModified() async throws {
        try await moveCommitInside()
        try await runner.run(["add", subPath], in: shop)
        try write("scratch.txt", "memo\n", in: inner)
        let sut = try await snapshot(propagateUntracked: false)
        XCTAssertEqual(sut.badge(forRelativePath: subPath), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: ""), .modified)
    }
}

final class TrackedFileCacheTests: StructureIntegrationTestCase {
    private var shop = ""
    private var cache = TrackedFileCache()

    override func setUp() async throws {
        try await super.setUp()
        shop = try await makeRepository("sample-shop", files: ["README.md": "sample\n", "src/main.txt": "main\n"])
        cache = TrackedFileCache()
    }

    private func snapshot(root: String? = nil) async throws -> RepoSnapshot {
        try await StatusService(runner: runner, trackedFileCache: cache).snapshot(root: root ?? shop)
    }

    func testWorkingTreeChangesDoNotRefetch() async throws {
        _ = try await snapshot()
        let first = await cache.refreshCount
        XCTAssertEqual(first, 1)

        try write("src/main.txt", "edited\n", in: shop)
        try write("scratch.txt", "memo\n", in: shop)
        let sut = try await snapshot()
        let second = await cache.refreshCount
        XCTAssertEqual(second, 1, "作業ツリーだけの変更では ls-files を再実行しない")
        XCTAssertEqual(sut.badge(forRelativePath: "src/main.txt"), .modified)
        XCTAssertEqual(sut.badge(forRelativePath: "scratch.txt"), .untracked)
        XCTAssertEqual(sut.badge(forRelativePath: "README.md"), .clean)
    }

    func testStagingAndCommittingRefetch() async throws {
        _ = try await snapshot()
        try write("src/added.txt", "new\n", in: shop)
        let beforeAdd = try await snapshot()
        XCTAssertEqual(beforeAdd.badge(forRelativePath: "src/added.txt"), .untracked)
        let unchanged = await cache.refreshCount
        XCTAssertEqual(unchanged, 1)

        try await runner.run(["add", "src/added.txt"], in: shop)
        let afterAdd = try await snapshot()
        XCTAssertEqual(afterAdd.badge(forRelativePath: "src/added.txt"), .added)
        let staged = await cache.refreshCount
        XCTAssertEqual(staged, 2, "git add のあとは取り直す")

        try await runner.run(["commit", "-m", "second"], in: shop)
        let afterCommit = try await snapshot()
        XCTAssertEqual(afterCommit.badge(forRelativePath: "src/added.txt"), .clean)
        let committed = await cache.refreshCount
        XCTAssertGreaterThan(committed, staged, "commit のあとは取り直す")

        _ = try await snapshot()
        let steady = await cache.refreshCount
        XCTAssertEqual(steady, committed, "何も変わらなければ取り直さない")
    }

    func testRemovalFromIndexRefetches() async throws {
        let before = try await snapshot()
        XCTAssertEqual(before.badge(forRelativePath: "src"), .clean)
        try await runner.run(["rm", "--cached", "-q", "src/main.txt"], in: shop)
        let after = try await snapshot()
        let count = await cache.refreshCount
        XCTAssertEqual(count, 2)
        // 索引から外しただけでファイルは残る。索引の削除（D.）と未追跡（??）が同じパスに出て、優先度の高い「変更」が残る。
        XCTAssertEqual(after.badge(forRelativePath: "src/main.txt"), .modified)
    }

    func testSameModificationDateButDifferentSizeRefetches() async throws {
        _ = try await snapshot()
        let indexPath = shop + "/.git/index"
        let attributes = try FileManager.default.attributesOfItem(atPath: indexPath)
        let oldDate = try XCTUnwrap(attributes[.modificationDate] as? Date)

        try write("another.txt", "x\n", in: shop)
        try await runner.run(["add", "another.txt"], in: shop)
        // 更新時刻の分解能が粗い環境を再現するため、更新時刻を前回と同じに戻す。
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: indexPath)
        _ = try await snapshot()
        let count = await cache.refreshCount
        XCTAssertEqual(count, 2, "更新時刻が同じでも、サイズが変わったので取り直す")
    }

    func testRepositoryWithoutIndexFileYet() async throws {
        let empty = path("empty-repo")
        try FileManager.default.createDirectory(atPath: empty, withIntermediateDirectories: true)
        try await runner.run(["init", "-b", "main"], in: empty)
        XCTAssertFalse(exists(empty + "/.git/index"))

        let first = try await snapshot(root: empty)
        XCTAssertEqual(first.badge(forRelativePath: ""), .clean)
        _ = try await snapshot(root: empty)
        let idle = await cache.refreshCount
        XCTAssertEqual(idle, 1, "索引が無いままなら、取り直さない")

        try write("first.txt", "hello\n", in: empty)
        try await runner.run(["add", "first.txt"], in: empty)
        let added = try await snapshot(root: empty)
        XCTAssertEqual(added.badge(forRelativePath: "first.txt"), .added)
        let count = await cache.refreshCount
        XCTAssertEqual(count, 2, "索引ができたら取り直す")
    }

    func testInvalidatedRepositoryIsReadAgainAndOthersAreKept() async throws {
        let other = try await makeRepository("other-shop", files: ["a.txt": "a\n"])
        _ = try await snapshot()
        _ = try await snapshot(root: other)
        let both = await cache.refreshCount
        XCTAssertEqual(both, 2)

        await cache.invalidate(root: shop)
        let remaining = await cache.cachedRepositoryCount
        XCTAssertEqual(remaining, 1, "捨てたリポジトリの一覧は残らない")
        let again = try await snapshot()
        XCTAssertEqual(again.badge(forRelativePath: "src/main.txt"), .clean)
        let afterShop = await cache.refreshCount
        XCTAssertEqual(afterShop, 3, "捨てたあとは読み直す")
        _ = try await snapshot(root: other)
        let afterOther = await cache.refreshCount
        XCTAssertEqual(afterOther, 3, "ほかのリポジトリの一覧は捨てない")
    }

    func testInvalidateAllReadsEveryRepositoryAgain() async throws {
        let other = try await makeRepository("other-shop", files: ["a.txt": "a\n"])
        _ = try await snapshot()
        _ = try await snapshot(root: other)
        await cache.invalidateAll()
        let remaining = await cache.cachedRepositoryCount
        XCTAssertEqual(remaining, 0)
        _ = try await snapshot()
        _ = try await snapshot(root: other)
        let count = await cache.refreshCount
        XCTAssertEqual(count, 4, "すべて読み直す")
    }

    func testRepositoriesAreCachedSeparately() async throws {
        let other = try await makeRepository("other-shop", files: ["a.txt": "a\n"])
        _ = try await snapshot()
        _ = try await snapshot(root: other)
        let both = await cache.refreshCount
        XCTAssertEqual(both, 2)
        _ = try await snapshot()
        _ = try await snapshot(root: other)
        let again = await cache.refreshCount
        XCTAssertEqual(again, 2)
    }

    func testLinkedWorktreeUsesItsOwnIndex() async throws {
        let linked = path("sample-shop-feature")
        try await runner.run(["worktree", "add", "-b", "feature/sample", linked], in: shop)
        let first = try await snapshot(root: linked)
        XCTAssertEqual(first.badge(forRelativePath: "src/main.txt"), .clean)
        _ = try await snapshot(root: linked)
        let idle = await cache.refreshCount
        XCTAssertEqual(idle, 1)

        // 本体の索引ではなく、ワークツリー自身の索引の変化を見ている。
        try write("wt.txt", "wt\n", in: linked)
        try await runner.run(["add", "wt.txt"], in: linked)
        let added = try await snapshot(root: linked)
        XCTAssertEqual(added.badge(forRelativePath: "wt.txt"), .added)
        let count = await cache.refreshCount
        XCTAssertEqual(count, 2)

        // 本体側の索引を変えても、ワークツリーの一覧は取り直さない。
        try write("main-only.txt", "m\n", in: shop)
        try await runner.run(["add", "main-only.txt"], in: shop)
        _ = try await snapshot(root: linked)
        let afterMain = await cache.refreshCount
        XCTAssertEqual(afterMain, 2)
    }

    func testInvalidateForcesRefetch() async throws {
        _ = try await snapshot()
        await cache.invalidate(root: shop)
        _ = try await snapshot()
        let count = await cache.refreshCount
        XCTAssertEqual(count, 2)
    }

    func testWithoutCacheServiceStillWorks() async throws {
        let sut = try await StatusService(runner: runner, propagateUntracked: true).snapshot(root: shop)
        XCTAssertEqual(sut.badge(forRelativePath: "src/main.txt"), .clean)
    }
}
