import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 一時フォルダに本物のリポジトリを作って、履歴まわりを確かめるテスト。名前はすべて架空。
final class LogIntegrationTests: XCTestCase {
    private var root = ""
    private var gitPath = ""
    private var environment: [String: String] = [:]
    private var runner: GitRunner!
    private var service: LogService!

    /// コミットの日時の基準（順番を確実に決めるため、1 件ごとに 1 分ずつ進める）。
    private let baseTime = 1_700_000_000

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
        gitPath = git
        self.environment = environment
        runner = GitRunner(gitPath: git, environment: environment)
        service = LogService(runner: runner)

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        let repo = base.appendingPathComponent("サンプル 店舗")   // 空白と日本語を含む場所に作る
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        root = PathKey.normalize(repo)
        try await runner.run(["init", "-b", "main"], in: root)
    }

    override func tearDown() async throws {
        if !root.isEmpty {
            try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent)
        }
    }

    // MARK: - 準備

    private func write(_ relativePath: String, _ text: String) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// 日時を固定して git を実行する（コミットとマージ用）。`minute` は基準からの分。
    private func runDated(_ arguments: [String], minute: Int) async throws {
        var dated = environment
        let stamp = "@\(baseTime + minute * 60) +0000"
        dated["GIT_AUTHOR_DATE"] = stamp
        dated["GIT_COMMITTER_DATE"] = stamp
        try await GitRunner(gitPath: gitPath, environment: dated).run(arguments, in: root)
    }

    private func head() async throws -> String {
        let result = try await runner.run(["rev-parse", "HEAD"], in: root, readOnly: true)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct Sample {
        let first: String     // main の最初のコミット
        let badge: String     // feature/cart-badge のコミット
        let rename: String    // main でのリネームと削除
        let merge: String     // feature/cart-badge を main に取り込んだマージ
    }

    private let badgeMessage = """
        Add cart badge [WIP]

        バッジに数を表示する。
        2 行目\tタブつき。

        - 99 を超えたら 99+ と表示
        - 絵文字 🛒 も使える
        """

    /// 次の形の履歴を作る（新しいものが上）。
    ///
    ///     merge   ●    main, v0.2.0（注釈つきタグ）
    ///             |\
    ///     rename  ● |  origin/main
    ///     badge   | ●  feature/cart-badge
    ///             |/
    ///     first   ●    v0.1.0
    private func makeSampleHistory() async throws -> Sample {
        try write("README.md", "sample-shop\n")
        try write("Sources/Cart/CartView.swift", "struct CartView {\n    var items: [String] = []\n    var title = \"カート\"\n}\n")
        try write("Sources/Legacy/OldCart.swift", "// 古い実装。あとで消す。\nfinal class OldCart {}\n")
        try write("pages/[id].txt", "v1\n")
        try await runner.run(["add", "-A"], in: root)
        try await runDated(["commit", "-m", "最初のコミット"], minute: 0)
        let first = try await head()
        try await runner.run(["tag", "v0.1.0"], in: root)

        try await runner.run(["checkout", "-q", "-b", "feature/cart-badge"], in: root)
        try write("Sources/Cart/BadgeLabel.swift", "struct BadgeLabel {\n    var count = 0\n}\n")
        try write("README.md", "sample-shop\n\nカートにバッジが付きます。\n")
        try await runner.run(["add", "-A"], in: root)
        try await runDated(["commit", "--author=Sample Dev <dev@example.invalid>", "-m", badgeMessage], minute: 1)
        let badge = try await head()

        try await runner.run(["checkout", "-q", "main"], in: root)
        try await runner.run(["mv", "Sources/Cart/CartView.swift", "Sources/Cart/CartScreen.swift"], in: root)
        try await runner.run(["rm", "-q", "Sources/Legacy/OldCart.swift"], in: root)
        try write("pages/[id].txt", "v2\n")
        try await runner.run(["add", "-A"], in: root)
        try await runDated(["commit", "-m", "CartView を CartScreen に改名"], minute: 2)
        let rename = try await head()

        try await runDated(["merge", "--no-ff", "-m", "Merge branch 'feature/cart-badge'", "feature/cart-badge"], minute: 3)
        let merge = try await head()
        try await runDated(["tag", "-a", "-m", "2 回目の公開", "v0.2.0"], minute: 3)

        // 取得はしない。リモートのブランチがある状態だけを作る。
        try await runner.run(["remote", "add", "origin", "https://example.invalid/sample-shop.git"], in: root)
        try await runner.run(["update-ref", "refs/remotes/origin/main", rename], in: root)
        try await runner.run(["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main"], in: root)
        try await runner.run(["branch", "-q", "--set-upstream-to=origin/main", "main"], in: root)
        return Sample(first: first, badge: badge, rename: rename, merge: merge)
    }

    // MARK: - コミット 0 件

    func testRepositoryWithoutCommits() async throws {
        try write("README.md", "hello\n")
        let head = try await service.commits(root: root)
        XCTAssertEqual(head, [])
        let all = try await service.commits(root: root, query: LogQuery(scope: .all))
        XCTAssertEqual(all, [])
        let named = try await service.commits(root: root, query: LogQuery(scope: .ref("main"), maxCount: 10))
        XCTAssertEqual(named, [])
        let file = try await service.commits(root: root, query: LogQuery(path: "README.md"))
        XCTAssertEqual(file, [])

        let branches = try await service.branches(root: root)
        XCTAssertEqual(branches, BranchList(current: "main", local: [], remote: []))
    }

    func testFailuresOtherThanNoCommitsAreThrown() async throws {
        // リポジトリの外。
        let outside = (root as NSString).deletingLastPathComponent
        do {
            _ = try await service.commits(root: outside)
            XCTFail("リポジトリの外では失敗するはず")
        } catch let error as GitError {
            XCTAssertEqual(error.kind, .notARepository)
        }
        do {
            _ = try await service.branches(root: outside)
            XCTFail("リポジトリの外では失敗するはず")
        } catch let error as GitError {
            XCTAssertEqual(error.kind, .notARepository)
        }

        // コミットがある状態で、存在しない参照を指定した。
        _ = try await makeSampleHistory()
        do {
            _ = try await service.commits(root: root, query: LogQuery(scope: .ref("no-such-branch")))
            XCTFail("存在しない参照では失敗するはず")
        } catch let error as GitError {
            XCTAssertNotEqual(error.exitCode, 0)
            XCTAssertFalse(error.stderr.isEmpty)
            XCTAssertEqual(error.arguments.first, "--no-optional-locks")
        }
        // オプションに見える名前を、オプションとして実行しない。
        do {
            _ = try await service.commits(root: root, query: LogQuery(scope: .ref("--all")))
            XCTFail("`--all` という名前の参照は無いので失敗するはず")
        } catch is GitError {}
        do {
            _ = try await service.changedFiles(root: root, commit: "no-such-commit")
            XCTFail("存在しないコミットでは失敗するはず")
        } catch is GitError {}
    }

    /// コミットの無いブランチにいるが、他のブランチにはコミットがある場合。
    func testUnbornBranchNextToExistingHistory() async throws {
        let sample = try await makeSampleHistory()
        try await runner.run(["checkout", "-q", "--orphan", "experiment/empty"], in: root)

        let head = try await service.commits(root: root)
        XCTAssertEqual(head, [], "現在のブランチにはコミットが無い")
        let main = try await service.commits(root: root, query: LogQuery(scope: .ref("main")))
        XCTAssertEqual(main.first?.hash, sample.merge)
        do {
            _ = try await service.commits(root: root, query: LogQuery(scope: .ref("no-such-branch")))
            XCTFail("他に参照があるのに存在しない名前を指定したら失敗するはず")
        } catch is GitError {}
        let branches = try await service.branches(root: root)
        XCTAssertEqual(branches.current, "experiment/empty")
        XCTAssertEqual(branches.local.map(\.name), ["feature/cart-badge", "main"])
    }

    // MARK: - 履歴

    func testHistoryFields() async throws {
        let sample = try await makeSampleHistory()
        let commits = try await service.commits(root: root)
        XCTAssertEqual(commits.map(\.hash), [sample.merge, sample.rename, sample.badge, sample.first])
        XCTAssertEqual(commits.map(\.parents), [[sample.rename, sample.badge], [sample.first], [sample.first], []])
        XCTAssertEqual(commits.map(\.subject), [
            "Merge branch 'feature/cart-badge'", "CartView を CartScreen に改名", "Add cart badge [WIP]", "最初のコミット",
        ])
        XCTAssertEqual(commits.map(\.authorDate), (0..<4).reversed().map { Date(timeIntervalSince1970: TimeInterval(baseTime + $0 * 60)) })
        for commit in commits {
            XCTAssertTrue(commit.hash.hasPrefix(commit.shortHash))
            XCTAssertLessThan(commit.shortHash.count, commit.hash.count)
        }

        let badge = commits[2]
        XCTAssertEqual(badge.authorName, "Sample Dev")
        XCTAssertEqual(badge.authorEmail, "dev@example.invalid")
        XCTAssertEqual(badge.body, "バッジに数を表示する。\n2 行目\tタブつき。\n\n- 99 を超えたら 99+ と表示\n- 絵文字 🛒 も使える")
        XCTAssertEqual(commits[3].authorName, "Test User")
        XCTAssertEqual(commits[3].authorEmail, "test@example.invalid")
        XCTAssertEqual(commits[3].body, "")

        // 参照。並び順は git に任せ、中身だけを確かめる。
        XCTAssertEqual(commits[0].refs.count, 3)
        XCTAssertTrue(commits[0].refs.contains(CommitRef(kind: .head, name: "HEAD")))
        XCTAssertTrue(commits[0].refs.contains(CommitRef(kind: .localBranch, name: "main", isCurrent: true)))
        XCTAssertTrue(commits[0].refs.contains(CommitRef(kind: .tag, name: "v0.2.0")))
        XCTAssertEqual(commits[1].refs.count, 2)
        XCTAssertTrue(commits[1].refs.contains(CommitRef(kind: .remoteBranch, name: "origin/main")))
        XCTAssertTrue(commits[1].refs.contains(CommitRef(kind: .remoteBranch, name: "origin/HEAD")))
        XCTAssertEqual(commits[2].refs, [CommitRef(kind: .localBranch, name: "feature/cart-badge")])
        XCTAssertEqual(commits[3].refs, [CommitRef(kind: .tag, name: "v0.1.0")])
    }

    func testMessageWithUnusualCharacters() async throws {
        // 他の方式なら区切りと取り違えそうな文字を、実際のコミットに入れて往復させる。
        let subject = "区切り\u{1f}っぽい\u{1e}文字 | タブ\tと %x00 と 絵文字 🐢"
        let body = "本文の 1 行目\u{1e}\n\n3 行目 \u{1f} ここまで"
        try write("README.md", "hello\n")
        try await runner.run(["add", "-A"], in: root)
        try await runDated(["commit", "-m", subject + "\n\n" + body], minute: 0)
        try write("README.md", "hello again\n")
        try await runner.run(["add", "-A"], in: root)
        try await runDated(["commit", "-m", "2 件目"], minute: 1)

        let commits = try await service.commits(root: root)
        XCTAssertEqual(commits.map(\.subject), ["2 件目", subject])
        XCTAssertEqual(commits.map(\.body), ["", body])
    }

    func testLimitAndSkip() async throws {
        let sample = try await makeSampleHistory()
        let firstPage = try await service.commits(root: root, query: LogQuery(maxCount: 2))
        XCTAssertEqual(firstPage.map(\.hash), [sample.merge, sample.rename])
        let secondPage = try await service.commits(root: root, query: LogQuery(maxCount: 2, skip: 2))
        XCTAssertEqual(secondPage.map(\.hash), [sample.badge, sample.first])
        let odd = try await service.commits(root: root, query: LogQuery(maxCount: 2, skip: 3))
        XCTAssertEqual(odd.map(\.hash), [sample.first])
        let beyond = try await service.commits(root: root, query: LogQuery(maxCount: 2, skip: 4))
        XCTAssertEqual(beyond, [])
        let skipOnly = try await service.commits(root: root, query: LogQuery(skip: 1))
        XCTAssertEqual(skipOnly.map(\.hash), [sample.rename, sample.badge, sample.first])
    }

    func testScopes() async throws {
        let sample = try await makeSampleHistory()
        // main に入っていないブランチを足す。
        try await runner.run(["checkout", "-q", "-b", "experiment/checkout", sample.first], in: root)
        try write("Sources/Checkout/CheckoutView.swift", "struct CheckoutView {}\n")
        try await runner.run(["add", "-A"], in: root)
        try await runDated(["commit", "-m", "レジ画面の試作"], minute: 4)
        let experiment = try await head()
        try await runner.run(["checkout", "-q", "main"], in: root)

        let head = try await service.commits(root: root)
        XCTAssertEqual(head.map(\.hash), [sample.merge, sample.rename, sample.badge, sample.first])
        let all = try await service.commits(root: root, query: LogQuery(scope: .all))
        XCTAssertEqual(all.map(\.hash), [experiment, sample.merge, sample.rename, sample.badge, sample.first])
        let feature = try await service.commits(root: root, query: LogQuery(scope: .ref("feature/cart-badge")))
        XCTAssertEqual(feature.map(\.hash), [sample.badge, sample.first])
        let remote = try await service.commits(root: root, query: LogQuery(scope: .ref("origin/main")))
        XCTAssertEqual(remote.map(\.hash), [sample.rename, sample.first])
        let tag = try await service.commits(root: root, query: LogQuery(scope: .ref("v0.1.0")))
        XCTAssertEqual(tag.map(\.hash), [sample.first])
        let byHash = try await service.commits(root: root, query: LogQuery(scope: .ref(experiment), maxCount: 1))
        XCTAssertEqual(byHash.map(\.hash), [experiment])
    }

    func testSearch() async throws {
        let sample = try await makeSampleHistory()
        func search(message: String? = nil, author: String? = nil) async throws -> [String] {
            try await service.commits(root: root, query: LogQuery(messageSearch: message, authorSearch: author)).map(\.hash)
        }
        // 大文字小文字を区別しない。
        let upper = try await search(message: "CART BADGE")
        XCTAssertEqual(upper, [sample.badge])
        // 記号は正規表現ではなく文字どおり（`[WIP]` を文字の集合として解釈すると別のコミットにも当たる）。
        let symbols = try await search(message: "[wip]")
        XCTAssertEqual(symbols, [sample.badge])
        // 日本語、本文の中。
        let japanese = try await search(message: "改名")
        XCTAssertEqual(japanese, [sample.rename])
        let inBody = try await search(message: "99+ と表示")
        XCTAssertEqual(inBody, [sample.badge])
        let none = try await search(message: "どこにも無い言葉")
        XCTAssertEqual(none, [])

        // 作者（名前とメールアドレス）。
        let byName = try await search(author: "sample dev")
        XCTAssertEqual(byName, [sample.badge])
        let byEmail = try await search(author: "DEV@EXAMPLE")
        XCTAssertEqual(byEmail, [sample.badge])
        let testUser = try await search(author: "Test User")
        XCTAssertEqual(testUser, [sample.merge, sample.rename, sample.first])

        // 両方を指定したら、両方に当たるものだけ。
        let both = try await search(message: "cart", author: "test user")
        XCTAssertEqual(both, [sample.merge, sample.rename])
        // 件数の上限・読み飛ばしと組み合わせる。
        let paged = try await service.commits(
            root: root, query: LogQuery(maxCount: 1, skip: 1, messageSearch: "cart", authorSearch: "test user")
        )
        XCTAssertEqual(paged.map(\.hash), [sample.rename])
    }

    func testFileHistory() async throws {
        let sample = try await makeSampleHistory()
        func history(_ path: String) async throws -> [String] {
            try await service.commits(root: root, query: LogQuery(path: path)).map(\.hash)
        }
        // リネームの前まで辿る。
        let renamed = try await history("Sources/Cart/CartScreen.swift")
        XCTAssertEqual(renamed, [sample.rename, sample.first])
        let added = try await history("Sources/Cart/BadgeLabel.swift")
        XCTAssertEqual(added, [sample.badge])
        // `[` `]` を含む名前を、パターンではなく名前そのものとして扱う。
        let bracket = try await history("pages/[id].txt")
        XCTAssertEqual(bracket, [sample.rename, sample.first])
        let missing = try await history("no/such/file.txt")
        XCTAssertEqual(missing, [])
        let limited = try await service.commits(root: root, query: LogQuery(maxCount: 1, path: "Sources/Cart/CartScreen.swift"))
        XCTAssertEqual(limited.map(\.hash), [sample.rename])
    }

    func testFolderHistoryAndHistoryFromRef() async throws {
        let sample = try await makeSampleHistory()
        func history(_ scope: LogQuery.Scope, _ path: String, follows: Bool) async throws -> [String] {
            try await service.commits(root: root, query: LogQuery(scope: scope, path: path, followsRenames: follows)).map(\.hash)
        }
        // フォルダは、その中のどれかを変えたコミットが出る（マージは両方の親と中身が違うので出る）。
        let folder = try await history(.head, "Sources/Cart", follows: false)
        XCTAssertEqual(folder, [sample.merge, sample.rename, sample.badge, sample.first])
        let legacy = try await history(.head, "Sources/Legacy", follows: false)
        XCTAssertEqual(legacy, [sample.rename, sample.first])
        // タグやハッシュを起点にすると、それより後のコミットは出ない。
        let fromTag = try await history(.ref("refs/tags/v0.1.0"), "Sources/Cart", follows: false)
        XCTAssertEqual(fromTag, [sample.first])
        let fromHash = try await history(.ref(sample.badge), "README.md", follows: true)
        XCTAssertEqual(fromHash, [sample.badge, sample.first])
        // 作業ツリーから消えたファイルも、起点のコミットにあれば辿れる。
        let removed = try await history(.ref(sample.first), "Sources/Legacy/OldCart.swift", follows: true)
        XCTAssertEqual(removed, [sample.first])
    }

    // MARK: - 変更ファイル

    func testChangedFiles() async throws {
        let sample = try await makeSampleHistory()
        func files(_ commit: String) async throws -> [ChangedFile] {
            try await service.changedFiles(root: root, commit: commit).sorted { $0.path < $1.path }
        }
        // 最初のコミットは全部が追加。
        let first = try await files(sample.first)
        XCTAssertEqual(first, [
            ChangedFile(path: "README.md", status: .added),
            ChangedFile(path: "Sources/Cart/CartView.swift", status: .added),
            ChangedFile(path: "Sources/Legacy/OldCart.swift", status: .added),
            ChangedFile(path: "pages/[id].txt", status: .added),
        ])
        let badge = try await files(sample.badge)
        XCTAssertEqual(badge, [
            ChangedFile(path: "README.md", status: .modified),
            ChangedFile(path: "Sources/Cart/BadgeLabel.swift", status: .added),
        ])
        let rename = try await files(sample.rename)
        XCTAssertEqual(rename, [
            ChangedFile(path: "Sources/Cart/CartScreen.swift", status: .renamed, originalPath: "Sources/Cart/CartView.swift"),
            ChangedFile(path: "Sources/Legacy/OldCart.swift", status: .deleted),
            ChangedFile(path: "pages/[id].txt", status: .modified),
        ])
        // マージは 1 番目の親との差 = マージで入ってきた変更。
        let merge = try await files(sample.merge)
        XCTAssertEqual(merge, badge)
        // 参照の名前でも、注釈つきタグでも引ける。
        let byBranch = try await files("feature/cart-badge")
        XCTAssertEqual(byBranch, badge)
        let byAnnotatedTag = try await files("v0.2.0")
        XCTAssertEqual(byAnnotatedTag, merge)
    }

    // MARK: - ブランチ

    func testBranches() async throws {
        let sample = try await makeSampleHistory()
        let branches = try await service.branches(root: root)
        XCTAssertEqual(branches, BranchList(
            current: "main",
            local: [
                Branch(name: "feature/cart-badge", fullName: "refs/heads/feature/cart-badge", isRemote: false, commitHash: sample.badge),
                Branch(
                    name: "main", fullName: "refs/heads/main", isRemote: false, commitHash: sample.merge,
                    upstream: "origin/main", isCurrent: true
                ),
            ],
            remote: [Branch(name: "origin/main", fullName: "refs/remotes/origin/main", isRemote: true, commitHash: sample.rename)]
        ))

        try await runner.run(["checkout", "-q", "feature/cart-badge"], in: root)
        let switched = try await service.branches(root: root)
        XCTAssertEqual(switched.current, "feature/cart-badge")
        XCTAssertEqual(switched.local.map(\.isCurrent), [true, false])

        // ブランチ上にいない状態。
        try await runner.run(["checkout", "-q", "--detach", sample.first], in: root)
        let detached = try await service.branches(root: root)
        XCTAssertNil(detached.current)
        XCTAssertEqual(detached.local.map(\.isCurrent), [false, false])
        XCTAssertEqual(detached.local.map(\.name), ["feature/cart-badge", "main"])
        let commits = try await service.commits(root: root)
        XCTAssertEqual(commits.map(\.hash), [sample.first])
        XCTAssertTrue(commits[0].refs.contains(CommitRef(kind: .head, name: "HEAD")))
        XCTAssertFalse(commits[0].refs.contains { $0.isCurrent })
    }

    // MARK: - 枝分かれ図

    func testGraphOfRealHistory() async throws {
        let sample = try await makeSampleHistory()
        let commits = try await service.commits(root: root, query: LogQuery(scope: .all))
        let layout = GraphLayout.compute(commits)
        func edge(_ from: Int, _ to: Int, lane: Int) -> GraphEdge { GraphEdge(fromColumn: from, toColumn: to, lane: lane) }
        XCTAssertEqual(layout.rows, [
            GraphRow(hash: sample.merge, column: 0, lane: 0, outgoing: [edge(0, 0, lane: 0), edge(0, 1, lane: 1)], columnCount: 2),
            GraphRow(
                hash: sample.rename, column: 0, lane: 0, incoming: [edge(0, 0, lane: 0)], passing: [edge(1, 1, lane: 1)],
                outgoing: [edge(0, 0, lane: 0)], columnCount: 2
            ),
            GraphRow(
                hash: sample.badge, column: 1, lane: 1, incoming: [edge(1, 1, lane: 1)], passing: [edge(0, 0, lane: 0)],
                outgoing: [edge(1, 1, lane: 1)], columnCount: 2
            ),
            GraphRow(hash: sample.first, column: 0, lane: 0, incoming: [edge(0, 0, lane: 0), edge(1, 0, lane: 1)], columnCount: 2),
        ])

        // 途中まで読み込んだ状態（上限 2 件）でも、読み込んだ分の行は同じになる。
        let firstPage = try await service.commits(root: root, query: LogQuery(scope: .all, maxCount: 2))
        XCTAssertEqual(GraphLayout.compute(firstPage).rows, Array(layout.rows.prefix(2)))
    }
    // MARK: - 絞り込み（期間・マージ・最初の親・変更パス・ハッシュ）

    func testDateRangeFilter() async throws {
        let sample = try await makeSampleHistory()
        func at(_ minute: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(baseTime + minute * 60)) }
        func history(since: Date? = nil, until: Date? = nil) async throws -> [String] {
            try await service.commits(root: root, query: LogQuery(since: since, until: until)).map(\.hash)
        }
        let fromSecond = try await history(since: at(2))
        XCTAssertEqual(fromSecond, [sample.merge, sample.rename], "境目ちょうどのコミットは含む")
        let untilFirst = try await history(until: at(1))
        XCTAssertEqual(untilFirst, [sample.badge, sample.first], "境目ちょうどのコミットは含む")
        let between = try await history(since: at(1), until: at(2))
        XCTAssertEqual(between, [sample.rename, sample.badge])
        let none = try await history(since: at(10))
        XCTAssertEqual(none, [])
    }

    func testMergeAndFirstParentFilters() async throws {
        let sample = try await makeSampleHistory()
        let noMerges = try await service.commits(root: root, query: LogQuery(excludesMerges: true)).map(\.hash)
        XCTAssertEqual(noMerges, [sample.rename, sample.badge, sample.first])
        let firstParent = try await service.commits(root: root, query: LogQuery(firstParentOnly: true)).map(\.hash)
        XCTAssertEqual(firstParent, [sample.merge, sample.rename, sample.first])
        let both = try await service.commits(root: root, query: LogQuery(excludesMerges: true, firstParentOnly: true)).map(\.hash)
        XCTAssertEqual(both, [sample.rename, sample.first])
        // 作者の絞り込みと組み合わせる。
        let byAuthor = try await service.commits(
            root: root, query: LogQuery(authorSearch: "test user", excludesMerges: true)
        ).map(\.hash)
        XCTAssertEqual(byAuthor, [sample.rename, sample.first])
    }

    func testPathSearch() async throws {
        let sample = try await makeSampleHistory()
        func search(_ text: String, scope: LogQuery.Scope = .head) async throws -> [String] {
            try await service.commits(root: root, query: LogQuery(scope: scope, pathSearch: text)).map(\.hash)
        }
        // 大文字小文字を区別せず、パスの途中の文字でも当たる。
        let screen = try await search("cartscreen")
        XCTAssertEqual(screen, [sample.rename])
        let folder = try await search("LEGACY/")
        XCTAssertEqual(folder, [sample.rename, sample.first])
        // `[` はパターンではなく文字どおり。
        let bracket = try await search("[id")
        XCTAssertEqual(bracket, [sample.rename, sample.first])
        let star = try await search("*")
        XCTAssertEqual(star, [], "`*` という文字を含むパスは無い")
        let badge = try await search("badgelabel", scope: .all)
        XCTAssertEqual(badge, [sample.badge])
    }

    /// 変更の中身で探す。`-S` は文字の数が変わったコミットだけ（行を動かしただけのコミットは出ない）、
    /// `-G` は追加・削除した行が正規表現に当たるコミット（数が変わらなくても出る）。
    func testContentSearchDistinguishesOccurrencesAndChangedLines() async throws {
        try write("Cart.swift", "func applyCoupon() {}\nlet total = 0\n")
        try await runDated(["add", "-A"], minute: 0)
        try await runDated(["commit", "-m", "Add coupon"], minute: 0)
        let add = try await head()
        try write("Cart.swift", "let total = 0\nfunc applyCoupon() {}\n")   // 行を動かしただけ（数は同じ）
        try await runDated(["commit", "-am", "Move coupon"], minute: 1)
        let move = try await head()
        try write("README.md", "sample-shop\n")
        try await runDated(["add", "-A"], minute: 2)
        try await runDated(["commit", "-m", "Add readme"], minute: 2)
        let readme = try await head()
        try write("Cart.swift", "let total = 0\nfunc applyDiscount() {}\n")
        try await runDated(["commit", "-am", "Rename coupon"], minute: 3)
        let rename = try await head()

        func search(_ text: String, _ field: LogSearchField, ignoresCase: Bool = true, pathFilter: LogPathFilter? = nil) async throws -> [String] {
            let query = LogDisplay.query(
                scope: .current, searchText: text, searchField: field, pageSize: 200, skip: 0, pathFilter: pathFilter,
                ignoresCase: ignoresCase
            )
            return try await service.commits(root: root, query: query).map(\.hash)
        }

        let occurrences = try await search("applyCoupon", .addedOrRemovedText)
        XCTAssertEqual(occurrences, [rename, add], "-S は行を動かしただけのコミットを出さない")
        let changedLines = try await search("applyCoupon", .changedLines)
        XCTAssertEqual(changedLines, [rename, move, add], "-G は数が変わらなくても、変わった行に当たれば出す")
        let regex = try await search("apply(Coupon|Discount)", .changedLines)
        XCTAssertEqual(regex, [rename, move, add])
        let literal = try await search("apply(Coupon|Discount)", .addedOrRemovedText)
        XCTAssertEqual(literal, [], "-S は文字どおりに探す（正規表現として読まない）")
        let ignoringCase = try await search("APPLYCOUPON", .addedOrRemovedText)
        XCTAssertEqual(ignoringCase, [rename, add])
        let exactCase = try await search("APPLYCOUPON", .addedOrRemovedText, ignoresCase: false)
        XCTAssertEqual(exactCase, [])
        let withPath = try await search("sample-shop", .addedOrRemovedText, pathFilter: LogPathFilter(path: "README.md", isFolder: false))
        XCTAssertEqual(withPath, [readme])

        // 統計も同じ条件で数える（shortlog は -S で絞れないので、作者は git log で数える）。
        let query = LogDisplay.query(scope: .current, searchText: "applyCoupon", searchField: .addedOrRemovedText, pageSize: 200, skip: 0)
        let authors = try await service.authorCounts(root: root, query: query)
        XCTAssertEqual(authors, [AuthorCommitCount(name: "Test User", email: "test@example.invalid", count: 2)])
        let dates = try await service.commitDates(root: root, query: query)
        XCTAssertEqual(dates.count, 2)

        // 正規表現の誤りは git の失敗として返る。
        do {
            _ = try await search("(", .changedLines)
            XCTFail("閉じていない括弧では失敗するはず")
        } catch let error as GitError {
            XCTAssertFalse(error.stderr.isEmpty)
        }
    }

    /// 変更の中身の検索は、呼び出した Task をキャンセルすると git を止めて `CancellationError` になる。
    func testContentSearchCanBeCancelled() async throws {
        try write("Cart.swift", "func applyCoupon() {}\n")
        try await runDated(["add", "-A"], minute: 0)
        try await runDated(["commit", "-m", "Add coupon"], minute: 0)
        let service = self.service!
        let root = self.root
        let task = Task {
            // 始まる前にキャンセルされた状態で呼ぶ（短い履歴では、走っている途中に止めるのを確実に起こせないため）。
            withUnsafeCurrentTask { $0?.cancel() }
            return try await service.commits(root: root, query: LogQuery(contentSearch: "applyCoupon"))
        }
        do {
            _ = try await task.value
            XCTFail("キャンセルしたのに結果が返った")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testHashSearchShowsOnlyThatCommit() async throws {
        let sample = try await makeSampleHistory()
        let short = String(sample.badge.prefix(7))
        let found = try await service.commits(root: root, query: LogQuery(scope: .ref(short), noWalk: true)).map(\.hash)
        XCTAssertEqual(found, [sample.badge])
        do {
            _ = try await service.commits(root: root, query: LogQuery(scope: .ref("0000000"), noWalk: true))
            XCTFail("無いハッシュでは失敗するはず")
        } catch let error as GitError {
            XCTAssertFalse(error.stderr.isEmpty)
        }
    }

    // MARK: - 統計

    func testStatistics() async throws {
        let sample = try await makeSampleHistory()
        let authors = try await service.authorCounts(root: root)
        XCTAssertEqual(authors, [
            AuthorCommitCount(name: "Test User", email: "test@example.invalid", count: 3),
            AuthorCommitCount(name: "Sample Dev", email: "dev@example.invalid", count: 1),
        ])
        let noMerges = try await service.authorCounts(root: root, query: LogQuery(excludesMerges: true))
        XCTAssertEqual(noMerges.map(\.count), [2, 1])
        let feature = try await service.authorCounts(root: root, query: LogQuery(scope: .ref("feature/cart-badge")))
        XCTAssertEqual(feature.map(\.count).reduce(0, +), 2)
        let readme = try await service.authorCounts(root: root, query: LogQuery(path: "README.md", followsRenames: false))
        XCTAssertEqual(readme.map(\.count).reduce(0, +), 2, "最初のコミットと badge")

        let dates = try await service.commitDates(root: root)
        XCTAssertEqual(dates, (0..<4).reversed().map { Date(timeIntervalSince1970: TimeInterval(baseTime + $0 * 60)) })
        let all = try await service.commitDates(root: root, query: LogQuery(scope: .all, since: Date(timeIntervalSince1970: TimeInterval(baseTime + 120))))
        XCTAssertEqual(all.count, 2)
        _ = sample
    }

    func testStatisticsWithoutCommits() async throws {
        let authors = try await service.authorCounts(root: root)
        XCTAssertEqual(authors, [])
        let dates = try await service.commitDates(root: root)
        XCTAssertEqual(dates, [])
    }

    // MARK: - コミットの詳細

    func testCommitDetailAndContainment() async throws {
        let sample = try await makeSampleHistory()
        let badge = try await service.commitDetail(root: root, commit: sample.badge)
        XCTAssertEqual(badge.committerName, "Test User")
        XCTAssertEqual(badge.committerEmail, "test@example.invalid")
        XCTAssertEqual(badge.committerDate, Date(timeIntervalSince1970: TimeInterval(baseTime + 60)))
        XCTAssertEqual(badge.message, "Add cart badge [WIP]\n\nバッジに数を表示する。\n2 行目\tタブつき。\n\n- 99 を超えたら 99+ と表示\n- 絵文字 🛒 も使える")
        let commits = try await service.commits(root: root)
        XCTAssertTrue(LogDisplay.committerDiffers(commits[2], badge))
        XCTAssertFalse(LogDisplay.commitDateDiffers(commits[2], badge))
        let first = try await service.commitDetail(root: root, commit: "v0.1.0")
        XCTAssertFalse(LogDisplay.committerDiffers(commits[3], first))
        XCTAssertEqual(first.message, "最初のコミット")

        let containsBadge = try await service.containment(root: root, commit: sample.badge)
        XCTAssertEqual(containsBadge, CommitContainment(localBranches: ["feature/cart-badge", "main"], remoteBranches: [], tags: ["v0.2.0"]))
        let containsFirst = try await service.containment(root: root, commit: sample.first)
        XCTAssertEqual(containsFirst, CommitContainment(
            localBranches: ["feature/cart-badge", "main"], remoteBranches: ["origin/main"], tags: ["v0.1.0", "v0.2.0"]
        ))
        do {
            _ = try await service.commitDetail(root: root, commit: "no-such-commit")
            XCTFail("無いコミットでは失敗するはず")
        } catch is GitError {}
    }

    func testWorkingTreeDiff() async throws {
        let sample = try await makeSampleHistory()
        let clean = try await service.workingTreeDiff(root: root, commit: sample.merge)
        XCTAssertEqual(clean, [])
        try write("README.md", "sample-shop\n\n手元で書き換えた。\n")
        let changed = try await service.workingTreeDiff(root: root, commit: sample.merge)
        XCTAssertEqual(changed.map(\.path), ["README.md"])
        // 古いコミットとの比較は、その後のコミットの変更も含む。
        let fromFirst = try await service.workingTreeDiff(root: root, commit: sample.first)
        XCTAssertTrue(fromFirst.contains { $0.path == "Sources/Cart/BadgeLabel.swift" })
        XCTAssertTrue(fromFirst.contains { $0.path == "README.md" })
    }
}
