import XCTest
@testable import TerrapinCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// プルリクエストの依頼文・Daemon・git svn を、一時フォルダの本物のリポジトリで確かめるテスト。名前はすべて架空。
/// ソケットを番号に結び付ける（OS の bind）。
/// テストのクラスの中から `bind` と書くと、macOS では XCTestCase が持つ同名のメソッドと取り違えられるため、クラスの外に置く。
private func systemBind(_ descriptor: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 {
    bind(descriptor, address, length)
}

final class AdvancedIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!

    override func setUpWithError() throws {
        sandbox = try GitSandbox()
    }

    override func tearDown() {
        sandbox?.remove()
    }

    private var runner: GitRunner { sandbox.runner }

    private func output(_ arguments: [String], in root: String) async throws -> String {
        let result = try await runner.run(arguments, in: root)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func commit(_ file: String, _ text: String, message: String, in root: String) async throws -> String {
        try Data(text.utf8).write(to: URL(fileURLWithPath: root).appendingPathComponent(file))
        try await runner.run(["add", "-A"], in: root)
        try await runner.run(["commit", "-m", message], in: root)
        return try await output(["rev-parse", "HEAD"], in: root)
    }

    // MARK: - request-pull

    func testRequestPullDefaultsAndGeneration() async throws {
        let root = try await sandbox.makeRepository().root
        let bare = try await sandbox.makeBareRepository()
        try await runner.run(["remote", "add", "origin", bare], in: root)
        let base = try await commit("README.md", "sample\n", message: "最初のコミット", in: root)
        try await runner.run(["push", "-u", "origin", "main"], in: root)

        try await runner.run(["switch", "-c", "feature/cart"], in: root)
        try await runner.run(["branch", "--set-upstream-to=origin/main"], in: root)
        let tip = try await commit("cart.txt", "badge\n", message: "カートに数を出す", in: root)
        try await runner.run(["push", "origin", "feature/cart"], in: root)

        let service = RequestPullService(runner: runner, root: root)
        let defaults = try await service.loadDefaults()
        XCTAssertEqual(defaults.currentBranch, "feature/cart")
        XCTAssertEqual(defaults.upstream, "origin/main")
        XCTAssertEqual(defaults.mergeBase, base)
        XCTAssertEqual(defaults.defaultEnd, "feature/cart")
        XCTAssertEqual(defaults.defaultRemote?.name, "origin")
        XCTAssertEqual(defaults.defaultRemote?.fetchURL, bare)

        let text = try await service.generate(start: defaults.defaultStart, url: bare, end: defaults.defaultEnd)
        XCTAssertTrue(text.contains(bare), text)
        XCTAssertTrue(text.contains("カートに数を出す"), text)
        XCTAssertTrue(text.contains(tip), text)
    }

    func testRequestPullFailsWhenEndIsNotPublished() async throws {
        let root = try await sandbox.makeRepository().root
        let bare = try await sandbox.makeBareRepository()
        try await runner.run(["remote", "add", "origin", bare], in: root)
        let base = try await commit("README.md", "sample\n", message: "最初のコミット", in: root)
        try await runner.run(["push", "origin", "main"], in: root)
        try await runner.run(["switch", "-c", "local-only"], in: root)
        _ = try await commit("note.txt", "draft\n", message: "まだ送っていない", in: root)

        let service = RequestPullService(runner: runner, root: root)
        let defaults = try await service.loadDefaults()
        XCTAssertNil(defaults.upstream)
        XCTAssertNil(defaults.mergeBase)
        do {
            _ = try await service.generate(start: base, url: bare, end: "local-only")
            XCTFail("公開していない終点では失敗するはず")
        } catch let error as GitError {
            XCTAssertFalse(error.stderr.isEmpty)
        }
    }

    func testMergeBaseWithoutCommonAncestorIsNil() async throws {
        let root = try await sandbox.makeRepository().root
        _ = try await commit("a.txt", "a\n", message: "一本目", in: root)
        try await runner.run(["switch", "--orphan", "other"], in: root)
        _ = try await commit("b.txt", "b\n", message: "二本目", in: root)
        let service = RequestPullService(runner: runner, root: root)
        let base = try await service.mergeBase("main", "other")
        XCTAssertNil(base)
        do {
            _ = try await service.mergeBase("main", "no-such-branch")
            XCTFail("存在しない参照は失敗として投げるはず")
        } catch is GitError {}
    }

    // MARK: - Daemon

    /// git-daemon のプログラムの場所。無い環境では理由を出して飛ばす。
    private func daemonProgram() async throws -> String {
        switch try await GitDaemonSupport.availability(runner: runner) {
        case .available(let path):
            return path
        case .missing(let execPath):
            throw XCTSkip("git daemon が使えない環境のため、起動・停止のテストを飛ばす（\(execPath) に git-daemon が無い）")
        }
    }

    /// 空いているポートを OS に選ばせる。
    private func freePort() throws -> Int {
        #if canImport(Glibc)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { throw XCTSkip("ソケットを作れないため飛ばす") }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { systemBind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        XCTAssertEqual(bound, 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    /// 出力を集める入れ物。
    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        private var exits: [Int32] = []

        func add(_ line: GitOutputLine) {
            lock.lock()
            lines.append(line.text)
            lock.unlock()
        }

        func exited(_ code: Int32) {
            lock.lock()
            exits.append(code)
            lock.unlock()
        }

        var text: String {
            lock.lock()
            defer { lock.unlock() }
            return lines.joined(separator: "\n")
        }

        var exitCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return exits.count
        }
    }

    private func waitUntilReady(_ collected: Collected, process: GitDaemonProcess) async throws {
        for _ in 0..<100 {
            if collected.text.contains("Ready to rumble") { return }
            if !process.isRunning { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("git daemon が待ち受けを始めなかった:\n\(collected.text)")
    }

    private func startDaemon(
        root: String, allowPush: Bool, registry: GitDaemonRegistry
    ) async throws -> (GitDaemonProcess, Collected, String) {
        let program = try await daemonProgram()
        let options = DaemonOptions(repositoryRoot: root, port: try freePort(), allowPush: allowPush)
        let process = try GitDaemonProcess(runner: runner, programPath: program, options: options, registry: registry)
        let collected = Collected()
        try process.start(onOutput: { collected.add($0) }, onExit: { collected.exited($0) })
        try await waitUntilReady(collected, process: process)
        return (process, collected, DaemonOptions.connectionURL(options, host: "ignored.example.com"))
    }

    func testDaemonServesRepositoryAndStops() async throws {
        let root = try await sandbox.makeRepository("sample-shop").root
        _ = try await commit("README.md", "sample\n", message: "最初のコミット", in: root)
        // 同じ親フォルダにある別のリポジトリは公開されない。
        _ = try await sandbox.makeRepository("other-shop")

        let registry = GitDaemonRegistry()
        let (process, collected, url) = try await startDaemon(root: root, allowPush: false, registry: registry)
        XCTAssertTrue(process.isRunning)
        XCTAssertEqual(registry.runningCount, 1)

        let refs = try await output(["ls-remote", url], in: sandbox.base.path)
        XCTAssertTrue(refs.contains("refs/heads/main"), refs)

        let otherURL = url.replacingOccurrences(of: "/sample-shop", with: "/other-shop")
        do {
            _ = try await runner.run(["ls-remote", otherURL], in: sandbox.base.path)
            XCTFail("公開していないリポジトリは読めないはず")
        } catch is GitError {}

        // 書き込みは既定で受け付けない。
        do {
            _ = try await runner.run(["push", url, "HEAD:refs/heads/from-test"], in: root)
            XCTFail("receive-pack を有効にしていないので push は断られるはず")
        } catch is GitError {}

        XCTAssertTrue(process.stop(timeout: 5))
        XCTAssertFalse(process.isRunning)
        XCTAssertNotNil(process.exitStatus)
        XCTAssertEqual(collected.exitCount, 1)
        XCTAssertEqual(registry.runningCount, 0)

        // 止めたあとは繋がらない。
        do {
            _ = try await runner.run(["ls-remote", url], in: sandbox.base.path)
            XCTFail("止めたあとは繋がらないはず")
        } catch is GitError {}
    }

    func testDaemonAcceptsPushWhenEnabledAndStopAllStopsIt() async throws {
        let root = try await sandbox.makeRepository("sample-shop").root
        _ = try await commit("README.md", "sample\n", message: "最初のコミット", in: root)
        let clone = sandbox.path("clone")

        let registry = GitDaemonRegistry()
        let (process, _, url) = try await startDaemon(root: root, allowPush: true, registry: registry)
        try await runner.run(["clone", url, clone], in: sandbox.base.path)
        _ = try await commit("note.txt", "from clone\n", message: "複製からの変更", in: clone)
        try await runner.run(["push", "origin", "HEAD:refs/heads/from-clone"], in: clone)
        let pushed = try await output(["rev-parse", "--verify", "refs/heads/from-clone"], in: root)
        XCTAssertFalse(pushed.isEmpty)

        XCTAssertTrue(registry.stopAll(timeout: 5))
        XCTAssertFalse(process.isRunning)
        XCTAssertEqual(registry.runningCount, 0)
    }

    func testDaemonStartTwiceFails() async throws {
        let root = try await sandbox.makeRepository("sample-shop").root
        _ = try await commit("README.md", "sample\n", message: "最初のコミット", in: root)
        let registry = GitDaemonRegistry()
        let (process, _, _) = try await startDaemon(root: root, allowPush: false, registry: registry)
        XCTAssertThrowsError(try process.start(onOutput: { _ in }, onExit: { _ in }))
        XCTAssertTrue(process.stop(timeout: 5))
    }

    // MARK: - git svn

    func testSVNAvailabilityIsClassified() async throws {
        let availability = try await SVNService(runner: runner).availability(in: sandbox.base.path)
        switch availability {
        case .available(let version):
            XCTAssertTrue(version.hasPrefix("git-svn version"), version)
        case .notInstalled, .missingPerlBindings:
            // この環境の git では使えない。理由が読めていることだけを確かめる。
            XCTAssertFalse(availability.detail.isEmpty)
            XCTAssertNotNil(availability.guidance(gitPath: runner.gitPath))
            print("git svn はこの環境で使えない: \(availability.detail)")
        case .failed(let detail):
            XCTFail("git svn --version の失敗を分類できなかった: \(detail)")
        }
    }

    func testSVNRepositoryStateFromConfigAndMetadata() async throws {
        let root = try await sandbox.makeRepository().root
        let service = SVNService(runner: runner)
        let plain = try await service.repositoryState(root: root)
        XCTAssertFalse(plain.isSVNRepository)

        try await runner.run(["config", "svn-remote.svn.url", "https://svn.example.com/sample-shop"], in: root)
        try await runner.run(["config", "svn-remote.svn.fetch", "trunk:refs/remotes/origin/trunk"], in: root)
        let configured = try await service.repositoryState(root: root)
        XCTAssertTrue(configured.isSVNRepository)
        XCTAssertFalse(configured.hasSVNMetadata)
        XCTAssertEqual(configured.remotes, [SVNRemote(name: "svn", url: "https://svn.example.com/sample-shop")])

        let other = try await sandbox.makeRepository("metadata-only").root
        try FileManager.default.createDirectory(
            atPath: (other as NSString).appendingPathComponent(".git/svn"), withIntermediateDirectories: true
        )
        let metadata = try await service.repositoryState(root: other)
        XCTAssertTrue(metadata.hasSVNMetadata)
        XCTAssertTrue(metadata.isSVNRepository)
    }

    /// git svn と svnadmin の両方がある環境でだけ、本物の SVN リポジトリから Clone・Fetch・Info を確かめる。
    func testSVNCloneFetchInfoWithLocalRepository() async throws {
        let service = SVNService(runner: runner)
        let availability = try await service.availability(in: sandbox.base.path)
        guard availability.isAvailable else {
            throw XCTSkip("git svn が使えない環境のため飛ばす: \(availability.detail)")
        }
        guard let svnadmin = ["/opt/homebrew/bin/svnadmin", "/usr/local/bin/svnadmin", "/usr/bin/svnadmin"]
            .first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("svnadmin が無い環境のため飛ばす")
        }
        let repository = sandbox.path("svn-repo")
        let create = Process()
        create.executableURL = URL(fileURLWithPath: svnadmin)
        create.arguments = ["create", repository]
        try create.run()
        create.waitUntilExit()
        XCTAssertEqual(create.terminationStatus, 0)

        let destination = sandbox.path("from-svn")
        let options = SVNCloneOptions(url: "file://" + repository, destination: destination, layout: .none)
        try await service.clone(options) { _ in }
        let state = try await service.repositoryState(root: destination)
        XCTAssertTrue(state.isSVNRepository)
        try await service.run(.fetch, root: destination) { _ in }
        let info = try await service.run(.info, root: destination) { _ in }
        XCTAssertTrue(String(decoding: info.stdout, as: UTF8.self).contains("file://"))
    }
}
