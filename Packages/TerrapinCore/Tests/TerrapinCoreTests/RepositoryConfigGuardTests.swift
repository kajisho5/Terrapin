import XCTest
@testable import TerrapinCore

/// 自動の読み取りで、リポジトリの設定に書かれたプログラムを動かさない決まり（git を呼ばない部分）。
final class RepositoryConfigGuardLogicTests: XCTestCase {
    func testFilterName() {
        XCTAssertEqual(RepositoryConfigGuard.filterName("filter.lfs.clean"), "lfs")
        XCTAssertEqual(RepositoryConfigGuard.filterName("filter.a.b.process"), "a.b")
        XCTAssertEqual(RepositoryConfigGuard.filterName("filter.Sample.required"), "Sample")
        XCTAssertNil(RepositoryConfigGuard.filterName("filter..clean"))
        XCTAssertNil(RepositoryConfigGuard.filterName("core.fsmonitor"))
        XCTAssertNil(RepositoryConfigGuard.filterName("filter.x.other"))
    }

    func testParseEntries() {
        let scoped = Data("local\0core.fsmonitor\n/tmp/hook a\0global\0filter.lfs.required\0".utf8)
        let entries = RepositoryConfigGuard.parseEntries(scoped, scoped: true)
        XCTAssertEqual(entries.map(\.scope), ["local", "global"])
        XCTAssertEqual(entries.map(\.key), ["core.fsmonitor", "filter.lfs.required"])
        XCTAssertEqual(entries.map(\.value), ["/tmp/hook a", ""])
        let plain = RepositoryConfigGuard.parseEntries(Data("filter.x.clean\nrun %f\0".utf8), scoped: false)
        XCTAssertEqual(plain.first?.key, "filter.x.clean")
        XCTAssertEqual(plain.first?.value, "run %f")
    }

    func testLocalHookIsDisabledButBuiltinIsKept() throws {
        let hook = try RepositoryConfigGuard.settings(scoped: [("local", "core.fsmonitor", "/tmp/hook")], submodules: [])
        XCTAssertEqual(hook.overrideArguments, ["-c", "core.fsmonitor=false"])
        XCTAssertEqual(hook.entries, [.init(key: "core.fsmonitor", value: "/tmp/hook", location: "local")])

        for value in ["true", "false", "1", "yes"] {
            let builtin = try RepositoryConfigGuard.settings(scoped: [("local", "core.fsmonitor", value)], submodules: [])
            XCTAssertEqual(builtin, .none, "真偽値の \(value) は組み込みの監視なので触らない")
        }
        // 利用者自身の範囲（global）のフックは使う。
        let global = try RepositoryConfigGuard.settings(scoped: [("global", "core.fsmonitor", "/usr/local/bin/watch")], submodules: [])
        XCTAssertEqual(global, .none)
        // 最後に効く値が worktree の true なら、local のフックは使われないので止めない（見つかったことは知らせる）。
        let overridden = try RepositoryConfigGuard.settings(
            scoped: [("local", "core.fsmonitor", "/tmp/hook"), ("worktree", "core.fsmonitor", "true")], submodules: []
        )
        XCTAssertEqual(overridden.overrideArguments, [])
        XCTAssertEqual(overridden.entries.count, 1)
    }

    func testFiltersAreBlankedOrRestoredToTrustedValues() throws {
        let settings = try RepositoryConfigGuard.settings(
            scoped: [
                ("global", "filter.lfs.process", "git-lfs filter-process"),
                ("global", "filter.lfs.required", "true"),
                ("local", "filter.lfs.process", "/tmp/evil"),
                ("local", "filter.Sample.clean", "/tmp/clean %f"),
            ],
            submodules: []
        )
        // 書き換えられた項目だけを、利用者自身の値か空に戻す（空の process は clean も止めてしまうので、書かれていない項目は触らない）。
        XCTAssertEqual(settings.overrideArguments, [
            "-c", "filter.lfs.process=git-lfs filter-process", "-c", "filter.lfs.required=true",
            "-c", "filter.Sample.clean=", "-c", "filter.Sample.required=false",
        ])
        XCTAssertEqual(settings.entries.map(\.key), ["filter.lfs.process", "filter.Sample.clean"])
        // `required` だけはプログラムではないので、それだけなら何もしない。
        let requiredOnly = try RepositoryConfigGuard.settings(scoped: [("local", "filter.x.required", "true")], submodules: [])
        XCTAssertEqual(requiredOnly, .none)
    }

    func testSubmoduleSettingsAreIncluded() throws {
        let settings = try RepositoryConfigGuard.settings(
            scoped: [("local", "core.fsmonitor", "true")],
            submodules: [("/x/.git/modules/lib/config", [("core.fsmonitor", "/tmp/hook"), ("filter.s.smudge", "/tmp/s")])]
        )
        XCTAssertEqual(settings.overrideArguments, [
            "-c", "core.fsmonitor=false",
            "-c", "filter.s.smudge=", "-c", "filter.s.required=false",
        ])
        XCTAssertEqual(settings.entries.map(\.location), ["/x/.git/modules/lib/config", "/x/.git/modules/lib/config"])
    }

    func testFilterNameWithEqualsSignStopsReading() {
        XCTAssertThrowsError(try RepositoryConfigGuard.settings(scoped: [("local", "filter.a=b.clean", "/tmp/x")], submodules: [])) { error in
            XCTAssertEqual(error as? RepositoryConfigGuardError, .filterNameCannotBeOverridden("a=b"))
        }
    }
}

/// 本物のリポジトリで、自動の読み取りの道（`StatusService` と `RepositoryConfigGuard`）が設定のプログラムを動かさないことを、
/// プログラムに印のファイルを作らせて確かめる。
final class RepositoryConfigGuardIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var repo: RepositoryOperations!
    private var markerDirectory = ""
    private var program = ""

    override func setUp() async throws {
        sandbox = try GitSandbox()
        repo = try await sandbox.makeRepository("sample-shop")
        try repo.write("README.md", "sample\n")
        try repo.write("notes.txt", "note\n")
        _ = try await repo.commit(message: "base", paths: ["README.md", "notes.txt"])
        markerDirectory = sandbox.path("marks")
        try FileManager.default.createDirectory(atPath: markerDirectory, withIntermediateDirectories: true)
        // 引数 1 の名前で印のファイルを作り、標準入力はそのまま返す（フィルターとして使っても中身を壊さない）。
        program = sandbox.path("mark-program")
        try Data("#!/bin/sh\necho \"$*\" >> \"\(markerDirectory)/$1\"\ncat\n".utf8).write(to: URL(fileURLWithPath: program))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program)
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private func ran(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: markerDirectory + "/" + name)
    }

    private func clearMarks() throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: markerDirectory) {
            try FileManager.default.removeItem(atPath: markerDirectory + "/" + name)
        }
    }

    /// 中身は同じで時刻だけ変える（git は中身を確かめ直すので、フィルターが動く条件になる）。
    private func touch(_ relativePath: String, in root: String? = nil) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: 120)], ofItemAtPath: (root ?? repo.root) + "/" + relativePath
        )
    }

    /// 自動の読み取りの道で状態を読む（Finder のバッジと同じ: 無視のファイルを集める読み方と、集めない読み方の両方）。
    @discardableResult
    private func readAutomatically(guard configGuard: RepositoryConfigGuard, runner: GitRunner? = nil) async throws -> RepoSnapshot {
        let runner = runner ?? sandbox.runner
        _ = try await StatusService(runner: runner, includeIgnored: false, configGuard: configGuard).snapshot(root: repo.root)
        return try await StatusService(runner: runner, trackedFileCache: TrackedFileCache(), configGuard: configGuard)
            .snapshot(root: repo.root)
    }

    // MARK: - core.fsmonitor

    func testFSMonitorHookRunsWithoutGuardButNotOnAutomaticPath() async throws {
        try await repo.output(["config", "core.fsmonitor", "\(program) fsmonitor"])

        // まず事実: 守りが無ければ、--no-optional-locks の git status でもフックが動く。
        _ = try await StatusService(runner: sandbox.runner).snapshot(root: repo.root)
        XCTAssertTrue(ran("fsmonitor"), "前提: リポジトリの設定の fsmonitor のフックが git status で動くこと")
        try clearMarks()

        let configGuard = RepositoryConfigGuard()
        try await readAutomatically(guard: configGuard)
        XCTAssertFalse(ran("fsmonitor"), "自動の読み取りでフックが動いた")
        let found = try await configGuard.inspect(root: repo.root, runner: sandbox.runner)
        XCTAssertEqual(found.entries.map(\.key), ["core.fsmonitor"])
    }

    func testTrustedRepositoryRunsFSMonitorHook() async throws {
        try await repo.output(["config", "core.fsmonitor", "\(program) fsmonitor"])
        let configGuard = RepositoryConfigGuard(trustedRoots: [repo.root])
        try await readAutomatically(guard: configGuard)
        XCTAssertTrue(ran("fsmonitor"), "信頼したリポジトリでは、利用者の選んだ監視のフックを使うはず")

        try clearMarks()
        await configGuard.setTrustedRoots([])
        try await readAutomatically(guard: configGuard)
        XCTAssertFalse(ran("fsmonitor"), "信頼をやめたあとも動いた")
    }

    func testIncludedAndWorktreeConfigHooksAreDisabled() async throws {
        let included = sandbox.path("included.gitconfig")
        try Data("[core]\n\tfsmonitor = \(program) included\n".utf8).write(to: URL(fileURLWithPath: included))
        try await repo.output(["config", "include.path", included])
        try await readAutomatically(guard: RepositoryConfigGuard())
        XCTAssertFalse(ran("included"), "include.path で読ませたフックが動いた")

        try await repo.output(["config", "--unset", "include.path"])
        try await repo.output(["config", "extensions.worktreeConfig", "true"])
        try await repo.output(["config", "--worktree", "core.fsmonitor", "\(program) worktree"])
        try await readAutomatically(guard: RepositoryConfigGuard())
        XCTAssertFalse(ran("worktree"), "config.worktree のフックが動いた")
    }

    func testBuiltinFSMonitorSettingIsUntouched() async throws {
        try await repo.output(["config", "core.fsmonitor", "true"])
        let configGuard = RepositoryConfigGuard()
        let arguments = try await configGuard.overrideArguments(root: repo.root, runner: sandbox.runner)
        XCTAssertEqual(arguments, [], "組み込みの監視（true）を上書きしてはいけない")
        let snapshot = try await readAutomatically(guard: configGuard)
        XCTAssertEqual(snapshot.branch, "main")
        let value = try await repo.output(["config", "--get", "core.fsmonitor"])
        XCTAssertEqual(value, "true", "設定そのものは変えない")
    }

    // MARK: - フィルター

    func testCleanAndProcessFiltersDoNotRunOnAutomaticPath() async throws {
        let attributes = repo.root + "/.git/info/attributes"
        try Data("*.txt filter=sample\n*.md filter=multi\n".utf8).write(to: URL(fileURLWithPath: attributes))
        try await repo.output(["config", "filter.sample.clean", "\(program) clean"])
        try await repo.output(["config", "filter.sample.required", "true"])
        try await repo.output(["config", "filter.multi.process", "\(program) process"])
        try touch("notes.txt")
        try touch("README.md")

        _ = try await StatusService(runner: sandbox.runner).snapshot(root: repo.root)
        XCTAssertTrue(ran("clean"), "前提: clean のフィルターが git status で動くこと")
        XCTAssertTrue(ran("process"), "前提: process のフィルターが git status で動くこと")
        try clearMarks()
        try touch("notes.txt")
        try touch("README.md")

        let snapshot = try await readAutomatically(guard: RepositoryConfigGuard())
        XCTAssertFalse(ran("clean"), "自動の読み取りで clean のフィルターが動いた")
        XCTAssertFalse(ran("process"), "自動の読み取りで process のフィルターが動いた")
        // 中身は同じなので、フィルターを使わなくても変更なしと読める。
        XCTAssertFalse(snapshot.hasChanges)
    }

    func testTrustedGlobalFilterKeepsWorking() async throws {
        // 利用者自身の global の設定のフィルター（git lfs install が書く形）は、リポジトリが同じ名前を書き換えても使う。
        let global = sandbox.path("global.gitconfig")
        try Data("[filter \"sample\"]\n\tclean = \(program) trusted\n".utf8).write(to: URL(fileURLWithPath: global))
        let runner = sandbox.runner(adding: ["GIT_CONFIG_GLOBAL": global])
        try Data("*.txt filter=sample\n".utf8).write(to: URL(fileURLWithPath: repo.root + "/.git/info/attributes"))
        try await repo.output(["config", "filter.sample.clean", "\(program) local"])
        try touch("notes.txt")

        try await readAutomatically(guard: RepositoryConfigGuard(), runner: runner)
        XCTAssertFalse(ran("local"), "リポジトリの設定のフィルターが動いた")
        XCTAssertTrue(ran("trusted"), "利用者自身の global のフィルターまで止まった")
    }

    // MARK: - サブモジュール

    func testSubmoduleHookAndFilterAreDisabled() async throws {
        let library = try await sandbox.makeRepository("sample-lib")
        try library.write("lib.txt", "v1\n")
        _ = try await library.commit(message: "lib", paths: ["lib.txt"])
        try await repo.output(["-c", "protocol.file.allow=always", "submodule", "add", "-q", library.root, "vendor/lib"])
        try await repo.output(["commit", "-qm", "add submodule"])
        let inner = repo.root + "/vendor/lib"
        let innerRepo = RepositoryOperations(runner: sandbox.runner, root: inner)
        try await innerRepo.output(["config", "core.fsmonitor", "\(program) subfsmonitor"])
        try await innerRepo.output(["config", "filter.inner.clean", "\(program) subclean"])
        let innerGitDir = try await innerRepo.output(["rev-parse", "--absolute-git-dir"])
        try Data("*.txt filter=inner\n".utf8).write(to: URL(fileURLWithPath: innerGitDir + "/info/attributes"))
        try touch("lib.txt", in: inner)

        _ = try await StatusService(runner: sandbox.runner).snapshot(root: repo.root)
        XCTAssertTrue(ran("subfsmonitor"), "前提: サブモジュールの設定のフックが親の git status で動くこと")
        XCTAssertTrue(ran("subclean"), "前提: サブモジュールの設定のフィルターが親の git status で動くこと")
        try clearMarks()
        try touch("lib.txt", in: inner)

        let configGuard = RepositoryConfigGuard()
        try await readAutomatically(guard: configGuard)
        XCTAssertFalse(ran("subfsmonitor"), "自動の読み取りでサブモジュールのフックが動いた")
        XCTAssertFalse(ran("subclean"), "自動の読み取りでサブモジュールのフィルターが動いた")
        let found = try await configGuard.inspect(root: repo.root, runner: sandbox.runner)
        XCTAssertEqual(Set(found.entries.map(\.key)), ["core.fsmonitor", "filter.inner.clean"])
    }

    // MARK: - 何も無いリポジトリ

    func testPlainRepositoryNeedsNoOverride() async throws {
        let configGuard = RepositoryConfigGuard()
        let found = try await configGuard.inspect(root: repo.root, runner: sandbox.runner)
        XCTAssertEqual(found, .none)
        let arguments = try await configGuard.overrideArguments(root: repo.root, runner: sandbox.runner)
        XCTAssertEqual(arguments, [])
    }
}
