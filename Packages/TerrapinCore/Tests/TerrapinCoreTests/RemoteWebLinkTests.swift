import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// リモートの URL から Web のページの URL を組み立てる（通信はしない）。名前はすべて架空。
final class RemoteWebLinkTests: XCTestCase {
    private let sampleHash = "1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b"

    private func base(_ remote: String) -> String? {
        RemoteWebRepository.parse(remoteURL: remote)?.baseURL
    }

    private func host(_ remote: String) -> RemoteWebHost? {
        RemoteWebRepository.parse(remoteURL: remote)?.host
    }

    // MARK: - GitHub

    func testGitHubForms() {
        let expected = "https://github.com/example/sample-shop"
        for remote in [
            "https://github.com/example/sample-shop.git",
            "https://github.com/example/sample-shop",
            "https://github.com/example/sample-shop/",
            "https://github.com/example/sample-shop.git/",
            "http://github.com/example/sample-shop.git",
            "https://GitHub.com/example/sample-shop.git",
            "git@github.com:example/sample-shop.git",
            "github.com:example/sample-shop",
            "git@github.com:/example/sample-shop.git",
            "ssh://git@github.com/example/sample-shop.git",
            "ssh://git@github.com:22/example/sample-shop.git",
            "ssh://git@ssh.github.com:443/example/sample-shop.git",
            "git+ssh://git@github.com/example/sample-shop.git",
            "ssh+git://git@github.com/example/sample-shop.git",
            "git://github.com/example/sample-shop.git",
            "  https://github.com/example/sample-shop.git\n",
        ] {
            XCTAssertEqual(base(remote), expected, remote)
            XCTAssertEqual(host(remote), .github, remote)
        }
        // リポジトリ名の `.` は残す（末尾の `.git` だけを除く）。
        XCTAssertEqual(base("git@github.com:example/sample.shop.git"), "https://github.com/example/sample.shop")
    }

    func testGitHubPages() throws {
        let repository = try XCTUnwrap(RemoteWebRepository.parse(remoteURL: "git@github.com:example/sample-shop.git"))
        XCTAssertEqual(repository.commitURL(sampleHash)?.absoluteString, "https://github.com/example/sample-shop/commit/\(sampleHash)")
        XCTAssertEqual(
            repository.fileURL(path: "Sources/Cart/CartView.swift", commit: sampleHash)?.absoluteString,
            "https://github.com/example/sample-shop/blob/\(sampleHash)/Sources/Cart/CartView.swift"
        )
        XCTAssertEqual(
            repository.fileURL(path: "Sources/Cart", commit: sampleHash, isDirectory: true)?.absoluteString,
            "https://github.com/example/sample-shop/tree/\(sampleHash)/Sources/Cart"
        )
    }

    // MARK: - GitLab

    func testGitLabFormsAndNestedGroups() throws {
        XCTAssertEqual(base("git@gitlab.com:example/sample-shop.git"), "https://gitlab.com/example/sample-shop")
        XCTAssertEqual(base("https://gitlab.com/example/apps/sample-shop.git"), "https://gitlab.com/example/apps/sample-shop")
        XCTAssertEqual(base("ssh://git@altssh.gitlab.com:443/example/sample-shop.git"), "https://gitlab.com/example/sample-shop")
        XCTAssertEqual(host("https://gitlab.com/example/sample-shop.git"), .gitlab)

        let repository = try XCTUnwrap(RemoteWebRepository.parse(remoteURL: "git@gitlab.com:example/apps/sample-shop.git"))
        XCTAssertEqual(repository.commitURL(sampleHash)?.absoluteString, "https://gitlab.com/example/apps/sample-shop/-/commit/\(sampleHash)")
        XCTAssertEqual(
            repository.fileURL(path: "README.md", commit: sampleHash)?.absoluteString,
            "https://gitlab.com/example/apps/sample-shop/-/blob/\(sampleHash)/README.md"
        )
        XCTAssertEqual(
            repository.fileURL(path: "docs", commit: sampleHash, isDirectory: true)?.absoluteString,
            "https://gitlab.com/example/apps/sample-shop/-/tree/\(sampleHash)/docs"
        )
    }

    // MARK: - Bitbucket

    func testBitbucketForms() throws {
        XCTAssertEqual(base("git@bitbucket.org:example/sample-shop.git"), "https://bitbucket.org/example/sample-shop")
        XCTAssertEqual(base("https://kana@bitbucket.org/example/sample-shop.git"), "https://bitbucket.org/example/sample-shop")
        XCTAssertEqual(host("https://bitbucket.org/example/sample-shop.git"), .bitbucket)

        let repository = try XCTUnwrap(RemoteWebRepository.parse(remoteURL: "git@bitbucket.org:example/sample-shop.git"))
        XCTAssertEqual(repository.commitURL(sampleHash)?.absoluteString, "https://bitbucket.org/example/sample-shop/commits/\(sampleHash)")
        XCTAssertEqual(
            repository.fileURL(path: "Sources/App.swift", commit: sampleHash)?.absoluteString,
            "https://bitbucket.org/example/sample-shop/src/\(sampleHash)/Sources/App.swift"
        )
        XCTAssertEqual(
            repository.fileURL(path: "Sources", commit: sampleHash, isDirectory: true)?.absoluteString,
            "https://bitbucket.org/example/sample-shop/src/\(sampleHash)/Sources/"
        )
        // Bitbucket Cloud のリポジトリは「ワークスペース/リポジトリ」の 2 段だけ。
        XCTAssertNil(base("https://bitbucket.org/example/team/sample-shop.git"))
    }

    // MARK: - 自前のホスト

    func testSelfHostedGitHubAndGitLab() throws {
        XCTAssertEqual(base("git@github.example.com:shop/sample-shop.git"), "https://github.example.com/shop/sample-shop")
        XCTAssertEqual(host("git@github.example.com:shop/sample-shop.git"), .github)
        XCTAssertEqual(base("https://gitlab.example.com/shop/apps/sample-shop.git"), "https://gitlab.example.com/shop/apps/sample-shop")
        XCTAssertEqual(host("ssh://git@gitlab.example.com:2222/shop/sample-shop.git"), .gitlab)
        // ssh のポートは Web のものではないので捨てる。https に書かれたポートは残す（443 は書かない）。
        XCTAssertEqual(base("ssh://git@gitlab.example.com:2222/shop/sample-shop.git"), "https://gitlab.example.com/shop/sample-shop")
        XCTAssertEqual(base("https://gitlab.example.com:8443/shop/sample-shop.git"), "https://gitlab.example.com:8443/shop/sample-shop")
        XCTAssertEqual(base("https://github.example.com:443/shop/sample-shop.git"), "https://github.example.com/shop/sample-shop")
        // http にポートが書かれていると、https で同じポートが使えるか分からないので作らない。
        XCTAssertNil(base("http://gitlab.example.com:8080/shop/sample-shop.git"))
        XCTAssertEqual(base("http://gitlab.example.com/shop/sample-shop.git"), "https://gitlab.example.com/shop/sample-shop")

        let repository = try XCTUnwrap(RemoteWebRepository.parse(remoteURL: "git@github.example.com:shop/sample-shop.git"))
        XCTAssertEqual(repository.commitURL(sampleHash)?.absoluteString, "https://github.example.com/shop/sample-shop/commit/\(sampleHash)")
    }

    // MARK: - 分からないもの

    func testUnknownHostsAndLocalPathsGiveNothing() {
        for remote in [
            "",
            "   ",
            "git@git.example.com:shop/sample-shop.git",          // 種類の分からない自前のホスト
            "https://example.com/shop/sample-shop.git",
            "https://code.example.invalid/shop/sample-shop.git",
            "https://mygithub.example.com/shop/sample-shop.git", // 最初の部分が github そのものではない
            "https://github/shop/sample-shop.git",                // ドメインの無い名前
            "/Users/kana/repos/sample-shop.git",
            "../sample-shop.git",
            "./sample-shop",
            "file:///Users/kana/repos/sample-shop.git",
            "ftp://github.com/example/sample-shop.git",
            "C:/repos/sample-shop.git",
            "git@[::1]:example/sample-shop.git",
            "https://github.com/example",                         // 所有者だけ
            "https://github.com/example/sample-shop/tree/main",  // リポジトリの URL ではない
            "https://github.com/example/../sample-shop.git",
            "https://gitlab.com/example/sample-shop/-/tree/main",
            "git@github.com:example/sample shop.git",             // 空白
            "https://github.com/example/sample-shop.git\nhttps://evil.example.invalid/x",
        ] {
            XCTAssertNil(RemoteWebRepository.parse(remoteURL: remote), remote)
        }
    }

    // MARK: - 資格情報と https

    func testCredentialsAreRemovedAndResultIsHTTPS() throws {
        for remote in [
            "https://kana:secret123@github.com/example/sample-shop.git",
            "https://x-access-token:secret@github.com/example/sample-shop.git",
            "https://oauth2:secret@gitlab.com/example/sample-shop.git",
            "ssh://deploy:secret@github.com/example/sample-shop.git",
            "http://kana:secret@github.com/example/sample-shop.git",
        ] {
            let repository = try XCTUnwrap(RemoteWebRepository.parse(remoteURL: remote), remote)
            XCTAssertFalse(repository.baseURL.contains("secret"), remote)
            XCTAssertFalse(repository.baseURL.contains("@"), remote)
            XCTAssertTrue(repository.baseURL.hasPrefix("https://"), remote)
            let page = try XCTUnwrap(repository.commitURL(sampleHash))
            XCTAssertEqual(page.scheme, "https")
            XCTAssertNil(page.user)
            XCTAssertNil(page.password)
        }
        // 問い合わせ（?）や印（#）はリポジトリの場所ではないので捨てる。
        XCTAssertEqual(base("https://github.com/example/sample-shop.git?token=secret#readme"), "https://github.com/example/sample-shop")
    }

    // MARK: - パスとハッシュ

    func testPathsAreEncodedPerSegment() throws {
        let repository = try XCTUnwrap(RemoteWebRepository.parse(remoteURL: "git@github.com:example/sample-shop.git"))
        XCTAssertEqual(
            repository.fileURL(path: "ドキュメント/設計 メモ#1?.md", commit: sampleHash)?.absoluteString,
            "https://github.com/example/sample-shop/blob/\(sampleHash)/"
                + "%E3%83%89%E3%82%AD%E3%83%A5%E3%83%A1%E3%83%B3%E3%83%88/"
                + "%E8%A8%AD%E8%A8%88%20%E3%83%A1%E3%83%A2%231%3F.md"
        )
        // 先頭・末尾・重なった `/` は無視する。`..` を含むパスや空のパスは作らない。
        XCTAssertEqual(
            repository.fileURL(path: "/Sources//App.swift/", commit: sampleHash)?.absoluteString,
            "https://github.com/example/sample-shop/blob/\(sampleHash)/Sources/App.swift"
        )
        XCTAssertNil(repository.fileURL(path: "../secret.txt", commit: sampleHash))
        XCTAssertNil(repository.fileURL(path: "", commit: sampleHash))
        // 所有者やリポジトリ名の記号も % で書く。
        XCTAssertEqual(base("https://gitlab.com/example/sample%20shop.git"), "https://gitlab.com/example/sample%20shop")
    }

    func testCommitMustBeHash() throws {
        let repository = try XCTUnwrap(RemoteWebRepository.parse(remoteURL: "git@github.com:example/sample-shop.git"))
        XCTAssertNotNil(repository.commitURL("1a2b"))
        XCTAssertNil(repository.commitURL("1a2"))
        XCTAssertNil(repository.commitURL("main"))
        XCTAssertNil(repository.commitURL("1a2b/../x"))
        XCTAssertNil(repository.commitURL(String(repeating: "a", count: 65)))
        XCTAssertNil(repository.fileURL(path: "README.md", commit: "HEAD"))
    }

    // MARK: - リポジトリの origin から（実際に git を動かす）

    func testOriginFromRepository() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let ops = try await sandbox.makeRepository()
        var found = try await RemoteWebRepository.origin(root: ops.root, runner: ops.runner)
        XCTAssertNil(found, "origin が無いときは nil")

        try await ops.output(["remote", "add", "origin", "https://kana:secret@github.com/example/sample-shop.git"])
        found = try await RemoteWebRepository.origin(root: ops.root, runner: ops.runner)
        XCTAssertEqual(found?.baseURL, "https://github.com/example/sample-shop")

        // insteadOf の読み替えも済んだ URL を使う。
        try await ops.output(["remote", "set-url", "origin", "shop:sample-shop.git"])
        try await ops.output(["config", "url.git@gitlab.example.com:shop/.insteadOf", "shop:"])
        found = try await RemoteWebRepository.origin(root: ops.root, runner: ops.runner)
        XCTAssertEqual(found, RemoteWebRepository(host: .gitlab, baseURL: "https://gitlab.example.com/shop/sample-shop"))

        // 分からないホストなら nil。
        try await ops.output(["config", "--unset", "url.git@gitlab.example.com:shop/.insteadOf"])
        try await ops.output(["remote", "set-url", "origin", "git@git.example.invalid:shop/sample-shop.git"])
        found = try await RemoteWebRepository.origin(root: ops.root, runner: ops.runner)
        XCTAssertNil(found)
    }

    // MARK: - リポジトリの最上位のページ

    func testTreePages() throws {
        let github = try XCTUnwrap(RemoteWebRepository.parse(remoteURL: "git@github.com:example/sample-shop.git"))
        XCTAssertEqual(github.treeURL(commit: sampleHash)?.absoluteString, "https://github.com/example/sample-shop/tree/\(sampleHash)")
        let gitlab = try XCTUnwrap(RemoteWebRepository.parse(remoteURL: "https://gitlab.com/example/shop/sample-shop.git"))
        XCTAssertEqual(gitlab.treeURL(commit: sampleHash)?.absoluteString, "https://gitlab.com/example/shop/sample-shop/-/tree/\(sampleHash)")
        let bitbucket = try XCTUnwrap(RemoteWebRepository.parse(remoteURL: "git@bitbucket.org:example/sample-shop.git"))
        XCTAssertEqual(bitbucket.treeURL(commit: sampleHash)?.absoluteString, "https://bitbucket.org/example/sample-shop/src/\(sampleHash)/")
        XCTAssertNil(github.treeURL(commit: "main"), "ブランチ名では作らない")
    }

    // MARK: - Finder で選んだもののページ（実際に git を動かす）

    private func pageError(_ ops: RepositoryOperations, _ path: String) async -> RemotePageError? {
        do {
            let url = try await RemoteWebRepository.pageURL(root: ops.root, path: path, runner: ops.runner)
            XCTFail("URL が作られた: \(url.absoluteString)")
            return nil
        } catch let error as RemotePageError {
            return error
        } catch {
            XCTFail("別のエラー: \(error)")
            return nil
        }
    }

    private func page(_ ops: RepositoryOperations, _ path: String) async throws -> String {
        try await RemoteWebRepository.pageURL(root: ops.root, path: path, runner: ops.runner).absoluteString
    }

    func testPageURLPointsAtHeadCommit() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let ops = try await sandbox.makeRepository()
        try await ops.output(["remote", "add", "origin", "https://kana:secret@github.com/example/sample-shop.git"])
        try ops.write("README.md", "sample\n")
        try ops.write("Sources/Cart/CartView.swift", "let total = 1\n")
        try ops.write("資料/お知らせ 1.txt", "memo\n")
        try await ops.output(["add", "-A"])
        try await ops.output(["commit", "-m", "first"])
        let first = try await ops.output(["rev-parse", "HEAD"])
        let base = "https://github.com/example/sample-shop"

        var found = try await page(ops, "README.md")
        XCTAssertEqual(found, "\(base)/blob/\(first)/README.md")
        found = try await page(ops, "Sources/Cart/CartView.swift")
        XCTAssertEqual(found, "\(base)/blob/\(first)/Sources/Cart/CartView.swift")
        found = try await page(ops, "Sources/Cart")
        XCTAssertEqual(found, "\(base)/tree/\(first)/Sources/Cart", "フォルダは tree")
        found = try await page(ops, "Sources/")
        XCTAssertEqual(found, "\(base)/tree/\(first)/Sources", "末尾の / は除く")
        found = try await page(ops, "資料/お知らせ 1.txt")
        XCTAssertEqual(found, "\(base)/blob/\(first)/%E8%B3%87%E6%96%99/%E3%81%8A%E7%9F%A5%E3%82%89%E3%81%9B%201.txt")
        found = try await page(ops, "")
        XCTAssertEqual(found, "\(base)/tree/\(first)", "最上位は、そのコミットでの最上位のフォルダ")
        XCTAssertFalse(found.contains("secret"), "資格情報は入れない")

        // 作業ツリーだけの変更では、指すコミットは変わらない。コミットすると新しいハッシュになる（ブランチ名では指さない）。
        try ops.write("README.md", "edited\n")
        found = try await page(ops, "README.md")
        XCTAssertEqual(found, "\(base)/blob/\(first)/README.md")
        try await ops.output(["commit", "-am", "second"])
        let second = try await ops.output(["rev-parse", "HEAD"])
        XCTAssertNotEqual(first, second)
        found = try await page(ops, "README.md")
        XCTAssertEqual(found, "\(base)/blob/\(second)/README.md")
        XCTAssertFalse(found.contains("main"))

        // ブランチ上にいない（detached）ときも、同じくコミットで指す。
        try await ops.output(["checkout", "--detach", first])
        found = try await page(ops, "Sources/Cart")
        XCTAssertEqual(found, "\(base)/tree/\(first)/Sources/Cart")
    }

    func testPageURLRefusesWhatIsNotInHead() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let ops = try await sandbox.makeRepository()
        try await ops.output(["remote", "add", "origin", "git@gitlab.example.com:shop/sample-shop.git"])
        var failure = await pageError(ops, "")
        XCTAssertEqual(failure, .noCommit, "最初のコミットの前")

        try ops.write(".gitignore", "build/\n")
        try ops.write("README.md", "sample\n")
        try await ops.output(["add", "-A"])
        try await ops.output(["commit", "-m", "first"])
        let head = try await ops.output(["rev-parse", "HEAD"])

        try ops.write("scratch.txt", "memo\n")
        try ops.write("build/out.txt", "x\n")
        try ops.write("staged.txt", "new\n")
        try await ops.output(["add", "staged.txt"])
        failure = await pageError(ops, "scratch.txt")
        XCTAssertEqual(failure, .notInHead(path: "scratch.txt"), "未追跡")
        failure = await pageError(ops, "build/out.txt")
        XCTAssertEqual(failure, .notInHead(path: "build/out.txt"), "無視")
        failure = await pageError(ops, "build")
        XCTAssertEqual(failure, .notInHead(path: "build"), "無視されたフォルダ")
        failure = await pageError(ops, "staged.txt")
        XCTAssertEqual(failure, .notInHead(path: "staged.txt"), "追加しただけで、まだコミットしていない")
        failure = await pageError(ops, "README")
        XCTAssertEqual(failure, .notInHead(path: "README"), "名前の前の部分が同じだけのものは別物")
        XCTAssertEqual(failure?.message.contains("README"), true)

        // 作業ツリーから消しても、HEAD のコミットにあるものは指せる。
        try ops.delete("README.md")
        let found = try await page(ops, "README.md")
        XCTAssertEqual(found, "https://gitlab.example.com/shop/sample-shop/-/blob/\(head)/README.md")
    }

    func testPageURLNeedsKnownRemote() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let ops = try await sandbox.makeRepository()
        try ops.write("README.md", "sample\n")
        try await ops.output(["add", "-A"])
        try await ops.output(["commit", "-m", "first"])
        var failure = await pageError(ops, "README.md")
        XCTAssertEqual(failure, .noRemotePage, "origin が無い")
        try await ops.output(["remote", "add", "origin", "git@git.example.invalid:shop/sample-shop.git"])
        failure = await pageError(ops, "README.md")
        XCTAssertEqual(failure, .noRemotePage, "分からないホスト")
        try await ops.output(["remote", "add", "upstream", "git@github.com:example/sample-shop.git"])
        failure = await pageError(ops, "README.md")
        XCTAssertEqual(failure, .noRemotePage, "origin 以外のリモートは見ない")
    }

    func testPageURLRefusesSubmodule() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let library = try await sandbox.makeRepository("sample-lib")
        try library.write("lib.txt", "v1\n")
        try await library.output(["add", "-A"])
        try await library.output(["commit", "-m", "lib"])
        let ops = try await sandbox.makeRepository("sample-shop")
        try await ops.output(["remote", "add", "origin", "git@bitbucket.org:example/sample-shop.git"])
        try await ops.output(["-c", "protocol.file.allow=always", "submodule", "add", library.root, "vendor/sample-lib"])
        try await ops.output(["commit", "-m", "add submodule"])
        let head = try await ops.output(["rev-parse", "HEAD"])

        let failure = await pageError(ops, "vendor/sample-lib")
        XCTAssertEqual(failure, .submodule(path: "vendor/sample-lib"))
        let found = try await page(ops, "vendor")
        XCTAssertEqual(found, "https://bitbucket.org/example/sample-shop/src/\(head)/vendor/", "サブモジュールを含むフォルダは指せる")
    }
}
