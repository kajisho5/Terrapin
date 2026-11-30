import XCTest
@testable import TerrapinCore

/// テストの中で立てる、Git LFS のサーバー（`Scripts/test-git-lfs-server.py`。batch API とロック API の最小限）。
///
/// 利用者は URL の最初の部分で見分ける（`http://127.0.0.1:<ポート>/<利用者>/<リポジトリ>/info/lfs`）。
/// python3 が無い、または 127.0.0.1 で待ち受けられないときは、理由を添えて `XCTSkip` を投げる。
final class GitLFSTestServer {
    let port: Int
    /// ロックの状態（locks.json）と実体を置くフォルダ。
    let data: String
    private let process: Process

    static var scriptPath: String {
        var url = URL(fileURLWithPath: #filePath)
        // Tests/TerrapinCoreTests/<このファイル> → Packages/TerrapinCore → リポジトリの最上位。
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("Scripts/test-git-lfs-server.py").path
    }

    init(folder: String) throws {
        let python = try GitHTTPTestServer.locatePython()
        let script = Self.scriptPath
        guard FileManager.default.fileExists(atPath: script) else {
            throw XCTSkip("テスト用の LFS サーバーのスクリプトが見つからない: \(script)")
        }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        data = folder + "/data"
        let portFile = folder + "/port"
        let errorPath = folder + "/server.err"
        FileManager.default.createFile(atPath: errorPath, contents: nil)

        process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [
            "-I", script, "--data", data, "--port-file", portFile, "--log", folder + "/requests.log", "--lifetime", "600",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = try FileHandle(forWritingTo: URL(fileURLWithPath: errorPath))
        try process.run()

        let deadline = Date().addingTimeInterval(15)
        var found: Int?
        while Date() < deadline {
            if let text = try? String(contentsOfFile: portFile, encoding: .utf8),
               let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                found = value
                break
            }
            if !process.isRunning { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard let found else {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            let detail = (try? String(contentsOfFile: errorPath, encoding: .utf8)) ?? ""
            if process.terminationStatus == 3 {
                throw XCTSkip("テスト用の LFS サーバーが 127.0.0.1 で待ち受けられない: \(detail)")
            }
            XCTFail("テスト用の LFS サーバーが起動しない（終了コード \(process.terminationStatus)）: \(detail)")
            throw GitHTTPTestServer.ServerFailed()
        }
        port = found
    }

    func stop() {
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }

    /// 利用者ごとの LFS の URL（`lfs.url` に設定する）。
    func lfsURL(user: String, repository: String) -> String {
        let encoded = user.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? user
        return "http://127.0.0.1:\(port)/\(encoded)/\(repository)/info/lfs"
    }

    /// サーバーが記録しているロック（パスと持ち主）。git を通さずに確かめるためのもの。
    func storedLocks(repository: String) throws -> [(path: String, owner: String)] {
        let json = try Data(contentsOf: URL(fileURLWithPath: data + "/locks.json"))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        let locks = root[repository] as? [[String: Any]] ?? []
        return locks.map { lock in
            let owner = (lock["owner"] as? [String: Any])?["name"] as? String ?? ""
            return (lock["path"] as? String ?? "", owner)
        }
    }
}

/// 実際の git-lfs で、Lock → 一覧に出る → 解除 → 一覧から消える、他の人の Lock は強制しないと解除できない、を確かめる。
/// git-lfs が無い・テスト用サーバーを起動できない環境では、理由を出して飛ばす。名前はすべて架空。
final class LFSLockIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var server: GitLFSTestServer!
    private let repository = "sample-shop"
    private let lockedPath = "art/ロゴ 原画.psd"
    /// Test User の作業場所（Lock する人）。
    private var mine: LFSService!
    /// Kana Sample の作業場所（同じサーバーの同じリポジトリを、別の利用者として使う）。
    private var teammate: LFSService!

    override func setUp() async throws {
        sandbox = try GitSandbox()
        let probe = LFSService(runner: sandbox.runner, root: sandbox.base.path)
        guard try await probe.availability().isAvailable else {
            throw XCTSkip("この環境には git-lfs が入っていないため、LFS の Lock の統合テストは行わない")
        }
        server = try GitLFSTestServer(folder: sandbox.path("lfs-server"))

        // 共有の bare リポジトリに、LFS で管理するファイルを 1 つ載せる。
        let origin = try await sandbox.makeBareRepository("origin-shop.git")
        let first = try await sandbox.makeRepository("sample-shop")
        try await prepare(first.root, user: "Test User")
        mine = LFSService(runner: sandbox.runner, root: first.root)
        try await mine.track(pattern: "*.psd")
        try first.write(lockedPath, "hello\n")
        try await first.add(paths: [".gitattributes", lockedPath])
        _ = try await first.commit(message: "add psd", paths: [".gitattributes", lockedPath])
        try await first.output(["remote", "add", "origin", origin])
        try await first.output(["push", "-q", "-u", "origin", "main"])

        let second = sandbox.path("kana-shop")
        try await sandbox.runner.run(["clone", "-q", origin, second], in: sandbox.base.path)
        try await prepare(second, user: "Kana Sample")
        teammate = LFSService(runner: sandbox.runner, root: second)
    }

    override func tearDown() {
        server?.stop()
        sandbox?.remove()
    }

    private func prepare(_ root: String, user: String) async throws {
        try await sandbox.runner.run(["lfs", "install", "--local"], in: root)
        try await sandbox.runner.run(["config", "lfs.url", server.lfsURL(user: user, repository: repository)], in: root)
        // 通信のたびに「ロックの確認を有効にしては」と勧められないよう、Push の前の確認を明示しておく。
        try await sandbox.runner.run(["config", "lfs.locksverify", "true"], in: root)
    }

    private func storedPaths() throws -> [String] {
        try server.storedLocks(repository: repository).map(\.path)
    }

    // MARK: - 自分の Lock

    func testLockAppearsInListAndUnlockRemovesIt() async throws {
        try await mine.lock(path: lockedPath)

        let locks = try await mine.locks()
        XCTAssertEqual(locks.map(\.path), [lockedPath])
        XCTAssertEqual(locks.first?.ownerName, "Test User")
        XCTAssertFalse(locks.first?.id.isEmpty ?? true)
        XCTAssertNotNil(locks.first?.lockedAt)
        XCTAssertEqual(try storedPaths(), [lockedPath], "サーバー側にロックが記録されていない")
        // 他の人からも同じ一覧が見える。
        let seenByTeammate = try await teammate.locks()
        XCTAssertEqual(seenByTeammate.map(\.path), [lockedPath])

        // 自分のものと他の人のものに分けた一覧。
        let verified = try await mine.verifiedLocks()
        XCTAssertEqual(verified.ours.map(\.path), [lockedPath])
        XCTAssertEqual(verified.theirs, [])
        let fromTeammate = try await teammate.verifiedLocks()
        XCTAssertEqual(fromTeammate.ours, [])
        XCTAssertEqual(fromTeammate.theirs.map(\.path), [lockedPath])

        try await mine.unlock(path: lockedPath)
        let after = try await mine.locks()
        XCTAssertEqual(after, [])
        XCTAssertEqual(try storedPaths(), [])
    }

    func testLockingTwiceFailsAndAdviceSaysItIsAlreadyMine() async throws {
        try await mine.lock(path: lockedPath)
        do {
            try await mine.lock(path: lockedPath)
            XCTFail("同じファイルを 2 回 Lock できてしまった")
        } catch let error as GitError {
            XCTAssertNotEqual(error.kind, .launchFailed, error.stderr)
        }
        let verified = try await mine.verifiedLocks()
        XCTAssertEqual(LFSLockAdvice.afterFailedLock(path: lockedPath, verified: verified), "「\(lockedPath)」は、すでにあなたが Lock しています。")
        XCTAssertEqual(try storedPaths(), [lockedPath], "ロックが増えたり消えたりしてはいけない")
    }

    // MARK: - 他の人の Lock

    func testOthersLockCannotBeUnlockedWithoutForce() async throws {
        try await teammate.lock(path: lockedPath)

        // 自分は、他の人の Lock を取れない。
        do {
            try await mine.lock(path: lockedPath)
            XCTFail("他の人が Lock したファイルを Lock できてしまった")
        } catch is GitError {}
        let verified = try await mine.verifiedLocks()
        let lockAdvice = try XCTUnwrap(LFSLockAdvice.afterFailedLock(path: lockedPath, verified: verified))
        XCTAssertTrue(lockAdvice.contains("Kana Sample さん"), lockAdvice)

        // 強制しない解除は、サーバーに断られる。ロックは残る。
        do {
            try await mine.unlock(path: lockedPath, force: false)
            XCTFail("他の人の Lock を強制せずに解除できてしまった")
        } catch let error as GitError {
            XCTAssertNotEqual(error.kind, .launchFailed, error.stderr)
        }
        XCTAssertEqual(try server.storedLocks(repository: repository).map(\.owner), ["Kana Sample"])
        let stillTheirs = try await mine.verifiedLocks()
        let unlockAdvice = try XCTUnwrap(LFSLockAdvice.afterFailedUnlock(path: lockedPath, verified: stillTheirs))
        XCTAssertTrue(unlockAdvice.contains("Kana Sample さん"), unlockAdvice)
        XCTAssertTrue(unlockAdvice.contains("強制的に解除..."), unlockAdvice)

        // 強制すれば解除できる。
        try await mine.unlock(path: lockedPath, force: true)
        XCTAssertEqual(try storedPaths(), [])
        let after = try await teammate.locks()
        XCTAssertEqual(after, [])
        // もう無い Lock の解除は失敗し、案内は「もうない」と伝える。
        do {
            try await mine.unlock(path: lockedPath, force: false)
            XCTFail("無い Lock を解除できてしまった")
        } catch is GitError {}
        let none = try await mine.verifiedLocks()
        let gone = try XCTUnwrap(LFSLockAdvice.afterFailedUnlock(path: lockedPath, verified: none))
        XCTAssertTrue(gone.contains("もうありません"), gone)
    }

    // MARK: - batch API

    /// テスト用サーバーの batch API が本物の git-lfs と話せること（Push で実体が届き、別の場所で取得できる）。
    func testPushedContentCanBePulledThroughBatchAPI() async throws {
        let objects = try FileManager.default.contentsOfDirectory(atPath: server.data + "/objects/" + repository)
        XCTAssertEqual(objects.count, 1, "Push で実体がサーバーに届いていない: \(objects)")

        var environment = sandbox.runner.baseEnvironment
        environment["GIT_LFS_SKIP_SMUDGE"] = "1"
        let clone = sandbox.path("pointer-shop")
        try await GitRunner(gitPath: sandbox.runner.gitPath, environment: environment)
            .run(["clone", "-q", sandbox.path("origin-shop.git"), clone], in: sandbox.base.path)
        try await prepare(clone, user: "Kana Sample")
        let service = LFSService(runner: sandbox.runner, root: clone)
        let before = try await service.files()
        XCTAssertEqual(before.map(\.isCheckedOut), [false])
        try await service.pull()
        let text = try String(contentsOfFile: clone + "/" + lockedPath, encoding: .utf8)
        XCTAssertEqual(text, "hello\n")
    }
}

/// 失敗のあとの案内の決め方（サーバー不要）。
final class LFSLockAdviceTests: XCTestCase {
    private let mine = LFSLock(id: "1", path: "art/logo.psd", ownerName: "Test User", lockedAt: nil)
    private let theirs = LFSLock(id: "2", path: "art/logo.psd", ownerName: "Kana Sample", lockedAt: nil)
    private let unnamed = LFSLock(id: "3", path: "art/logo.psd", ownerName: nil, lockedAt: nil)

    func testFailedLock() {
        XCTAssertEqual(
            LFSLockAdvice.afterFailedLock(path: "art/logo.psd", verified: LFSVerifiedLocks(ours: [mine], theirs: [])),
            "「art/logo.psd」は、すでにあなたが Lock しています。"
        )
        let other = LFSLockAdvice.afterFailedLock(path: "art/logo.psd", verified: LFSVerifiedLocks(ours: [], theirs: [theirs]))
        XCTAssertEqual(other, "「art/logo.psd」はすでに Kana Sample さん が Lock しています。編集するには、持ち主に解除してもらってください。")
        XCTAssertTrue(LFSLockAdvice.afterFailedLock(path: "art/logo.psd", verified: LFSVerifiedLocks(ours: [], theirs: [unnamed]))?
            .contains("ほかの人") ?? false)
        // ロックが無いのに失敗した（サーバーが対応していないなど）: 案内せず、git の出力だけを見せる。
        XCTAssertNil(LFSLockAdvice.afterFailedLock(path: "art/logo.psd", verified: LFSVerifiedLocks(ours: [], theirs: [])))
        XCTAssertNil(LFSLockAdvice.afterFailedLock(path: "art/other.psd", verified: LFSVerifiedLocks(ours: [mine], theirs: [theirs])))
    }

    func testFailedUnlock() {
        let other = LFSLockAdvice.afterFailedUnlock(path: "art/logo.psd", verified: LFSVerifiedLocks(ours: [], theirs: [theirs]))
        XCTAssertTrue(other?.contains("Kana Sample さん の Lock") ?? false, other ?? "")
        XCTAssertTrue(other?.contains("「強制的に解除...」") ?? false, other ?? "")
        XCTAssertTrue(LFSLockAdvice.afterFailedUnlock(path: "art/logo.psd", verified: LFSVerifiedLocks(ours: [], theirs: []))?
            .contains("もうありません") ?? false)
        // 自分の Lock が解除できない理由（変更が残っているなど）は git の出力にあるので、案内を足さない。
        XCTAssertNil(LFSLockAdvice.afterFailedUnlock(path: "art/logo.psd", verified: LFSVerifiedLocks(ours: [mine], theirs: [])))
    }

    func testVerifiedLocksJSON() throws {
        let json = """
        {"ours":[{"id":"7","path":"art/logo.psd","owner":{"name":"Test User"},"locked_at":"2026-11-30T01:04:52Z"}],"theirs":[]}
        """
        XCTAssertEqual(try LFSParser.parseVerifiedLocks(Data(json.utf8)), LFSVerifiedLocks(
            ours: [LFSLock(id: "7", path: "art/logo.psd", ownerName: "Test User", lockedAt: "2026-11-30T01:04:52Z")], theirs: []
        ))
        XCTAssertEqual(try LFSParser.parseVerifiedLocks(Data("{\"ours\":null}".utf8)), LFSVerifiedLocks(ours: [], theirs: []))
        XCTAssertThrowsError(try LFSParser.parseVerifiedLocks(Data("[]".utf8)))
    }
}
