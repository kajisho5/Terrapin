import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// git が動かすフックの一覧（Issue #88）の判定（git を呼ばない部分）。名前はすべて架空。
final class GitHooksInventoryLogicTests: XCTestCase {
    private typealias File = GitHooksInventory.File
    private let directory = "/work/sample-shop/.git/hooks"

    func testCatalogCoversTheDocumentedHooks() {
        // git の文書（githooks）に載っているフックは 28 種類。
        XCTAssertEqual(GitHookCatalog.clientHooks.count + GitHookCatalog.serverHooks.count, 28)
        XCTAssertEqual(Set(GitHookCatalog.clientHooks + GitHookCatalog.serverHooks).count, 28, "同じ名前が 2 回ある")
        for event in GitHookCatalog.clientHooks {
            XCTAssertNotNil(GitHookCatalog.timing(for: event), "\(event) の「いつ動くか」がない")
        }
        for event in GitHookCatalog.serverHooks + ["pre-commit.sample", "check.sh"] {
            XCTAssertNil(GitHookCatalog.timing(for: event), "\(event) は手元の操作では動かない")
        }
    }

    func testClassifiesByNameAndExecutableBit() {
        let result = GitHooksInventory.classify(
            files: [
                File(name: "pre-push", isExecutable: true),
                File(name: "commit-msg", isExecutable: false),
                File(name: "pre-commit", isExecutable: true),
                File(name: "pre-commit.sample", isExecutable: true),
                File(name: "update.sample", isExecutable: false),
                File(name: "post-receive", isExecutable: true),
                File(name: "update", isExecutable: false),
                File(name: "lint-helper.sh", isExecutable: true),
                File(name: "README", isExecutable: false),
            ],
            directory: directory
        )
        XCTAssertEqual(result.sampleCount, 2)
        // コミットの流れの順、受け取る側、知らない名前（名前の順）。
        XCTAssertEqual(result.entries.map(\.event), [
            "pre-commit", "commit-msg", "pre-push", "update", "post-receive", "README", "lint-helper.sh",
        ])
        XCTAssertEqual(result.entries.map(\.state), [
            .runs, .notExecutable, .runs, .serverSide, .serverSide, .unknownName, .unknownName,
        ])
        XCTAssertEqual(result.entries.first?.path, directory + "/pre-commit")
        XCTAssertTrue(result.entries.allSatisfy { $0.source == .hooksDirectory })
        XCTAssertEqual(result.entries.map(\.id).count, Set(result.entries.map(\.id)).count)
    }

    func testOnlySamples() {
        let result = GitHooksInventory.classify(
            files: [File(name: "pre-commit.sample", isExecutable: true), File(name: "pre-push.sample", isExecutable: true)],
            directory: directory
        )
        XCTAssertEqual(result.sampleCount, 2)
        XCTAssertTrue(result.entries.isEmpty)
    }

    func testConfiguredHooksComeBeforeTheFileOfTheSameEvent() {
        let configured = [
            GitHooksInventory.ConfiguredHook(friendlyName: "linter", event: "pre-commit", scope: "global", isEnabled: true),
            GitHooksInventory.ConfiguredHook(friendlyName: "no-leaks", event: "pre-commit", scope: "local", isEnabled: false),
            GitHooksInventory.ConfiguredHook(friendlyName: "linter", event: "pre-push", scope: "global", isEnabled: true),
            GitHooksInventory.ConfiguredHook(friendlyName: "mirror", event: "post-receive", scope: "local", isEnabled: true),
        ]
        let result = GitHooksInventory.classify(
            files: [File(name: "pre-commit", isExecutable: true), File(name: "pre-push", isExecutable: true)],
            directory: directory, configured: configured, disabledEvents: ["pre-push"]
        )
        XCTAssertEqual(result.entries.map(\.id), [
            "pre-commit-linter", "pre-commit-no-leaks", "pre-commit", "pre-push-linter", "pre-push", "post-receive-mirror",
        ])
        XCTAssertEqual(result.entries.map(\.state), [
            .runs, .disabledByConfig, .runs, .disabledByConfig, .disabledByConfig, .serverSide,
        ])
        XCTAssertEqual(result.entries[0].source, .config(scope: "global", friendlyName: "linter"))
        XCTAssertNil(result.entries[0].path)
    }

    func testNotExecutableWinsOverDisabledEvent() {
        let result = GitHooksInventory.classify(
            files: [File(name: "pre-commit", isExecutable: false)], directory: directory, disabledEvents: ["pre-commit"]
        )
        XCTAssertEqual(result.entries.map(\.state), [.notExecutable])
    }

    func testHookKeyParts() {
        XCTAssertEqual(GitHooksInventory.hookKeyParts("hook.linter.event")?.name, "linter")
        XCTAssertEqual(GitHooksInventory.hookKeyParts("hook.linter.event")?.subkey, "event")
        XCTAssertEqual(GitHooksInventory.hookKeyParts("hook.a.b.command")?.name, "a.b")
        XCTAssertNil(GitHooksInventory.hookKeyParts("hook.jobs"))
        XCTAssertNil(GitHooksInventory.hookKeyParts("core.hookspath"))
    }

    func testParsesConfiguredHooks() {
        let scoped: [(scope: String, key: String, value: String)] = [
            ("global", "hook.linter.event", "pre-commit"),
            ("global", "hook.linter.event", "pre-push"),
            ("global", "hook.linter.command", "~/bin/linter --strict"),
            ("global", "hook.spell.event", "commit-msg"),
            ("global", "hook.spell.command", "~/bin/spell"),
            ("global", "hook.wrapper.event", "mywrapper-start-tests"),
            ("global", "hook.wrapper.command", "~/bin/wrapper"),
            ("global", "hook.jobs", "4"),
            ("local", "hook.spell.enabled", "false"),
            ("local", "hook.no-command.event", "pre-commit"),
            ("local", "hook.linter.command", "/tmp/replaced"),
            ("local", "hook.pre-push.enabled", "false"),
        ]
        let result = GitHooksInventory.configuredHooks(from: scoped, supportsEventSwitch: true)
        XCTAssertEqual(result.hooks, [
            // コマンドは最後の値が効くので、範囲は書き換えた側（local）。
            .init(friendlyName: "linter", event: "pre-commit", scope: "local", isEnabled: true),
            .init(friendlyName: "linter", event: "pre-push", scope: "local", isEnabled: true),
            .init(friendlyName: "spell", event: "commit-msg", scope: "global", isEnabled: false),
        ])
        XCTAssertEqual(result.disabledEvents, ["pre-push"])

        // 出来事ごとの切り替えを知らない git（2.54）では、同じ設定を名前ごとの切り替えとして読む。
        let older = GitHooksInventory.configuredHooks(from: scoped, supportsEventSwitch: false)
        XCTAssertEqual(older.disabledEvents, [])
        XCTAssertEqual(older.hooks.map(\.isEnabled), [true, true, false])
    }

    func testEmptyEventResetsTheList() {
        let result = GitHooksInventory.configuredHooks(
            from: [
                ("system", "hook.linter.event", "pre-commit"),
                ("system", "hook.linter.command", "/usr/local/bin/linter"),
                ("local", "hook.linter.event", ""),
                ("local", "hook.linter.event", "pre-push"),
            ],
            supportsEventSwitch: true
        )
        XCTAssertEqual(result.hooks, [.init(friendlyName: "linter", event: "pre-push", scope: "system", isEnabled: true)])
    }

    func testBooleanValues() {
        for value in ["false", "No", "OFF", "0"] { XCTAssertFalse(GitHooksInventory.isTrue(value), value) }
        for value in ["true", "yes", "on", "1", ""] { XCTAssertTrue(GitHooksInventory.isTrue(value), value) }
    }

    func testLocationText() {
        func inventory(_ directory: String, hooksPath: String? = nil) -> GitHooksInventory {
            GitHooksInventory(
                directory: directory, directoryExists: true, hooksPathValue: hooksPath,
                hooksPathScope: hooksPath == nil ? nil : "local", entries: [], sampleCount: 0
            )
        }
        XCTAssertEqual(inventory("/work/sample-shop/.git/hooks").locationText(root: "/work/sample-shop"), ".git/hooks")
        XCTAssertEqual(inventory("/work/origin-shop.git/hooks").locationText(root: "/work/origin-shop.git"), "hooks")
        // ワークツリーの本体が別の場所にあるときは絶対パス。
        XCTAssertEqual(
            inventory("/work/sample-shop/.git/hooks").locationText(root: "/work/sample-shop-payment"), "/work/sample-shop/.git/hooks"
        )
        // core.hooksPath は、設定に書かれた値のまま。
        XCTAssertEqual(
            inventory("/work/sample-shop/tools/hooks", hooksPath: "tools/hooks").locationText(root: "/work/sample-shop"), "tools/hooks"
        )
    }

    func testNewGitFeaturesAreOptional() {
        XCTAssertFalse(GitFeature.configuredHooks.isRequired)
        XCTAssertFalse(GitFeature.hookEventSwitch.isRequired)
        XCTAssertEqual(GitFeature.configuredHooks.minimumVersion, GitVersion(major: 2, minor: 54))
        XCTAssertEqual(GitFeature.hookEventSwitch.minimumVersion, GitVersion(major: 2, minor: 55))
    }
}

/// 本物のリポジトリで、置き場所の決め方と分類を確かめる。あわせて、一覧を作ってもフックが動かないことを、
/// フックに印のファイルを作らせて確かめる（`RepositoryConfigGuardIntegrationTests` と同じやり方）。
final class GitHooksInventoryIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var repo: RepositoryOperations!
    private var markerDirectory = ""

    override func setUp() async throws {
        sandbox = try GitSandbox()
        repo = try await sandbox.makeRepository("sample-shop")
        try repo.write("README.md", "sample\n")
        _ = try await repo.commit(message: "base", paths: ["README.md"])
        markerDirectory = sandbox.path("marks")
        try FileManager.default.createDirectory(atPath: markerDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    // MARK: - 道具

    /// 比べる 2 つのパスを同じ形にする（Mac の一時フォルダは `/var` と `/private/var` の 2 つの書き方がある）。
    /// 比べるために、パスをシンボリックリンクをたどった形にそろえる（Mac の一時フォルダは `/var` → `/private/var`）。
    /// まだ無いフォルダは、実在するいちばん深い親までをたどり、残りをそのまま付ける
    /// （`resolvingSymlinksInPath` は、実在するかどうかで `/private` の扱いが変わるので使わない）。
    private func same(_ path: String) -> String {
        var existing = URL(fileURLWithPath: path).standardizedFileURL
        var rest: [String] = []
        while existing.path != "/", !FileManager.default.fileExists(atPath: existing.path) {
            rest.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        guard let resolved = realpath(existing.path, nil) else { return path }
        defer { free(resolved) }
        return rest.reduce(String(cString: resolved)) { $0 == "/" ? "/" + $1 : $0 + "/" + $1 }
    }

    /// 動いたら印のファイル（フックの名前）を作るスクリプトを置く。
    private func writeHook(_ name: String, in directory: String, executable: Bool = true) throws {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = directory + "/" + name
        try Data("#!/bin/sh\necho ran >> \"\(markerDirectory)/\(name)\"\n".utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: path)
    }

    private func marks() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: markerDirectory).sorted()
    }

    private func clearMarks() throws {
        for name in try marks() { try FileManager.default.removeItem(atPath: markerDirectory + "/" + name) }
    }

    private func sampleCountOnDisk(_ directory: String) throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: directory).filter { $0.hasSuffix(".sample") }.count
    }

    private func inventory(root: String? = nil, runner: GitRunner? = nil) async throws -> GitHooksInventory {
        try await GitHooksService(runner: runner ?? sandbox.runner).inventory(root: root ?? repo.root)
    }

    // MARK: - 置き場所と分類

    func testFreshRepositoryHasOnlySamples() async throws {
        let hooks = repo.root + "/.git/hooks"
        // git の入れ方によっては見本を置かないので、フォルダだけは用意する。
        try FileManager.default.createDirectory(atPath: hooks, withIntermediateDirectories: true)
        let result = try await inventory()
        XCTAssertEqual(same(result.directory), same(hooks))
        XCTAssertTrue(result.directoryExists)
        XCTAssertNil(result.hooksPathValue)
        XCTAssertNil(result.hooksPathScope)
        XCTAssertEqual(result.entries, [])
        XCTAssertEqual(result.sampleCount, try sampleCountOnDisk(hooks))
    }

    func testClassifiesHooksInTheDefaultDirectory() async throws {
        let hooks = repo.root + "/.git/hooks"
        try writeHook("pre-commit", in: hooks)
        try writeHook("commit-msg", in: hooks, executable: false)
        try writeHook("pre-push", in: hooks)
        try writeHook("post-receive", in: hooks)
        try writeHook("lint-helper.sh", in: hooks)
        try writeHook("pre-rebase.sample", in: hooks)
        try FileManager.default.createDirectory(atPath: hooks + "/pre-commit.d", withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: hooks + "/.DS_Store"))

        let result = try await inventory()
        XCTAssertEqual(result.entries.map(\.event), ["pre-commit", "commit-msg", "pre-push", "post-receive", "lint-helper.sh"])
        XCTAssertEqual(result.entries.map(\.state), [.runs, .notExecutable, .runs, .serverSide, .unknownName])
        XCTAssertEqual(result.entries.first?.path.map(same), same(hooks + "/pre-commit"))
        XCTAssertEqual(result.sampleCount, try sampleCountOnDisk(hooks))
        XCTAssertGreaterThanOrEqual(result.sampleCount, 1)
    }

    /// 分類が git の動きと合っていること: 実行権のあるフックは動き、ないフックは動かない。
    func testClassificationMatchesWhatGitRuns() async throws {
        let hooks = repo.root + "/.git/hooks"
        try writeHook("pre-commit", in: hooks)
        try writeHook("commit-msg", in: hooks, executable: false)
        let result = try await inventory()
        XCTAssertEqual(result.entries.map(\.state), [.runs, .notExecutable])
        XCTAssertEqual(try marks(), [], "一覧を作っただけでフックが動いた")

        try repo.write("notes.txt", "note\n")
        _ = try await repo.commit(message: "notes", paths: ["notes.txt"])
        XCTAssertEqual(try marks(), ["pre-commit"])
    }

    func testAbsoluteHooksPathReplacesTheDefaultDirectory() async throws {
        try writeHook("pre-commit", in: repo.root + "/.git/hooks")
        let shared = sandbox.path("shared-hooks")
        try writeHook("pre-push", in: shared)
        try await repo.output(["config", "core.hooksPath", shared])

        let result = try await inventory()
        XCTAssertEqual(same(result.directory), same(shared))
        XCTAssertEqual(result.hooksPathValue, shared)
        XCTAssertEqual(result.hooksPathScope, "local")
        // `.git/hooks` のフックは使われない。
        XCTAssertEqual(result.entries.map(\.event), ["pre-push"])
        XCTAssertEqual(result.sampleCount, 0)
    }

    func testRelativeHooksPathIsResolvedFromTheWorkingTree() async throws {
        try writeHook("pre-commit", in: repo.root + "/tools/hooks")
        try await repo.output(["config", "core.hooksPath", "tools/hooks"])

        let result = try await inventory()
        XCTAssertEqual(same(result.directory), same(repo.root + "/tools/hooks"))
        XCTAssertEqual(result.hooksPathValue, "tools/hooks")
        XCTAssertEqual(result.entries.map(\.state), [.runs])

        // git も同じフォルダのフックを動かす。
        try repo.write("notes.txt", "note\n")
        _ = try await repo.commit(message: "notes", paths: ["notes.txt"])
        XCTAssertEqual(try marks(), ["pre-commit"])
    }

    func testHooksPathScopeIsReported() async throws {
        let shared = sandbox.path("user-hooks")
        try writeHook("commit-msg", in: shared, executable: false)
        let globalConfig = sandbox.path("global.gitconfig")
        try Data("[core]\n\thooksPath = \(shared)\n".utf8).write(to: URL(fileURLWithPath: globalConfig))
        let runner = sandbox.runner(adding: ["GIT_CONFIG_GLOBAL": globalConfig])

        let result = try await inventory(runner: runner)
        XCTAssertEqual(result.hooksPathScope, "global")
        XCTAssertEqual(result.entries.map(\.state), [.notExecutable])

        // リポジトリの設定が後から効く。
        let local = sandbox.path("local-hooks")
        try await repo.output(["config", "core.hooksPath", local])
        let overridden = try await inventory(runner: runner)
        XCTAssertEqual(overridden.hooksPathScope, "local")
        XCTAssertEqual(same(overridden.directory), same(local))
        XCTAssertFalse(overridden.directoryExists, "まだ作っていないフォルダ")
        XCTAssertEqual(overridden.entries, [])
        XCTAssertEqual(overridden.sampleCount, 0)
    }

    func testBareRepository() async throws {
        let bare = try await sandbox.makeBareRepository("origin-shop.git")
        try writeHook("post-receive", in: bare + "/hooks")
        try writeHook("pre-push", in: bare + "/hooks")
        let result = try await inventory(root: bare)
        XCTAssertEqual(same(result.directory), same(bare + "/hooks"))
        XCTAssertEqual(result.entries.map(\.event), ["pre-push", "post-receive"])
        XCTAssertEqual(result.entries.map(\.state), [.runs, .serverSide])
    }

    func testLinkedWorktreeUsesTheSharedDirectory() async throws {
        try writeHook("pre-commit", in: repo.root + "/.git/hooks")
        let worktree = sandbox.path("sample-shop-payment")
        try await repo.output(["worktree", "add", "-b", "feature/payment", worktree])

        let shared = try await inventory(root: worktree)
        XCTAssertEqual(same(shared.directory), same(repo.root + "/.git/hooks"))
        XCTAssertEqual(shared.entries.map(\.event), ["pre-commit"])

        // 相対の core.hooksPath は、それぞれの作業フォルダを起点にする。
        try await repo.output(["config", "core.hooksPath", "tools/hooks"])
        try writeHook("pre-push", in: worktree + "/tools/hooks")
        let relative = try await inventory(root: worktree)
        XCTAssertEqual(same(relative.directory), same(worktree + "/tools/hooks"))
        XCTAssertEqual(relative.entries.map(\.event), ["pre-push"])
        let main = try await inventory()
        XCTAssertEqual(same(main.directory), same(repo.root + "/tools/hooks"))
        XCTAssertFalse(main.directoryExists)
    }

    // MARK: - 一覧を作ってもフックを動かさない

    func testReadingNeverRunsHooksOrConfiguredPrograms() async throws {
        let hooks = sandbox.path("shared-hooks")
        // 参照や索引に触れると動くフックと、状態の読み取りで動くファイル監視のフック。
        for name in ["pre-commit", "reference-transaction", "post-index-change", "post-checkout", "fsmonitor-watchman"] {
            try writeHook(name, in: hooks)
        }
        try await repo.output(["config", "core.hooksPath", hooks])
        try await repo.output(["config", "core.fsmonitor", hooks + "/fsmonitor-watchman"])
        try clearMarks()

        let result = try await inventory()
        XCTAssertEqual(result.entries.count, 5)
        XCTAssertTrue(result.entries.allSatisfy { $0.state == .runs })
        XCTAssertEqual(try marks(), [], "一覧を作っただけでフックが動いた")
    }

    /// 設定で書いたフック（Git 2.54 以降）。古い git では飛ばす。
    func testConfiguredHooksAreListedWithoutRunning() async throws {
        let versionText = String(decoding: try await sandbox.runner.run(["version"], in: repo.root, readOnly: true).stdout, as: UTF8.self)
        let version = try XCTUnwrap(GitVersion(parsing: versionText))
        guard version.supports(.configuredHooks) else {
            throw XCTSkip("設定で書くフックは Git 2.54 から（この git は \(version)）")
        }
        try writeHook("linter", in: sandbox.path("tools"))
        try writeHook("pre-commit", in: repo.root + "/.git/hooks")
        try await repo.output(["config", "hook.linter.command", sandbox.path("tools") + "/linter"])
        try await repo.output(["config", "--add", "hook.linter.event", "pre-commit"])
        try await repo.output(["config", "hook.spell.command", sandbox.path("tools") + "/linter"])
        try await repo.output(["config", "--add", "hook.spell.event", "commit-msg"])
        try await repo.output(["config", "hook.spell.enabled", "false"])
        try clearMarks()

        let result = try await inventory()
        XCTAssertEqual(result.entries.map(\.id), ["pre-commit-linter", "pre-commit", "commit-msg-spell"])
        XCTAssertEqual(result.entries.map(\.state), [.runs, .runs, .disabledByConfig])
        XCTAssertEqual(result.entries.first?.source, .config(scope: "local", friendlyName: "linter"))
        XCTAssertEqual(try marks(), [], "一覧を作っただけでフックが動いた")

        // git も同じものを動かす（止めた spell は動かない。linter と置き場所の pre-commit が動く）。
        try repo.write("notes.txt", "note\n")
        _ = try await repo.commit(message: "notes", paths: ["notes.txt"])
        XCTAssertEqual(try marks(), ["linter", "pre-commit"])
    }
}
