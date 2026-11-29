import XCTest
@testable import TerrapinCore

/// プルリクエストの依頼文・Daemon・git svn の、git を起動しない部分のテスト。名前はすべて架空。
final class AdvancedLogicTests: XCTestCase {
    // MARK: - request-pull の既定値

    private let origin = HistoryOperations.Remote(
        name: "origin", fetchURL: "https://git.example.com/sample-shop.git", pushURL: "https://git.example.com/sample-shop.git"
    )
    private let team = HistoryOperations.Remote(
        name: "team/east", fetchURL: "ssh://git.example.org/east/sample-shop.git", pushURL: "ssh://git.example.org/east/sample-shop.git"
    )
    private let teamParent = HistoryOperations.Remote(
        name: "team", fetchURL: "https://git.example.net/team.git", pushURL: "https://git.example.net/team.git"
    )

    func testChooseRemotePrefersUpstreamWithLongestName() {
        let remotes = [origin, teamParent, team]
        XCTAssertEqual(RequestPullDefaults.chooseRemote(remotes, upstream: "team/east/main"), team)
        XCTAssertEqual(RequestPullDefaults.chooseRemote(remotes, upstream: "team/main"), teamParent)
    }

    func testChooseRemoteFallsBackToOriginThenFirst() {
        XCTAssertEqual(RequestPullDefaults.chooseRemote([team, origin], upstream: nil), origin)
        XCTAssertEqual(RequestPullDefaults.chooseRemote([team, teamParent], upstream: "elsewhere/main"), team)
        XCTAssertNil(RequestPullDefaults.chooseRemote([], upstream: "origin/main"))
    }

    func testDefaultsForDetachedHeadAndMissingUpstream() {
        let defaults = RequestPullDefaults(currentBranch: nil, upstream: nil, mergeBase: nil, remotes: [origin])
        XCTAssertEqual(defaults.defaultEnd, "HEAD")
        XCTAssertEqual(defaults.defaultStart, "")
        XCTAssertEqual(defaults.defaultRemote, origin)

        let onBranch = RequestPullDefaults(currentBranch: "feature/cart", upstream: "origin/main", mergeBase: "abc123", remotes: [])
        XCTAssertEqual(onBranch.defaultEnd, "feature/cart")
        XCTAssertEqual(onBranch.defaultStart, "abc123")
        XCTAssertNil(onBranch.defaultRemote)
    }

    func testSuggestedFileName() {
        XCTAssertEqual(RequestPullDefaults.suggestedFileName(end: "feature/cart"), "request-pull-feature-cart.txt")
        XCTAssertEqual(RequestPullDefaults.suggestedFileName(end: "  "), "request-pull-HEAD.txt")
    }

    // MARK: - Daemon の引数

    func testDaemonArgumentsDefaultToLoopbackWithoutPush() throws {
        let options = DaemonOptions(repositoryRoot: "/Users/sample/Dev/sample-shop/")
        XCTAssertEqual(options.basePath, "/Users/sample/Dev")
        XCTAssertEqual(options.folderName, "sample-shop")
        XCTAssertEqual(try DaemonOptions.arguments(options), [
            "daemon", "--verbose", "--export-all", "--base-path=/Users/sample/Dev", "--reuseaddr",
            "--listen=127.0.0.1", "--port=9418", "/Users/sample/Dev/sample-shop",
        ])
        XCTAssertNil(options.problem)
    }

    func testDaemonArgumentsForNetworkAndPush() throws {
        let options = DaemonOptions(
            repositoryRoot: "/Users/sample/Dev/サンプル 店舗", port: 9500, exposeToNetwork: true, allowPush: true
        )
        XCTAssertEqual(try DaemonOptions.arguments(options), [
            "daemon", "--verbose", "--export-all", "--base-path=/Users/sample/Dev", "--reuseaddr",
            "--port=9500", "--enable=receive-pack", "/Users/sample/Dev/サンプル 店舗",
        ])
    }

    func testDaemonArgumentsRejectBadInput() {
        XCTAssertThrowsError(try DaemonOptions.arguments(DaemonOptions(repositoryRoot: "")))
        XCTAssertThrowsError(try DaemonOptions.arguments(DaemonOptions(repositoryRoot: "sample-shop")))
        XCTAssertThrowsError(try DaemonOptions.arguments(DaemonOptions(repositoryRoot: "/")))
        XCTAssertThrowsError(try DaemonOptions.arguments(DaemonOptions(repositoryRoot: "/Users/sample/a", port: 0)))
        XCTAssertThrowsError(try DaemonOptions.arguments(DaemonOptions(repositoryRoot: "/Users/sample/a", port: 70000)))
        XCTAssertNotNil(DaemonOptions(repositoryRoot: "/Users/sample/a", port: -1).problem)
    }

    func testDaemonConnectionURL() {
        let local = DaemonOptions(repositoryRoot: "/Users/sample/Dev/sample-shop")
        // 公開しないときは、渡したホスト名にかかわらず 127.0.0.1。
        XCTAssertEqual(DaemonOptions.connectionURL(local, host: "studio.example.com"), "git://127.0.0.1/sample-shop")

        var network = local
        network.exposeToNetwork = true
        network.port = 9500
        XCTAssertEqual(DaemonOptions.connectionURL(network, host: "studio.example.com"), "git://studio.example.com:9500/sample-shop")
        XCTAssertEqual(DaemonOptions.connectionURL(network, host: "fd00::12"), "git://[fd00::12]:9500/sample-shop")
        XCTAssertEqual(DaemonOptions.connectionURL(network, host: "  "), "git://127.0.0.1:9500/sample-shop")
    }

    func testGitDaemonProcessRejectsBadOptionsBeforeLaunch() {
        let runner = GitRunner(gitPath: "/nonexistent/git", environment: [:])
        XCTAssertThrowsError(try GitDaemonProcess(
            runner: runner, programPath: "/nonexistent/git-daemon", options: DaemonOptions(repositoryRoot: "relative")
        ))
        XCTAssertThrowsError(try GitDaemonProcess(
            runner: runner, programPath: "", options: DaemonOptions(repositoryRoot: "/Users/sample/a")
        ))
    }

    func testGitDaemonProcessReportsLaunchFailure() throws {
        let registry = GitDaemonRegistry()
        let runner = GitRunner(gitPath: "/nonexistent/git", environment: [:])
        let process = try GitDaemonProcess(
            runner: runner, programPath: "/nonexistent/git-daemon",
            options: DaemonOptions(repositoryRoot: NSTemporaryDirectory() + "sample-shop"), registry: registry
        )
        XCTAssertThrowsError(try process.start(onOutput: { _ in }, onExit: { _ in })) { error in
            XCTAssertEqual((error as? GitError)?.kind, .launchFailed)
        }
        XCTAssertEqual(registry.runningCount, 0)
        XCTAssertFalse(process.isRunning)
        XCTAssertTrue(process.stop(timeout: 1))
    }

    // MARK: - git svn の判定

    func testSVNAvailabilityClassification() {
        XCTAssertEqual(
            SVNAvailability.classify(succeeded: true, stdout: "git-svn version 2.50.0 (svn 1.14.5)\n", stderr: ""),
            .available(version: "git-svn version 2.50.0 (svn 1.14.5)")
        )
        let missing = SVNAvailability.classify(
            succeeded: false, stdout: "", stderr: "git: 'svn' is not a git command. See 'git --help'.\n"
        )
        XCTAssertEqual(missing, .notInstalled(detail: "git: 'svn' is not a git command. See 'git --help'."))
        let bindings = SVNAvailability.classify(
            succeeded: false, stdout: "",
            stderr: "Can't locate SVN/Core.pm in @INC (you may need to install the SVN::Core module)"
        )
        guard case .missingPerlBindings = bindings else { return XCTFail("\(bindings)") }
        guard case .failed = SVNAvailability.classify(succeeded: false, stdout: "", stderr: "fatal: something else") else {
            return XCTFail("other failures should be .failed")
        }
    }

    func testSVNGuidanceMentionsHomebrewAndGitPath() throws {
        XCTAssertNil(SVNAvailability.available(version: "git-svn version 2.50.0").guidance(gitPath: "/usr/bin/git"))
        let text = try XCTUnwrap(SVNAvailability.notInstalled(detail: "x").guidance(gitPath: "/usr/bin/git"))
        XCTAssertTrue(text.contains("brew install git-svn"))
        XCTAssertTrue(text.contains("/usr/bin/git"))
        XCTAssertNotNil(SVNAvailability.missingPerlBindings(detail: "x").guidance(gitPath: "/opt/homebrew/bin/git"))
    }

    func testSVNRemoteParsing() {
        let data = Data((
            "svn-remote.svn.url\nhttps://svn.example.com/sample-shop\0"
            + "svn-remote.svn.fetch\ntrunk:refs/remotes/origin/trunk\0"
            + "svn-remote.mirror.v2.url\nsvn://svn.example.org/mirror\0"
            + "svn-remote.svn.url\nhttps://svn.example.com/duplicate\0"
        ).utf8)
        XCTAssertEqual(SVNRepositoryState.parseRemotes(data), [
            SVNRemote(name: "svn", url: "https://svn.example.com/sample-shop"),
            SVNRemote(name: "mirror.v2", url: "svn://svn.example.org/mirror"),
        ])
        XCTAssertEqual(SVNRepositoryState.parseRemotes(Data()), [])
    }

    func testSVNRepositoryStateDecision() {
        XCTAssertFalse(SVNRepositoryState(hasSVNMetadata: false, remotes: []).isSVNRepository)
        XCTAssertTrue(SVNRepositoryState(hasSVNMetadata: true, remotes: []).isSVNRepository)
        XCTAssertTrue(SVNRepositoryState(
            hasSVNMetadata: false, remotes: [SVNRemote(name: "svn", url: "https://svn.example.com/a")]
        ).isSVNRepository)
    }

    func testSVNCommandArguments() {
        XCTAssertEqual(SVNCommand.fetch.arguments, ["svn", "fetch"])
        XCTAssertEqual(SVNCommand.rebase.arguments, ["svn", "rebase"])
        XCTAssertEqual(SVNCommand.dcommit.arguments, ["svn", "dcommit"])
        XCTAssertEqual(SVNCommand.info.arguments, ["svn", "info"])
        XCTAssertEqual(SVNCommand.dcommitDryRunArguments, ["svn", "dcommit", "--dry-run"])
        XCTAssertFalse(SVNCommand.info.writesRepository)
        XCTAssertTrue(SVNCommand.dcommit.writesRepository)
    }

    func testSVNDryRunParsing() {
        let first = String(repeating: "a", count: 40)
        let second = String(repeating: "b", count: 40)
        let output = """
        Committing to https://svn.example.com/sample-shop/trunk ...
        diff-tree \(first)~1 \(first)
        diff-tree \(second)~1 \(second)
        diff-tree \(second)~1 \(second)
        diff-tree nothex~1 nothex
        diff-tree \(first)~1 \(second)
        """
        let plan = SVNDryRunPlan.parse(output)
        XCTAssertEqual(plan.targets, ["https://svn.example.com/sample-shop/trunk"])
        XCTAssertEqual(plan.commits, [first, second])
        XCTAssertEqual(SVNDryRunPlan.parse(""), SVNDryRunPlan(targets: [], commits: []))
    }

    func testSVNCloneArguments() throws {
        let standard = SVNCloneOptions(url: "https://svn.example.com/sample-shop", destination: "/Users/sample/Dev/sample-shop")
        XCTAssertEqual(try SVNCloneOptions.arguments(standard), [
            "svn", "clone", "-s", "https://svn.example.com/sample-shop", "/Users/sample/Dev/sample-shop",
        ])
        XCTAssertEqual(standard.parentDirectory, "/Users/sample/Dev")

        var plain = standard
        plain.layout = .none
        XCTAssertEqual(try SVNCloneOptions.arguments(plain), [
            "svn", "clone", "https://svn.example.com/sample-shop", "/Users/sample/Dev/sample-shop",
        ])

        var custom = standard
        custom.layout = .custom(trunk: "main", branches: "", tags: "releases")
        XCTAssertEqual(try SVNCloneOptions.arguments(custom), [
            "svn", "clone", "-T", "main", "-t", "releases",
            "https://svn.example.com/sample-shop", "/Users/sample/Dev/sample-shop",
        ])
    }

    func testSVNCloneRejectsBadInput() {
        let destination = "/Users/sample/Dev/sample-shop"
        XCTAssertNotNil(SVNCloneOptions(url: "", destination: destination).problem)
        XCTAssertNotNil(SVNCloneOptions(url: "-s", destination: destination).problem)
        XCTAssertNotNil(SVNCloneOptions(url: "svn.example.com/repo", destination: destination).problem)
        XCTAssertNotNil(SVNCloneOptions(url: "svn://svn.example.com/repo", destination: "relative").problem)
        XCTAssertNotNil(SVNCloneOptions(
            url: "svn://svn.example.com/repo", destination: destination, layout: .custom(trunk: "", branches: " ", tags: "")
        ).problem)
        XCTAssertNotNil(SVNCloneOptions(
            url: "svn://svn.example.com/repo", destination: destination, layout: .custom(trunk: "-x", branches: "", tags: "")
        ).problem)
        XCTAssertNil(SVNCloneOptions(url: "svn://svn.example.com/repo", destination: destination).problem)
    }
}
