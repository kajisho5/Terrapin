import XCTest
@testable import TerrapinCore

/// 「大きなリポジトリを速くする」（組み込みのファイル監視）の判定・読み取り・入れ外しのテスト。名前はすべて架空。
final class FSMonitorLogicTests: XCTestCase {
    // MARK: git の環境

    func testBuildOptionsWithFeatureLineIsSupported() {
        let text = "git version 2.56.1\ncpu: arm64\nsizeof-long: 8\nfeature: fsmonitor--daemon\n"
        XCTAssertNil(FSMonitorSupport.unavailableReason(buildOptions: text))
    }

    func testBuildOptionsWithoutFeatureLineIsNotBuiltIn() {
        // Linux 向けの git 2.43 の実際の出力の形。
        let text = "git version 2.43.0\ncpu: x86_64\nno commit associated with this build\nsizeof-long: 8\nsizeof-size_t: 8\nshell-path: /bin/sh\n"
        XCTAssertEqual(FSMonitorSupport.unavailableReason(buildOptions: text), .notBuiltIn)
    }

    func testOldGitIsTooOldEvenWithFeatureLine() {
        let text = "git version 2.36.3\nfeature: fsmonitor--daemon\n"
        XCTAssertEqual(
            FSMonitorSupport.unavailableReason(buildOptions: text), .gitTooOld(GitVersion(major: 2, minor: 36, patch: 3))
        )
        XCTAssertTrue(FSMonitorUnavailableReason.gitTooOld(GitVersion(major: 2, minor: 36, patch: 3)).message.contains("2.37"))
    }

    func testUnreadableVersionIsNotBuiltIn() {
        XCTAssertEqual(FSMonitorSupport.unavailableReason(buildOptions: ""), .notBuiltIn)
    }

    func testReasonOrderEnvironmentThenBareThenNetwork() {
        XCTAssertEqual(FSMonitorService.unavailableReason(environment: .notBuiltIn, isBare: true, isNetworkVolume: true), .notBuiltIn)
        XCTAssertEqual(FSMonitorService.unavailableReason(environment: nil, isBare: true, isNetworkVolume: true), .bareRepository)
        XCTAssertEqual(FSMonitorService.unavailableReason(environment: nil, isBare: false, isNetworkVolume: true), .networkVolume)
        XCTAssertNil(FSMonitorService.unavailableReason(environment: nil, isBare: false, isNetworkVolume: false))
    }

    // MARK: 設定の値と持ち主

    func testConfigValueFollowsGitBooleanRules() {
        for text in ["true", "TRUE", "yes", "on", "1", "-1"] {
            XCTAssertEqual(FSMonitorConfigValue(configValue: text), .builtin, text)
        }
        for text in ["false", "no", "off", "0", ""] {
            XCTAssertEqual(FSMonitorConfigValue(configValue: text), .disabled, text)
        }
        XCTAssertEqual(FSMonitorConfigValue(configValue: "/opt/sample/fsmonitor-watchman"), .hook("/opt/sample/fsmonitor-watchman"))
    }

    func testClassifyKeepsUserSettings() {
        XCTAssertEqual(FSMonitorService.classify([], appEnabled: false), .notSet)
        XCTAssertEqual(FSMonitorService.classify([], appEnabled: true), .notSet)
        XCTAssertEqual(FSMonitorService.classify([("local", "true")], appEnabled: true), .enabledByApp)
        // アプリが書いたと覚えていなければ、同じ値でも利用者のもの。
        XCTAssertEqual(FSMonitorService.classify([("local", "true")], appEnabled: false), .user(scope: "local", value: "true"))
        // 利用者が local の値を変えた。
        XCTAssertEqual(FSMonitorService.classify([("local", "false")], appEnabled: true), .user(scope: "local", value: "false"))
        // global にもある。
        XCTAssertEqual(
            FSMonitorService.classify([("global", "true"), ("local", "true")], appEnabled: true), .user(scope: "local", value: "true")
        )
        XCTAssertEqual(FSMonitorService.classify([("global", "true")], appEnabled: false), .user(scope: "global", value: "true"))
    }

    func testUserSettingDisablesToggleAndSaysAlreadyEnabled() {
        let status = FSMonitorStatus(
            root: "/tmp/sample-shop", trackedFileEstimate: 120_000, unavailableReason: nil,
            setting: .user(scope: "global", value: "true"), daemonRunning: true
        )
        XCTAssertFalse(status.showsToggle)
        XCTAssertTrue(status.setting.isEnabledByUser)
        XCTAssertTrue(status.stateText.contains("すでに有効です（あなたの git の設定"), status.stateText)

        let off = FSMonitorStatus(
            root: "/tmp/sample-shop", trackedFileEstimate: 120_000, unavailableReason: nil,
            setting: .user(scope: "local", value: "false"), daemonRunning: false
        )
        XCTAssertFalse(off.showsToggle)
        XCTAssertFalse(off.setting.isEnabledByUser)
    }

    func testUnavailableHidesToggleAndShowsReason() {
        let status = FSMonitorStatus(
            root: "/tmp/sample-shop", trackedFileEstimate: 5, unavailableReason: .notBuiltIn, setting: .notSet, daemonRunning: false
        )
        XCTAssertFalse(status.showsToggle)
        XCTAssertEqual(status.stateText, FSMonitorUnavailableReason.notBuiltIn.message)
    }

    func testSmallRepositoryIsMarkedAsNoBenefit() {
        func status(_ count: Int?) -> FSMonitorStatus {
            FSMonitorStatus(root: "/tmp/sample-shop", trackedFileEstimate: count, unavailableReason: nil, setting: .notSet, daemonRunning: false)
        }
        XCTAssertTrue(status(19_999).isTooSmallToBenefit)
        XCTAssertFalse(status(20_000).isTooSmallToBenefit)
        XCTAssertFalse(status(nil).isTooSmallToBenefit)
        XCTAssertTrue(status(19_999).showsToggle, "小さくても切り替えは出す（効果が見込めないと添えるだけ）")
    }

    // MARK: 出力の読み取り

    func testParseScopedValues() {
        let data = Data("global\0true\0local\0/opt/sample/hook\0".utf8)
        let values = FSMonitorService.parseScopedValues(data)
        XCTAssertEqual(values.map(\.scope), ["global", "local"])
        XCTAssertEqual(values.map(\.value), ["true", "/opt/sample/hook"])
        XCTAssertTrue(FSMonitorService.parseScopedValues(Data()).isEmpty)
    }

    func testIndexEntryCountReadsHeader() {
        var header = Data("DIRC".utf8)
        header.append(contentsOf: [0, 0, 0, 2, 0x00, 0x01, 0x86, 0xA0])
        XCTAssertEqual(FSMonitorService.indexEntryCount(header: header), 100_000)
        XCTAssertNil(FSMonitorService.indexEntryCount(header: Data("XXXX".utf8)))
        XCTAssertNil(FSMonitorService.indexEntryCount(header: Data("DIRC".utf8)))
    }
}

/// 実際の git で読み取りと入れ外しを確かめる。この git に監視が組み込まれていない環境（Linux の git など）では、
/// 「使えない」と判定され、オンにしようとしても設定が元に戻ることを確かめる。
final class FSMonitorIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!

    override func setUpWithError() throws {
        sandbox = try GitSandbox()
    }

    override func tearDownWithError() throws {
        sandbox?.remove()
    }

    private func makeShop() async throws -> RepositoryOperations {
        let repo = try await sandbox.makeRepository("sample-shop")
        for index in 0..<3 { try repo.write("Sources/File\(index).swift", "// \(index)\n") }
        try await sandbox.runner.run(["add", "-A"], in: repo.root)
        try await sandbox.runner.run(["commit", "-q", "-m", "first"], in: repo.root)
        return repo
    }

    private func localValue(_ root: String) async throws -> String? {
        try await GitConfigService(runner: sandbox.runner).value("core.fsmonitor", target: .local, in: root)
    }

    /// 監視フォルダそのもの・その中のフォルダ・1 段下のリポジトリと bare リポジトリ・状態を読んだリポジトリを、重ねずに集める。
    func testCandidatesCollectWatchedAndKnownRepositories() async throws {
        let shop = try await makeShop()
        let inner = shop.root + "/Sources"
        let group = sandbox.path("projects")
        let child = try await sandbox.makeRepository("projects/sample-api")
        let bare = try await sandbox.makeBareRepository("projects/sample-origin.git")
        try FileManager.default.createDirectory(atPath: group + "/plain-folder", withIntermediateDirectories: true)
        let known = try await sandbox.makeRepository("elsewhere")
        let missing = sandbox.path("no-such-folder")

        let result = FSMonitorCandidates.collect(watchedFolders: [inner, group, missing], known: [known.root, shop.root])
        XCTAssertEqual(result.repositories, [bare, child.root, known.root, shop.root].sorted())
        XCTAssertEqual(Array(result.unreadableFolders.keys), [missing])
        XCTAssertTrue(FSMonitorCandidates.isBareRepository(bare, fileManager: .default))
        XCTAssertFalse(FSMonitorCandidates.isBareRepository(shop.root, fileManager: .default))
    }

    func testEnvironmentReasonMatchesBuildOptions() async throws {
        let service = FSMonitorService(runner: sandbox.runner)
        let output = try await sandbox.runner.run(["version", "--build-options"], in: sandbox.base.path, readOnly: true)
        let text = String(decoding: output.stdout, as: UTF8.self)
        let reason = try await service.environmentReason(in: sandbox.base.path)
        if text.contains(FSMonitorSupport.featureLine), let version = GitVersion(parsing: text), version.supports(.builtinFSMonitor) {
            XCTAssertNil(reason)
        } else {
            XCTAssertNotNil(reason, "監視の組み込まれていない git なのに「使える」と判定した: \(text)")
        }
    }

    func testStatusReadsEstimateAndUnsetSetting() async throws {
        let repo = try await makeShop()
        let service = FSMonitorService(runner: sandbox.runner)
        let environment = try await service.environmentReason(in: repo.root)
        let status = try await service.status(root: repo.root, environmentReason: environment, appEnabled: false, isNetworkVolume: false)
        XCTAssertEqual(status.trackedFileEstimate, 3)
        XCTAssertEqual(status.setting, .notSet)
        XCTAssertTrue(status.isTooSmallToBenefit)
        XCTAssertEqual(status.unavailableReason, environment)
        XCTAssertEqual(status.showsToggle, environment == nil)
        XCTAssertFalse(FSMonitorService.isOnNetworkVolume(repo.root), "一時フォルダはネットワーク上ではない")
    }

    func testBareRepositoryIsUnavailable() async throws {
        let bare = try await sandbox.makeBareRepository("sample-origin.git")
        let service = FSMonitorService(runner: sandbox.runner)
        // git の環境としては使えるものとして渡し、bare の判定だけを確かめる。
        let status = try await service.status(root: bare, environmentReason: nil, appEnabled: false, isNetworkVolume: false)
        XCTAssertEqual(status.unavailableReason, .bareRepository)
        XCTAssertFalse(status.showsToggle)
        XCTAssertFalse(status.daemonRunning)
    }

    func testNetworkVolumeIsUnavailable() async throws {
        let repo = try await makeShop()
        let status = try await FSMonitorService(runner: sandbox.runner)
            .status(root: repo.root, environmentReason: nil, appEnabled: false, isNetworkVolume: true)
        XCTAssertEqual(status.unavailableReason, .networkVolume)
        XCTAssertFalse(status.showsToggle)
    }

    func testUserGlobalSettingIsReportedAsAlreadyEnabled() async throws {
        let repo = try await makeShop()
        let global = sandbox.path("global.gitconfig")
        try Data("[core]\n\tfsmonitor = true\n".utf8).write(to: URL(fileURLWithPath: global))
        let runner = sandbox.runner(adding: ["GIT_CONFIG_GLOBAL": global])
        let status = try await FSMonitorService(runner: runner)
            .status(root: repo.root, environmentReason: nil, appEnabled: false, isNetworkVolume: false)
        XCTAssertEqual(status.setting, .user(scope: "global", value: "true"))
        XCTAssertFalse(status.showsToggle)
        XCTAssertTrue(status.stateText.contains("すでに有効です"))
        // 監視が組み込まれていない git では、常駐の確認が失敗しても「動いていない」と読むだけで、読み取りは止まらない。
    }

    func testUserLocalSettingIsNotTreatedAsApps() async throws {
        let repo = try await makeShop()
        try await sandbox.runner.run(["config", "--local", "core.fsmonitor", "false"], in: repo.root)
        let status = try await FSMonitorService(runner: sandbox.runner)
            .status(root: repo.root, environmentReason: nil, appEnabled: true, isNetworkVolume: false)
        XCTAssertEqual(status.setting, .user(scope: "local", value: "false"))
        XCTAssertFalse(status.showsToggle)
    }

    /// 使える git では、オンにすると設定が書かれ常駐が動き、オフにすると両方とも元に戻る。
    /// 使えない git では、オンにすると常駐の起動で失敗し、書いた設定が元に戻る。
    func testEnableThenDisableOrRollBack() async throws {
        let repo = try await makeShop()
        let service = FSMonitorService(runner: sandbox.runner)
        let environment = try await service.environmentReason(in: repo.root)

        guard environment == nil else {
            do {
                try await service.enable(root: repo.root)
                XCTFail("監視の組み込まれていない git でオンにできてしまった")
            } catch let error as FSMonitorError {
                XCTAssertEqual(error.step, .startDaemon, error.description)
                XCTAssertNil(error.rollbackProblem, error.description)
            }
            let local = try await localValue(repo.root)
            XCTAssertNil(local, "失敗したのに設定が残っている")
            return
        }

        do {
            try await service.enable(root: repo.root)
            let local = try await localValue(repo.root)
            XCTAssertEqual(local, "true")
            let on = try await service.status(root: repo.root, environmentReason: nil, appEnabled: true, isNetworkVolume: false)
            XCTAssertEqual(on.setting, .enabledByApp)
            XCTAssertTrue(on.daemonRunning)

            try await service.disable(root: repo.root)
            let after = try await localValue(repo.root)
            XCTAssertNil(after)
            let off = try await service.status(root: repo.root, environmentReason: nil, appEnabled: false, isNetworkVolume: false)
            XCTAssertEqual(off.setting, .notSet)
            XCTAssertFalse(off.daemonRunning)
        } catch {
            // 途中で失敗しても常駐を残さない。
            do {
                try await sandbox.runner.run(["fsmonitor--daemon", "stop"], in: repo.root)
            } catch let stopError {
                print("fsmonitor--daemon を止められなかった（すでに止まっている場合を含む）: \(stopError)")
            }
            throw error
        }
    }
}
