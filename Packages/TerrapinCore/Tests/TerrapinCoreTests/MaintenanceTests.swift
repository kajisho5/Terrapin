import XCTest
@testable import TerrapinCore

/// 定期的な手入れ（`git maintenance`）の登録・解除。Issue #91。名前はすべて架空。
///
/// 実行機の本物の設定と launchd には触れない:
/// - 利用者の設定（global）は `GIT_CONFIG_GLOBAL` で一時ファイルにする。
/// - launchctl は、git の公式のテストと同じ `GIT_TEST_MAINT_SCHEDULER="launchctl:<代わりのコマンド>"` で、
///   引数を書き留めるだけのスクリプトに置き換える（t/t7900-maintenance.sh）。
/// - plist の置き場所（`~/Library/LaunchAgents`）は `HOME` を一時フォルダにして、その中に作らせる。
final class MaintenanceTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var home = ""
    private var globalConfig = ""
    private var launchctlLog = ""

    override func setUp() async throws {
        sandbox = try GitSandbox()
        home = sandbox.path("home")
        globalConfig = sandbox.path("home/global.gitconfig")
        launchctlLog = sandbox.path("launchctl-args.txt")
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: globalConfig))
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    // MARK: - 道具

    /// git が書くのは、シンボリックリンクをたどった実際のパス（Mac の一時フォルダは `/var` → `/private/var`）。比べる側も同じ形にする。
    private func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// launchctl の代わりに呼ばせるスクリプトを書く。引数を 1 行ずつ書き留める。`failing` の命令（bootstrap など）だけ失敗する。
    /// `onlyFor` を渡すと、その頻度（daily など）の plist のときだけ失敗する。
    private func writeFakeLaunchctl(failing: String? = nil, onlyFor frequency: String? = nil) throws -> String {
        let path = sandbox.path("fake-launchctl")
        var script = "#!/bin/sh\necho \"$*\" >> '\(launchctlLog)'\n"
        if let failing, let frequency {
            script += "case \"$1 $3\" in '\(failing) '*'.\(frequency).plist') exit 1 ;; esac\n"
        } else if let failing {
            script += "if [ \"$1\" = '\(failing)' ]; then exit 1; fi\n"
        }
        // `launchctl list <名前>` は「読み込まれていない」と答えさせる（git は読み込まれていれば登録をやり直さない）。
        script += "if [ \"$1\" = 'list' ]; then exit 1; fi\nexit 0\n"
        try Data(script.utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    /// 本物の設定と launchd に触れない実行役と、launchctl を名指しした道具を作る。
    private func makeService(failing: String? = nil, onlyFor frequency: String? = nil) async throws -> MaintenanceService {
        let fake = try writeFakeLaunchctl(failing: failing, onlyFor: frequency)
        XCTAssertFalse(fake.contains(" "), "git は代わりのコマンドを空白で分けるので、パスに空白があってはならない: \(fake)")
        let runner = sandbox.runner(adding: [
            "HOME": home, "GIT_CONFIG_GLOBAL": globalConfig, "GIT_TEST_MAINT_SCHEDULER": "launchctl:" + fake,
        ])
        let output = String(decoding: try await runner.run(["version"], in: sandbox.base.path, readOnly: true).stdout, as: UTF8.self)
        guard let version = GitVersion(parsing: output), version.isSupported else {
            throw XCTSkip("この git は古く、テスト用の差し替え（GIT_TEST_MAINT_SCHEDULER）があるか分からない: \(output)")
        }
        return MaintenanceService(runner: runner, scheduler: "launchctl")
    }

    private func makeShop(_ name: String = "サンプル 店舗") async throws -> RepositoryOperations {
        let repo = try await sandbox.makeRepository(name)
        try repo.write("README.md", "v1\n")
        try await repo.commit(message: "最初のコミット", paths: ["README.md"])
        return repo
    }

    private func launchctlCalls() -> [String] {
        guard let text = try? String(contentsOfFile: launchctlLog, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    private func localSettings(_ repo: RepositoryOperations, service: MaintenanceService) async throws -> [String: String] {
        do {
            let result = try await service.runner.run(MaintenanceService.localSettingsArguments, in: repo.root, readOnly: true)
            return Dictionary(uniqueKeysWithValues: MaintenanceService.parseSettings(result.stdout).map { ($0.key.rawValue, $0.value) })
        } catch let error as GitError where error.exitCode == 1 {
            return [:]
        }
    }

    // MARK: - 引数と場所の組み立て

    func testStartLetsGitChooseTheSchedulerUnlessNamed() {
        XCTAssertEqual(MaintenanceService.startArguments(scheduler: nil), ["maintenance", "start"])
        XCTAssertEqual(MaintenanceService.startArguments(scheduler: "launchctl"), ["maintenance", "start", "--scheduler=launchctl"])
        XCTAssertEqual(MaintenanceService.stopArguments, ["maintenance", "stop"])
        XCTAssertEqual(MaintenanceService.unregisterArguments, ["maintenance", "unregister"])
        XCTAssertEqual(
            MaintenanceService.unsetArguments(.auto), ["config", "--local", "--unset-all", "maintenance.auto"]
        )
    }

    func testLaunchAgentPathsFollowHome() {
        XCTAssertEqual(
            MaintenanceScheduler.plistPaths(home: "/Users/sample"),
            [
                "/Users/sample/Library/LaunchAgents/org.git-scm.git.hourly.plist",
                "/Users/sample/Library/LaunchAgents/org.git-scm.git.daily.plist",
                "/Users/sample/Library/LaunchAgents/org.git-scm.git.weekly.plist",
            ]
        )
        XCTAssertEqual(MaintenanceScheduler.installedPlists(home: home), [], "まだ何も置かれていない")
    }

    func testPrefetchRunsFollowsTheSettingThenTheStrategy() {
        func status(strategy: String?, prefetch: Bool?) -> MaintenanceStatus {
            MaintenanceStatus(root: "/r", path: "/r", isRegistered: true, strategy: strategy, prefetchEnabled: prefetch)
        }
        XCTAssertTrue(status(strategy: "incremental", prefetch: nil).prefetchRuns)
        XCTAssertFalse(status(strategy: "incremental", prefetch: false).prefetchRuns)
        XCTAssertFalse(status(strategy: nil, prefetch: nil).prefetchRuns)
        XCTAssertTrue(status(strategy: nil, prefetch: true).prefetchRuns)
    }

    func testParseSettingsKeepsTheLastValue() {
        let data = Data("maintenance.auto\ntrue\0maintenance.auto\nfalse\0maintenance.strategy\nincremental\0core.bare\nfalse\0".utf8)
        XCTAssertEqual(MaintenanceService.parseSettings(data), [.auto: "false", .strategy: "incremental"])
    }

    // MARK: - 本物の git で（launchctl は差し替え）

    /// 登録すると、一時の global の `maintenance.repo` にパスが入り、リポジトリの設定に 3 つの値が書かれ、
    /// plist が一時の HOME に 3 つ出来て、launchctl（の代わり）が bootstrap で呼ばれる。prefetch は動かない設定になる。
    func testRegisterWritesTheListTheSettingsAndThePlists() async throws {
        let service = try await makeService()
        let repo = try await makeShop()
        let before = try await service.status(root: repo.root, registered: try await service.registeredPaths(in: repo.root))
        XCTAssertFalse(before.isRegistered)
        XCTAssertEqual(before.path, real(repo.root))

        let added = try await service.register(root: repo.root)
        XCTAssertEqual(added, [.auto, .strategy, .prefetchEnabled])

        let registered = try await service.registeredPaths(in: sandbox.base.path)
        XCTAssertEqual(registered, [real(repo.root)], "空白と日本語のパスがそのまま入る")
        XCTAssertTrue(try String(contentsOfFile: globalConfig, encoding: .utf8).contains("[maintenance]"), "一時の global に書かれる")
        let status = try await service.status(root: repo.root, registered: registered)
        XCTAssertTrue(status.isRegistered)
        XCTAssertEqual(status.strategy, "incremental")
        XCTAssertEqual(status.prefetchEnabled, false)
        XCTAssertFalse(status.prefetchRuns, "裏での取得（通信）は動かない")
        let local = try await localSettings(repo, service: service)
        XCTAssertEqual(local, [
            "maintenance.auto": "false", "maintenance.strategy": "incremental", "maintenance.prefetch.enabled": "false",
        ])

        let plists = MaintenanceScheduler.installedPlists(home: home)
        XCTAssertEqual(plists, MaintenanceScheduler.plistPaths(home: home), "plist は一時の HOME に 3 つ")
        let hourly = try String(contentsOfFile: plists[0], encoding: .utf8)
        XCTAssertTrue(hourly.contains("<string>--config=maintenance.repo</string>"))
        XCTAssertTrue(hourly.contains("<string>--schedule=hourly</string>"))
        let calls = launchctlCalls()
        XCTAssertFalse(calls.isEmpty, "launchctl の代わりが呼ばれている（本物は呼ばれていない）")
        for plist in plists {
            XCTAssertTrue(calls.contains { $0.hasPrefix("bootstrap gui/") && $0.hasSuffix(plist) }, "bootstrap が無い: \(plist)\n\(calls)")
        }
    }

    /// 予定の実行（1 時間ごと）で、prefetch（git fetch）が動かないことを、git の実行の記録（GIT_TRACE）で確かめる。
    func testScheduledRunDoesNotFetchAfterRegistering() async throws {
        let service = try await makeService()
        let origin = try await sandbox.makeBareRepository("origin-shop.git")
        let repo = try await makeShop()
        try await service.runner.run(["remote", "add", "origin", origin], in: repo.root)
        try await service.register(root: repo.root)

        let traced = GitRunner(
            gitPath: service.runner.gitPath, environment: service.runner.baseEnvironment.merging(["GIT_TRACE": "1"]) { _, new in new }
        )
        let run = try await traced.run(["maintenance", "run", "--schedule=hourly"], in: repo.root)
        XCTAssertFalse(run.stderr.contains("fetch"), "prefetch が動いた:\n\(run.stderr)")
        XCTAssertTrue(run.stderr.contains("commit-graph"), "ほかの手入れ（commit-graph）は動く:\n\(run.stderr)")

        // 比べるために: prefetch を有効にすると、同じ実行で git fetch が動く。
        try await service.runner.run(["config", "--local", "maintenance.prefetch.enabled", "true"], in: repo.root)
        let withPrefetch = try await traced.run(["maintenance", "run", "--schedule=hourly"], in: repo.root)
        XCTAssertTrue(withPrefetch.stderr.contains("fetch"), "有効にしたのに prefetch が動かない:\n\(withPrefetch.stderr)")
    }

    /// 外すと、一覧から消え、登録のときに増えた設定も消える。launchd の登録（plist）はそのまま残る。
    func testUnregisterRemovesTheEntryAndRestoresTheSettings() async throws {
        let service = try await makeService()
        let repo = try await makeShop()
        let other = try await makeShop("別の 店舗")
        let added = try await service.register(root: repo.root)
        try await service.register(root: other.root)

        try await service.unregister(root: repo.root, restoring: added)
        let value1 = try await service.registeredPaths(in: repo.root)
        XCTAssertEqual(value1, [real(other.root)], "ほかのリポジトリの登録は残る")
        let local = try await localSettings(repo, service: service)
        XCTAssertEqual(local, [:], "登録のときに増えた設定が消えている")
        XCTAssertEqual(MaintenanceScheduler.installedPlists(home: home).count, 3, "unregister は裏の仕組みを止めない")
    }

    /// 利用者がもともと書いていた値と、登録のあとで変えた値は、外しても残す。
    func testUnregisterKeepsValuesTheUserOwns() async throws {
        let service = try await makeService()
        let repo = try await makeShop()
        try await service.runner.run(["config", "--local", "maintenance.strategy", "incremental"], in: repo.root)
        let added = try await service.register(root: repo.root)
        XCTAssertEqual(added, [.auto, .prefetchEnabled], "もともとあった strategy は「増えた値」に入らない")

        try await service.runner.run(["config", "--local", "maintenance.auto", "true"], in: repo.root)
        try await service.unregister(root: repo.root, restoring: added)
        let local = try await localSettings(repo, service: service)
        XCTAssertEqual(local, ["maintenance.strategy": "incremental", "maintenance.auto": "true"])
    }

    /// 利用者が prefetch を自分で有効にしているときは、その値を変えない（通信することを状態で知らせる）。
    func testRegisterKeepsTheUsersPrefetchChoice() async throws {
        let service = try await makeService()
        let repo = try await makeShop()
        try Data("[maintenance \"prefetch\"]\n\tenabled = true\n".utf8).write(to: URL(fileURLWithPath: globalConfig))

        let added = try await service.register(root: repo.root)
        XCTAssertEqual(added, [.auto, .strategy])
        let status = try await service.status(root: repo.root, registered: try await service.registeredPaths(in: repo.root))
        XCTAssertEqual(status.prefetchEnabled, true)
        XCTAssertTrue(status.prefetchRuns)
    }

    /// 止めると、launchctl（の代わり）が bootout で呼ばれて plist が消える。一覧はそのまま。
    func testStopRemovesThePlistsButKeepsTheList() async throws {
        let service = try await makeService()
        let repo = try await makeShop()
        try await service.register(root: repo.root)
        try FileManager.default.removeItem(atPath: launchctlLog)

        try await service.stopScheduler(in: repo.root)
        XCTAssertEqual(MaintenanceScheduler.installedPlists(home: home), [])
        let value2 = try await service.registeredPaths(in: repo.root)
        XCTAssertEqual(value2, [real(repo.root)])
        let calls = launchctlCalls()
        XCTAssertEqual(calls.count, 3)
        XCTAssertTrue(calls.allSatisfy { $0.hasPrefix("bootout gui/") }, "\(calls)")
    }

    func testUnregisterWithoutRegistrationFails() async throws {
        let service = try await makeService()
        let repo = try await makeShop()
        let error = await expectError { try await service.unregister(root: repo.root, restoring: []) }
        let failure = try XCTUnwrap(error as? MaintenanceError)
        XCTAssertFalse(failure.detail.isEmpty)
        XCTAssertEqual(failure.leftoverSettings, [])
    }

    /// 裏の仕組みへの登録（launchctl bootstrap）に失敗したら、git が先に書いた一覧と設定を外してから知らせる。
    func testFailedStartRollsBackTheListAndTheSettings() async throws {
        let service = try await makeService(failing: "bootstrap")
        let repo = try await makeShop()
        let error = await expectError { try await service.register(root: repo.root) }
        let failure = try XCTUnwrap(error as? MaintenanceError)
        XCTAssertEqual(failure.leftoverSettings, [], "元に戻せている")
        XCTAssertEqual(failure.description, failure.detail)

        let value3 = try await service.registeredPaths(in: repo.root)
        XCTAssertEqual(value3, [])
        let local = try await localSettings(repo, service: service)
        XCTAssertEqual(local, [:])
    }

    // MARK: - 失敗した登録が残す plist（Issue #104）

    /// 登録の前に plist が無ければ、失敗した登録が書いた plist も片づける。
    func testFailedStartRemovesThePlistsItWrote() async throws {
        let service = try await makeService(failing: "bootstrap")
        let repo = try await makeShop()
        let error = await expectError { try await service.register(root: repo.root) }
        let failure = try XCTUnwrap(error as? MaintenanceError)
        XCTAssertEqual(failure.leftoverPlists, [], "片づけられている")
        XCTAssertEqual(failure.description, failure.detail)
        XCTAssertEqual(MaintenanceScheduler.installedPlists(home: home), [], "plist が残っていない")
        // git は hourly を書いたところで止まっている（bootstrap の記録が 1 つだけ）。
        let bootstraps = launchctlCalls().filter { $0.hasPrefix("bootstrap gui/") }
        XCTAssertEqual(bootstraps.count, 1, "\(launchctlCalls())")
    }

    /// 途中の頻度で失敗したときは、先に読み込まれた plist を launchd から外して（bootout）から消す。
    func testFailedStartBootsOutThePlistsLoadedBeforeTheFailure() async throws {
        let service = try await makeService(failing: "bootstrap", onlyFor: "daily")
        let repo = try await makeShop()
        let error = await expectError { try await service.register(root: repo.root) }
        let failure = try XCTUnwrap(error as? MaintenanceError)
        XCTAssertEqual(failure.leftoverPlists, [])
        XCTAssertEqual(MaintenanceScheduler.installedPlists(home: home), [])

        let calls = launchctlCalls()
        let hourly = MaintenanceScheduler.plistPaths(home: home)[0]
        let failed = try XCTUnwrap(calls.firstIndex { $0.hasPrefix("bootstrap gui/") && $0.hasSuffix(".daily.plist") }, "\(calls)")
        XCTAssertTrue(
            calls[failed...].contains { $0.hasPrefix("bootout gui/") && $0.hasSuffix(hourly) },
            "失敗のあとに、読み込まれた hourly を外していない: \(calls)")
        let value = try await service.registeredPaths(in: repo.root)
        XCTAssertEqual(value, [])
    }

    /// launchctl を実行できないとき（Issue #104 で見つかった形）は `git maintenance stop` も消す前に止まる。残ったファイルを直接消す。
    func testFailedStartRemovesThePlistWhenLaunchctlCannotRun() async throws {
        let service = try await makeService()
        let repo = try await makeShop()
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: sandbox.path("fake-launchctl"))
        let error = await expectError { try await service.register(root: repo.root) }
        let failure = try XCTUnwrap(error as? MaintenanceError)
        XCTAssertEqual(failure.leftoverSettings, [])
        XCTAssertEqual(failure.leftoverPlists, [])
        XCTAssertEqual(MaintenanceScheduler.installedPlists(home: home), [], "plist が残っていない")
        XCTAssertEqual(launchctlCalls(), [], "launchctl（の代わり）は 1 度も動いていない")
    }

    /// 前からあった plist（ほかのリポジトリやターミナルでの登録のもの）には触らない。
    func testFailedStartKeepsThePlistsThatWereThereBefore() async throws {
        let working = try await makeService()
        let first = try await makeShop("サンプル 店舗")
        try await working.register(root: first.root)
        let plists = MaintenanceScheduler.plistPaths(home: home)
        let contents = try plists.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
        try FileManager.default.removeItem(atPath: launchctlLog)

        let failing = try await makeService(failing: "bootstrap")
        let second = try await makeShop("サンプル 倉庫")
        let error = await expectError { try await failing.register(root: second.root) }
        let failure = try XCTUnwrap(error as? MaintenanceError)
        XCTAssertEqual(failure.leftoverPlists, [])
        XCTAssertEqual(MaintenanceScheduler.installedPlists(home: home), plists, "前からあった plist は残る")
        let after = try plists.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
        XCTAssertEqual(after, contents, "中身も変わらない")
        // `git maintenance stop` を実行していない（失敗した start 自身の bootout は 1 回あってよい）。
        let bootouts = launchctlCalls().filter { $0.hasPrefix("bootout gui/") }
        XCTAssertLessThanOrEqual(bootouts.count, 1, "\(launchctlCalls())")
        let value = try await failing.registeredPaths(in: second.root)
        XCTAssertEqual(value, [real(first.root)], "先に登録したリポジトリは一覧に残る")
    }

    /// 片づけられなかった plist は、設定と同じ形で利用者に知らせる。
    func testLeftoverPlistsAreReportedWithTheSettings() {
        let plist = "/Users/sample/Library/LaunchAgents/org.git-scm.git.hourly.plist"
        let failure = MaintenanceError(detail: "failed", leftoverSettings: ["maintenance.auto"], leftoverPlists: [plist])
        XCTAssertTrue(failure.description.hasPrefix("failed\n"))
        XCTAssertTrue(failure.description.contains("maintenance.auto, " + plist), failure.description)
    }

    func testBareRepositoryIsRegisteredByItsGitDirectory() async throws {
        let service = try await makeService()
        let bare = try await sandbox.makeBareRepository("共有 置き場.git")
        try await service.register(root: bare)
        let registered = try await service.registeredPaths(in: bare)
        XCTAssertEqual(registered, [real(bare)])
        let value4 = try await service.status(root: bare, registered: registered).isRegistered
        XCTAssertTrue(value4)
    }
}
