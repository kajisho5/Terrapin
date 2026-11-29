import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 一時フォルダに本物のリポジトリを作る、構造系（サブモジュール・ワークツリー・LFS）の統合テストの共通準備。名前はすべて架空。
class StructureIntegrationTestCase: XCTestCase {
    var base = ""
    var runner: GitRunner!

    /// ローカルパスのサブモジュールを使うために必要。製品の既定では付けない。
    let allowFile = ["-c", "protocol.file.allow=always"]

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
        runner = GitRunner(gitPath: git, environment: environment)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        base = PathKey.normalize(folder)
    }

    override func tearDown() async throws {
        if !base.isEmpty { try? FileManager.default.removeItem(atPath: base) }
    }

    func path(_ name: String) -> String { base + "/" + name }

    /// 空のリポジトリを作り、最初のコミットをする。
    func makeRepository(_ name: String, files: [String: String] = ["README.md": "sample\n"]) async throws -> String {
        let root = path(name)
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try await runner.run(["init", "-b", "main"], in: root)
        for (file, text) in files { try write(file, text, in: root) }
        try await runner.run(["add", "-A"], in: root)
        try await runner.run(["commit", "-m", "first"], in: root)
        return root
    }

    func write(_ relativePath: String, _ text: String, in root: String) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func read(_ relativePath: String, in root: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: root).appendingPathComponent(relativePath), encoding: .utf8)
    }

    func exists(_ absolutePath: String) -> Bool { FileManager.default.fileExists(atPath: absolutePath) }

    @discardableResult
    func git(_ arguments: [String], in root: String) async throws -> String {
        let result = try await runner.run(arguments, in: root)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func commitAll(_ message: String, in root: String) async throws {
        try await runner.run(["add", "-A"], in: root)
        try await runner.run(["commit", "-m", message], in: root)
    }
}

// MARK: - サブモジュール

final class StructureSubmoduleIntegrationTests: StructureIntegrationTestCase {
    private var library = ""
    private var shop = ""
    private var sut: SubmoduleService!
    private let subPath = "vendor/sample-lib"

    override func setUp() async throws {
        try await super.setUp()
        // 相手になるリポジトリ（コミット 2 つ）と、親のリポジトリ。
        library = try await makeRepository("sample-lib", files: ["lib.txt": "v1\n"])
        try write("lib.txt", "v2\n", in: library)
        try await commitAll("second", in: library)
        shop = try await makeRepository("sample-shop")
        sut = SubmoduleService(runner: runner, root: shop, extraGitArguments: allowFile)
    }

    private func addAndCommit() async throws {
        try await sut.add(url: library, path: subPath)
        try await commitAll("add submodule", in: shop)
    }

    private var inner: String { shop + "/" + subPath }

    func testListIsEmptyWithoutSubmodules() async throws {
        let list = try await sut.list()
        XCTAssertEqual(list, [])
    }

    func testAddThenList() async throws {
        try await sut.add(url: library, path: subPath)
        let libraryHead = try await git(["rev-parse", "HEAD"], in: library)
        let list = try await sut.list()
        XCTAssertEqual(list.count, 1)
        let item = try XCTUnwrap(list.first)
        XCTAssertEqual(item.path, subPath)
        XCTAssertEqual(item.name, subPath)
        XCTAssertEqual(item.url, library)
        XCTAssertEqual(item.recordedCommit, libraryHead)
        XCTAssertEqual(item.checkedOutCommit, libraryHead)
        XCTAssertEqual(item.state, .upToDate)
        XCTAssertTrue(exists(inner + "/lib.txt"))
    }

    func testAddWithBranchAndName() async throws {
        try await git(["branch", "release"], in: library)
        try await sut.add(url: library, path: "tools/社内 ライブラリ", branch: "release", name: "internal-lib")
        let item = try await XCTUnwrapAsync(try await sut.list().first)
        XCTAssertEqual(item.path, "tools/社内 ライブラリ")
        XCTAssertEqual(item.name, "internal-lib")
        XCTAssertEqual(item.branch, "release")
        XCTAssertEqual(item.state, .upToDate)
    }

    func testDifferentCommit() async throws {
        try await addAndCommit()
        try await git(["checkout", "-q", "HEAD~1"], in: inner)
        let item = try await XCTUnwrapAsync(try await sut.list().first)
        XCTAssertEqual(item.state, .differentCommit)
        XCTAssertNotEqual(item.recordedCommit, item.checkedOutCommit)
        let older = try await git(["rev-parse", "HEAD"], in: inner)
        XCTAssertEqual(item.checkedOutCommit, older)
    }

    func testDirtyByTrackedChangeAndByUntrackedFile() async throws {
        try await addAndCommit()
        try write("lib.txt", "edited\n", in: inner)
        var item = try await XCTUnwrapAsync(try await sut.list().first)
        XCTAssertEqual(item.state, .dirty)
        XCTAssertEqual(item.recordedCommit, item.checkedOutCommit)

        try await git(["checkout", "--", "lib.txt"], in: inner)
        item = try await XCTUnwrapAsync(try await sut.list().first)
        XCTAssertEqual(item.state, .upToDate)

        try write("scratch.txt", "x\n", in: inner)
        item = try await XCTUnwrapAsync(try await sut.list().first)
        XCTAssertEqual(item.state, .dirty)
    }

    func testUninitializedInCloneThenUpdateInitializes() async throws {
        try await addAndCommit()
        let clone = path("sample-shop-clone")
        try await runner.run(["clone", "-q", shop, clone], in: base)
        let cloneService = SubmoduleService(runner: runner, root: clone, extraGitArguments: allowFile)

        var item = try await XCTUnwrapAsync(try await cloneService.list().first)
        XCTAssertEqual(item.state, .uninitialized)
        XCTAssertNil(item.checkedOutCommit)
        let recorded = try await git(["rev-parse", "HEAD"], in: library)
        XCTAssertEqual(item.recordedCommit, recorded)
        XCTAssertEqual(item.name, subPath)

        try await cloneService.update(initialize: true)
        item = try await XCTUnwrapAsync(try await cloneService.list().first)
        XCTAssertEqual(item.state, .upToDate)
        XCTAssertEqual(item.checkedOutCommit, recorded)
        XCTAssertTrue(exists(clone + "/" + subPath + "/lib.txt"))
    }

    func testUpdateWithoutInitLeavesUninitialized() async throws {
        try await addAndCommit()
        let clone = path("sample-shop-clone")
        try await runner.run(["clone", "-q", shop, clone], in: base)
        let cloneService = SubmoduleService(runner: runner, root: clone, extraGitArguments: allowFile)
        try await cloneService.update()
        let item = try await XCTUnwrapAsync(try await cloneService.list().first)
        XCTAssertEqual(item.state, .uninitialized)
    }

    func testUpdateRestoresRecordedCommit() async throws {
        try await addAndCommit()
        try await git(["checkout", "-q", "HEAD~1"], in: inner)
        try await sut.update(paths: [subPath])
        let item = try await XCTUnwrapAsync(try await sut.list().first)
        XCTAssertEqual(item.state, .upToDate)
    }

    func testUpdateRemoteMovesToLatest() async throws {
        try await addAndCommit()
        try write("lib.txt", "v3\n", in: library)
        try await commitAll("third", in: library)
        let latest = try await git(["rev-parse", "HEAD"], in: library)

        try await sut.update(remote: true)
        let item = try await XCTUnwrapAsync(try await sut.list().first)
        XCTAssertEqual(item.checkedOutCommit, latest)
        XCTAssertNotEqual(item.recordedCommit, latest)
        XCTAssertEqual(item.state, .differentCommit)
    }

    func testSyncAppliesChangedURL() async throws {
        try await addAndCommit()
        let moved = path("sample-lib-moved")
        try await runner.run(["clone", "-q", library, moved], in: base)
        try await git(["config", "-f", ".gitmodules", "submodule.\(subPath).url", moved], in: shop)
        try await sut.sync()
        let inSuperproject = try await git(["config", "--get", "submodule.\(subPath).url"], in: shop)
        let inSubmodule = try await git(["config", "--get", "remote.origin.url"], in: inner)
        XCTAssertEqual(inSuperproject, moved)
        XCTAssertEqual(inSubmodule, moved)
        let item = try await XCTUnwrapAsync(try await sut.list().first)
        XCTAssertEqual(item.url, moved)
    }

    func testConflictState() async throws {
        // 親の 2 つのブランチが、サブモジュールをそれぞれ別の（どちらも祖先でない）コミットへ進めて衝突させる。
        try await addAndCommit()
        let base = try await git(["rev-parse", "HEAD"], in: inner)
        try await git(["checkout", "-q", "-b", "side"], in: shop)
        try await git(["checkout", "-q", "--detach"], in: inner)
        try write("lib.txt", "side\n", in: inner)
        try await commitAll("side", in: inner)
        try await commitAll("side pointer", in: shop)
        try await git(["checkout", "-q", "main"], in: shop)
        try await git(["checkout", "-q", "--detach", base], in: inner)   // 内側を元のコミットへ戻す
        try write("lib.txt", "main\n", in: inner)
        try await commitAll("main", in: inner)
        try await commitAll("main pointer", in: shop)

        let error = await mergeError(branch: "side")
        XCTAssertNotNil(error, "衝突するはず")
        let item = try await XCTUnwrapAsync(try await sut.list().first)
        XCTAssertEqual(item.state, .conflict)
        XCTAssertNil(item.checkedOutCommit)
        XCTAssertNil(item.recordedCommit)
    }

    private func mergeError(branch: String) async -> Error? {
        do {
            try await runner.run(["merge", "--no-edit", branch], in: shop)
            return nil
        } catch {
            return error
        }
    }

    func testRemoveWithModulesDirectory() async throws {
        try await addAndCommit()
        let modules = shop + "/.git/modules/" + subPath
        XCTAssertTrue(exists(modules))

        try await sut.remove(path: subPath, removeModulesDirectory: true)

        let list = try await sut.list()
        XCTAssertEqual(list, [])
        XCTAssertFalse(exists(inner))
        XCTAssertFalse(exists(modules))
        let staged = try await git(["diff", "--cached", "--name-status"], in: shop)
        XCTAssertTrue(staged.contains("D\t\(subPath)"), staged)
    }

    func testRemoveKeepsModulesDirectoryByDefault() async throws {
        try await addAndCommit()
        try await sut.remove(path: subPath)
        XCTAssertFalse(exists(inner))
        XCTAssertTrue(exists(shop + "/.git/modules/" + subPath))
        let list = try await sut.list()
        XCTAssertEqual(list, [])
    }

    func testRemoveDirtyNeedsForce() async throws {
        try await addAndCommit()
        try write("lib.txt", "edited\n", in: inner)
        do {
            try await sut.remove(path: subPath)
            XCTFail("変更があるので失敗するはず")
        } catch {
            XCTAssertTrue(error is GitError)
        }
        XCTAssertTrue(exists(inner + "/lib.txt"))
        try await sut.remove(path: subPath, force: true, removeModulesDirectory: true)
        XCTAssertFalse(exists(inner))
    }

    func testRemoveUnknownNameWithModulesDirectoryFailsBeforeChanging() async throws {
        try await addAndCommit()
        do {
            try await sut.remove(path: "no/such", removeModulesDirectory: true)
            XCTFail("名前が分からないので失敗するはず")
        } catch {
            XCTAssertEqual(error as? StructureError, .submoduleNameUnknown(path: "no/such"))
        }
        let list = try await sut.list()
        XCTAssertEqual(list.count, 1)
    }
}

// MARK: - ワークツリー

final class StructureWorktreeIntegrationTests: StructureIntegrationTestCase {
    private var main = ""
    private var sut: WorktreeService!

    override func setUp() async throws {
        try await super.setUp()
        main = try await makeRepository("sample-shop")
        sut = WorktreeService(runner: runner, root: main)
    }

    func testListWithOnlyMain() async throws {
        let list = try await sut.list()
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].path, main)
        XCTAssertEqual(list[0].branchName, "main")
        XCTAssertTrue(list[0].isMain)
        XCTAssertFalse(list[0].isDetached)
        XCTAssertFalse(list[0].isLocked)
        let head = try await git(["rev-parse", "HEAD"], in: main)
        XCTAssertEqual(list[0].head, head)
    }

    func testAddNewBranchAndExistingBranch() async throws {
        let feature = path("sample-shop 機能")   // 空白と日本語を含む場所
        try await sut.add(path: feature, newBranch: "feature/cart")
        try await git(["branch", "topic"], in: main)
        let topic = path("sample-shop-topic")
        try await sut.add(path: topic, existingBranch: "topic")

        let list = try await sut.list()
        XCTAssertEqual(list.map(\.path), [main, feature, topic])
        XCTAssertEqual(list.map(\.branchName), ["main", "feature/cart", "topic"])
        XCTAssertEqual(list.map(\.isMain), [true, false, false])
        XCTAssertTrue(exists(feature + "/README.md"))
        let currentBranch = try await git(["branch", "--show-current"], in: feature)
        XCTAssertEqual(currentBranch, "feature/cart")
    }

    func testAddNewBranchFromStartPoint() async throws {
        let first = try await git(["rev-parse", "HEAD"], in: main)
        try write("later.txt", "x\n", in: main)
        try await commitAll("later", in: main)
        let dir = path("sample-shop-old")
        try await sut.add(path: dir, newBranch: "hotfix", startPoint: first)
        let item = try await XCTUnwrapAsync(try await sut.list().last)
        XCTAssertEqual(item.head, first)
        XCTAssertEqual(item.branchName, "hotfix")
        XCTAssertFalse(exists(dir + "/later.txt"))
    }

    func testAddFailsForBranchCheckedOutElsewhere() async throws {
        do {
            try await sut.add(path: path("dup"), existingBranch: "main")
            XCTFail("使用中のブランチなので失敗するはず")
        } catch {
            XCTAssertTrue(error is GitError)
        }
    }

    func testLockAndUnlock() async throws {
        let dir = path("sample-shop-lock")
        try await sut.add(path: dir, newBranch: "lock-me")

        try await sut.lock(path: dir, reason: "USB に置いている")
        var item = try await XCTUnwrapAsync(try await sut.list().last)
        XCTAssertTrue(item.isLocked)
        XCTAssertEqual(item.lockReason, "USB に置いている")

        // ロック中は削除できない。
        do {
            try await sut.remove(path: dir, force: true)
            XCTFail("ロック中なので失敗するはず")
        } catch {
            XCTAssertTrue(error is GitError)
        }
        XCTAssertTrue(exists(dir))

        try await sut.unlock(path: dir)
        item = try await XCTUnwrapAsync(try await sut.list().last)
        XCTAssertFalse(item.isLocked)
        XCTAssertNil(item.lockReason)

        try await sut.lock(path: dir)
        item = try await XCTUnwrapAsync(try await sut.list().last)
        XCTAssertTrue(item.isLocked)
        XCTAssertNil(item.lockReason)
    }

    func testRemoveCleanAndDirty() async throws {
        let clean = path("wt-clean")
        let dirty = path("wt-dirty")
        try await sut.add(path: clean, newBranch: "b-clean")
        try await sut.add(path: dirty, newBranch: "b-dirty")
        try write("scratch.txt", "x\n", in: dirty)

        try await sut.remove(path: clean)
        XCTAssertFalse(exists(clean))

        do {
            try await sut.remove(path: dirty)
            XCTFail("未追跡のファイルがあるので失敗するはず")
        } catch {
            XCTAssertTrue(error is GitError)
        }
        XCTAssertTrue(exists(dirty))
        try await sut.remove(path: dirty, force: true)
        XCTAssertFalse(exists(dirty))
        let list = try await sut.list()
        XCTAssertEqual(list.map(\.path), [main])
    }

    func testPruneRemovesStaleRegistration() async throws {
        let dir = path("wt-gone")
        try await sut.add(path: dir, newBranch: "b-gone")
        try FileManager.default.removeItem(atPath: dir)

        var list = try await sut.list()
        XCTAssertEqual(list.count, 2)
        XCTAssertTrue(list[1].isPrunable)

        try await sut.prune()
        list = try await sut.list()
        XCTAssertEqual(list.map(\.path), [main])
    }

    func testListFromInsideAnotherWorktree() async throws {
        let dir = path("wt-other")
        try await sut.add(path: dir, newBranch: "b-other")
        let fromOther = try await WorktreeService(runner: runner, root: dir).list()
        XCTAssertEqual(fromOther.map(\.path), [main, dir])
        XCTAssertEqual(fromOther.map(\.isMain), [true, false])
    }
}

// MARK: - Git LFS

final class StructureLFSIntegrationTests: StructureIntegrationTestCase {
    private var repo = ""
    private var sut: LFSService!
    private var lfsAvailable = false

    override func setUp() async throws {
        try await super.setUp()
        repo = path("sample-assets")
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        try await runner.run(["init", "-b", "main"], in: repo)
        sut = LFSService(runner: runner, root: repo)
        lfsAvailable = try await sut.availability().isAvailable
    }

    private func requireLFS() throws {
        if !lfsAvailable { throw XCTSkip("この環境には git-lfs が入っていないため、LFS の統合テストは行わない") }
    }

    /// リポジトリに LFS を有効にして、`*.psd` を追跡し、1 ファイルをコミットする。
    private func prepareTrackedFile() async throws {
        try await git(["lfs", "install", "--local"], in: repo)
        try await sut.track(pattern: "*.psd")
        try write("art/ロゴ 原画.psd", "hello\n", in: repo)
        try await commitAll("add psd", in: repo)
    }

    func testAvailabilityReportsUnavailableWithoutThrowing() async throws {
        // git-lfs を見つけられない環境を作る（実行用フォルダも PATH も空）。入っているかどうかに関わらず確かめられる。
        let empty = path("empty-bin")
        try FileManager.default.createDirectory(atPath: empty, withIntermediateDirectories: true)
        var environment = runner.baseEnvironment
        environment["PATH"] = empty
        environment["GIT_EXEC_PATH"] = empty
        let bare = LFSService(runner: GitRunner(gitPath: runner.gitPath, environment: environment), root: repo)
        let availability = try await bare.availability()
        guard case .unavailable(let reason) = availability else {
            return XCTFail("使えないはず: \(availability)")
        }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertFalse(availability.isAvailable)
    }

    func testAvailabilityRethrowsWhenGitCannotLaunch() async throws {
        let broken = LFSService(runner: GitRunner(gitPath: path("no-such-git"), environment: [:]), root: repo)
        do {
            _ = try await broken.availability()
            XCTFail("git を起動できないので失敗するはず")
        } catch let error as GitError {
            XCTAssertEqual(error.kind, .launchFailed)
        }
    }

    func testAvailableReportsVersion() async throws {
        try requireLFS()
        let availability = try await sut.availability()
        guard case .available(let version) = availability else { return XCTFail("使えるはず") }
        XCTAssertTrue(version.hasPrefix("git-lfs/"), version)
    }

    func testTrackAndListPatterns() async throws {
        try requireLFS()
        var patterns = try await sut.trackedPatterns()
        XCTAssertEqual(patterns, [])
        try await sut.track(pattern: "*.psd")
        try await sut.track(pattern: "assets/*.bin")
        patterns = try await sut.trackedPatterns()
        XCTAssertEqual(patterns.map(\.pattern), ["*.psd", "assets/*.bin"])
        XCTAssertEqual(patterns.map(\.source), [".gitattributes", ".gitattributes"])
        XCTAssertEqual(patterns.map(\.isExcluded), [false, false])
        let attributes = try read(".gitattributes", in: repo)
        XCTAssertTrue(attributes.contains("*.psd filter=lfs"), attributes)
    }

    func testFilesListsCheckedOutContent() async throws {
        try requireLFS()
        let none = try await sut.files()
        XCTAssertEqual(none, [])
        try await prepareTrackedFile()
        let files = try await sut.files()
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files[0].path, "art/ロゴ 原画.psd")
        XCTAssertEqual(files[0].size, 6)
        XCTAssertTrue(files[0].isCheckedOut)
        XCTAssertTrue(files[0].isDownloaded)
        XCTAssertEqual(files[0].oid.count, 64)
    }

    func testPointerStateAndPull() async throws {
        try requireLFS()
        try await prepareTrackedFile()
        // 実体を取得せずに複製する（ポインタのまま残る）。
        var environment = runner.baseEnvironment
        environment["GIT_LFS_SKIP_SMUDGE"] = "1"
        let skipRunner = GitRunner(gitPath: runner.gitPath, environment: environment)
        let clone = path("sample-assets-clone")
        try await skipRunner.run(["clone", "-q", repo, clone], in: base)
        try await git(["lfs", "install", "--local"], in: clone)
        let cloneService = LFSService(runner: runner, root: clone)

        // 作業ツリーのファイルはポインタ。
        let pointerData = try Data(contentsOf: URL(fileURLWithPath: clone + "/art/ロゴ 原画.psd"))
        let pointer = try XCTUnwrap(LFSPointer.parse(pointerData))
        XCTAssertEqual(pointer.size, 6)
        var files = try await cloneService.files()
        XCTAssertEqual(files.count, 1)
        XCTAssertFalse(files[0].isCheckedOut)
        XCTAssertFalse(files[0].isDownloaded)
        XCTAssertEqual(files[0].oid, pointer.oid)

        // パスを指定して取得する。
        try await cloneService.pull(paths: ["art/ロゴ 原画.psd"])
        files = try await cloneService.files()
        XCTAssertTrue(files[0].isCheckedOut)
        XCTAssertTrue(files[0].isDownloaded)
        XCTAssertEqual(try read("art/ロゴ 原画.psd", in: clone), "hello\n")
        XCTAssertNil(LFSPointer.parse(try Data(contentsOf: URL(fileURLWithPath: clone + "/art/ロゴ 原画.psd"))))
    }

    /// パスを指定した取得が、名前の種類（英数字だけ・空白入り・日本語）によらず効くこと。
    func testPullByPathWorksForDifferentKindsOfNames() async throws {
        try requireLFS()
        try await git(["lfs", "install", "--local"], in: repo)
        try await sut.track(pattern: "*.psd")
        // 以前は名前で絞る指定を使っていて、濁点つきの名前（macOS）とカンマ入りの名前を扱えなかった。
        let names = ["art/logo.psd", "art/logo two.psd", "art/ロゴ.psd", "art/原画.psd", "art/a,b.psd"]
        for name in names { try write(name, "hello \(name)\n", in: repo) }
        try await commitAll("add psd files", in: repo)

        var environment = runner.baseEnvironment
        environment["GIT_LFS_SKIP_SMUDGE"] = "1"
        let clone = path("sample-assets-names")
        try await GitRunner(gitPath: runner.gitPath, environment: environment).run(["clone", "-q", repo, clone], in: base)
        try await git(["lfs", "install", "--local"], in: clone)
        let cloneService = LFSService(runner: runner, root: clone)
        for name in names {
            try await cloneService.pull(paths: [name])
            let data = try Data(contentsOf: URL(fileURLWithPath: clone + "/" + name))
            XCTAssertNil(LFSPointer.parse(data), "実体になっていない: \(name)")
            XCTAssertEqual(String(decoding: data, as: UTF8.self), "hello \(name)\n")
        }
        // 指定していないファイルには触らないこと、置き換え後も git から見て変更なしであること。
        let status = try await runner.run(["status", "--porcelain"], in: clone, readOnly: true)
        XCTAssertEqual(String(decoding: status.stdout, as: UTF8.self), "")
        // すでに実体のファイルにもう一度実行しても何も起きない。
        try await cloneService.pull(paths: [names[0]])
        try await cloneService.fetch(paths: [names[0]])
    }

    func testFetchOnlyDownloadsWithoutCheckout() async throws {
        try requireLFS()
        try await prepareTrackedFile()
        var environment = runner.baseEnvironment
        environment["GIT_LFS_SKIP_SMUDGE"] = "1"
        let clone = path("sample-assets-clone")
        try await GitRunner(gitPath: runner.gitPath, environment: environment).run(["clone", "-q", repo, clone], in: base)
        try await git(["lfs", "install", "--local"], in: clone)
        let cloneService = LFSService(runner: runner, root: clone)

        try await cloneService.fetch()
        let files = try await cloneService.files()
        XCTAssertTrue(files[0].isDownloaded)
        XCTAssertFalse(files[0].isCheckedOut)
    }

}

/// 非同期の式の結果が nil でないことを確かめて取り出す。
private func XCTUnwrapAsync<T>(
    _ expression: @autoclosure () async throws -> T?, file: StaticString = #filePath, line: UInt = #line
) async throws -> T {
    let value = try await expression()
    return try XCTUnwrap(value, file: file, line: line)
}
