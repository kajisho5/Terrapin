import XCTest

/// 画面テストで使う、Git LFS のテスト用サーバー（`Scripts/test-git-lfs-server.py`。batch API とロック API の最小限）。
///
/// 実行役（xctrunner）はサンドボックスの中で動き、GitHub の実行機では子プロセスが 127.0.0.1 で待ち受けられない
/// （`AuthenticationUITests` の記録: `Operation not permitted`）。そのため CI では、画面テストの前にサーバーを立て、
/// そのフォルダを環境変数 `TERRAPIN_UITEST_LFS_SERVER` で渡す（`.github/workflows/ci.yml`）。
/// 渡されなければ、ここで立てる（手元の Mac 向け）。待ち受けられなければ、その事実を残して `XCTSkip` にする。
/// アプリ側にサーバーを起動する口は作らない（製品に混ぜない）。XCTestCase の中から libc の関数を直接呼ばないよう、クラスの外に置く。
final class LFSUITestServer {
    static let folderKey = "TERRAPIN_UITEST_LFS_SERVER"

    let port: Int
    /// ロックの状態（locks.json）を置くフォルダ。
    let data: URL
    /// ここで立てたときだけ持つ（外で立てたものは止めない）。
    private let process: Process?

    static var scriptPath: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Scripts/test-git-lfs-server.py").path
    }

    /// - Parameter folder: 外で立てたサーバーが無いときに、ここで立てるサーバーの作業用フォルダ。
    init(folder: URL) throws {
        if let given = ProcessInfo.processInfo.environment[Self.folderKey], !given.isEmpty {
            let shared = URL(fileURLWithPath: given)
            let text = try String(contentsOf: shared.appendingPathComponent("port"), encoding: .utf8)
            guard let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                XCTFail("\(Self.folderKey) のサーバーのポート番号が読めない: \(text)")
                throw ServerFailed()
            }
            port = value
            data = shared.appendingPathComponent("data")
            process = nil
            return
        }

        let python = try AuthUITestHTTPServer.locatePython()
        let script = Self.scriptPath
        guard FileManager.default.fileExists(atPath: script) else {
            throw XCTSkip("テスト用の LFS サーバーのスクリプトが見つからない: \(script)")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        data = folder.appendingPathComponent("data")
        let portURL = folder.appendingPathComponent("port")
        let errorURL = folder.appendingPathComponent("server.err")
        FileManager.default.createFile(atPath: errorURL.path, contents: nil)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [
            "-I", script, "--data", data.path, "--port-file", portURL.path,
            "--log", folder.appendingPathComponent("requests.log").path, "--lifetime", "600",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = try FileHandle(forWritingTo: errorURL)
        do {
            try process.run()
        } catch {
            print("LFSUITestServer: python3 を実行役から起動できない: \(error)")
            throw XCTSkip("python3 を実行役（サンドボックスの中）から起動できない: \(error)")
        }

        let deadline = Date().addingTimeInterval(15)
        var found: Int?
        while Date() < deadline {
            if let text = try? String(contentsOf: portURL, encoding: .utf8),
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
            let detail = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
            print("LFSUITestServer: サーバーが待ち受けを始めない（終了コード \(process.terminationStatus)）: \(detail)")
            if process.terminationStatus == 3 {
                throw XCTSkip("実行役（サンドボックスの中）から 127.0.0.1 で待ち受けられない（\(Self.folderKey) も渡されていない）: \(detail)")
            }
            XCTFail("テスト用の LFS サーバーが起動しない（終了コード \(process.terminationStatus)）: \(detail)")
            throw ServerFailed()
        }
        port = found
        self.process = process
    }

    struct ServerFailed: Error {}

    func stop() {
        guard let process else { return }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }

    /// 利用者ごとの LFS の URL（`lfs.url` に設定する）。
    func lfsURL(user: String, repository: String) -> String {
        let encoded = user.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? user
        return "http://127.0.0.1:\(port)/\(encoded)/\(repository)/info/lfs"
    }

    /// サーバーが記録しているロックのパス（git を通さずに確かめる）。
    func storedLockPaths(repository: String) throws -> [String] {
        let json = try Data(contentsOf: data.appendingPathComponent("locks.json"))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        let locks = root[repository] as? [[String: Any]] ?? []
        return locks.compactMap { $0["path"] as? String }
    }
}

/// Git LFS の画面の Lock のタブで、Lock すると一覧に出て、解除すると消えることを確かめる。名前はすべて架空。
final class LFSLockUITests: TerrapinUITestCase {
    private var server: LFSUITestServer!
    /// サーバー上のリポジトリ名。CI では 1 つのサーバーを使い回すので、毎回ちがう名前にする。
    private var serverRepository = ""
    private let lockedPath = "art/logo.psd"

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard gitSucceeds(["lfs", "version"]) else {
            throw XCTSkip("この Mac には git-lfs が入っていないため、Git LFS の Lock の画面テストは行わない（brew install git-lfs で入る）")
        }
        server = try LFSUITestServer(folder: siblingURL("lfs-server"))
        serverRepository = "sample-shop-\(UUID().uuidString.prefix(8).lowercased())"

        try git(["lfs", "install", "--local"])
        try git(["config", "lfs.url", server.lfsURL(user: "Test User", repository: serverRepository)])
        try git(["lfs", "track", "*.psd"])
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("art"), withIntermediateDirectories: true)
        try write("logo\n", to: lockedPath)
        try git(["add", ".gitattributes", lockedPath])
        try git(["commit", "-m", "Add logo"])
    }

    override func tearDownWithError() throws {
        server?.stop()
        try super.tearDownWithError()
    }

    func testLockAppearsInListAndUnlockRemovesIt() throws {
        let app = launch(action: "lfs")
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Git LFS — sample-shop")
        let tabs = anyElement("lfs-tab", in: window)
        if !tabs.waitForExistence(timeout: 30) {
            let unavailable = anyElement("lfs-unavailable", in: window).exists
            XCTFail(unavailable ? "テストからは git-lfs が使えるのに、アプリからは使えないと表示された（PATH の違いの可能性）" : "Git LFS の画面が読み込まれない")
            return
        }
        chooseSegment("Lock", in: window)

        // Lock すると、サーバーに記録され、一覧に持ち主つきで出る。
        typeText(lockedPath, into: window.textFields["lfs-lock-path-field"])
        let lockButton = window.buttons["lfs-lock-button"]
        waitUntilEnabled(lockButton)
        lockButton.click()
        let row = anyElement("lfs-lock-row-\(lockedPath)", in: window)
        XCTAssertTrue(row.waitForExistence(timeout: 30), "Lock の一覧に出ない")
        waitForText(identifier: "lfs-lock-owner-\(lockedPath)", containing: "Test User", in: window)
        XCTAssertEqual(try server.storedLockPaths(repository: serverRepository), [lockedPath], "サーバーに Lock が記録されていない")

        // 行のショートカットメニューの「解除」で、サーバーから消え、一覧からも消える。
        chooseContextMenu(app, on: row, item: "解除")
        XCTAssertTrue(anyElement("lfs-locks-empty", in: window).waitForExistence(timeout: 30), "解除しても一覧が空にならない")
        XCTAssertFalse(row.exists, "解除した Lock が一覧に残っている")
        XCTAssertEqual(try server.storedLockPaths(repository: serverRepository), [], "サーバーに Lock が残っている")
    }
}
