import XCTest
@testable import TerrapinCore

/// 固定の文字列で `git log` の解析を確かめる。名前はすべて架空。
final class LogParserTests: XCTestCase {
    private func hash(_ character: Character) -> String {
        String(repeating: character, count: 40)
    }

    /// `LogParser.format` の順に項目を並べた 1 件ぶん（NUL 区切り、終端の NUL つき）。
    private func record(
        hash: String, short: String = "abc1234", parents: [String] = [], name: String = "Test User",
        email: String = "test@example.invalid", refs: String = "", subject: String, body: String = "",
        seconds: String = "1700000000"
    ) -> String {
        [hash, short, parents.joined(separator: " "), name, email, refs, subject, body, seconds]
            .joined(separator: "\0") + "\0"
    }

    private func parse(_ text: String) throws -> [Commit] {
        try LogParser.parse(Data(text.utf8))
    }

    func testFormatHasDeclaredFieldCount() {
        XCTAssertEqual(LogParser.format.components(separatedBy: "%x00").count, LogParser.fieldCount)
        XCTAssertTrue(LogParser.format.hasSuffix("%at"), "最後の項目は空にならないものにしておく")
        XCTAssertTrue(LogParser.outputArguments.contains("-z"))
        XCTAssertTrue(LogParser.outputArguments.contains("--format=" + LogParser.format))
    }

    func testEmptyOutput() throws {
        XCTAssertEqual(try parse(""), [])
    }

    func testSingleCommitWithoutBodyOrParents() throws {
        let commits = try parse(record(hash: hash("a"), short: "aaaaaaa", subject: "最初のコミット"))
        XCTAssertEqual(commits, [Commit(
            hash: hash("a"), shortHash: "aaaaaaa", parents: [], authorName: "Test User",
            authorEmail: "test@example.invalid", authorDate: Date(timeIntervalSince1970: 1_700_000_000),
            subject: "最初のコミット", body: "", refs: []
        )])
    }

    func testParentCounts() throws {
        let text = record(hash: hash("c"), parents: [hash("b"), hash("d")], subject: "Merge branch 'feature/cart-badge'")
            + record(hash: hash("b"), parents: [hash("a")], subject: "second")
            + record(hash: hash("a"), subject: "first")
        let commits = try parse(text)
        XCTAssertEqual(commits.map(\.parents), [[hash("b"), hash("d")], [hash("a")], []])
        XCTAssertEqual(commits.map(\.subject), ["Merge branch 'feature/cart-badge'", "second", "first"])
    }

    func testSubjectWithSeparatorLikeCharacters() throws {
        // タブ、縦棒、コンマ、他の方式で区切りに使われがちな制御文字（0x1e / 0x1f）、日本語、絵文字。
        let subject = "修正:\tカート | 数量, 合計 \u{1e}区切り\u{1f}風 %x00 %H 🛒✨"
        let commits = try parse(
            record(hash: hash("b"), parents: [hash("a")], subject: subject, body: "本文\n")
                + record(hash: hash("a"), subject: "first")
        )
        XCTAssertEqual(commits.count, 2)
        XCTAssertEqual(commits[0].subject, subject)
        XCTAssertEqual(commits[0].body, "本文")
        XCTAssertEqual(commits[1].subject, "first")
    }

    func testMultilineBody() throws {
        let body = "1 段落目の 1 行目\n1 段落目の 2 行目\n\n- 箇条書き\tタブつき\n- 絵文字 🐢\n\n    字下げした行\n"
        let commits = try parse(
            record(hash: hash("b"), parents: [hash("a")], subject: "カートにバッジを追加", body: body)
                + record(hash: hash("a"), subject: "first", body: "")
        )
        XCTAssertEqual(commits[0].body, "1 段落目の 1 行目\n1 段落目の 2 行目\n\n- 箇条書き\tタブつき\n- 絵文字 🐢\n\n    字下げした行")
        XCTAssertEqual(commits[1].body, "")
    }

    func testAuthorAndDate() throws {
        let commits = try parse(record(
            hash: hash("a"), name: "見本 太郎", email: "sample+shop@example.invalid", subject: "s", seconds: "86400"
        ))
        XCTAssertEqual(commits[0].authorName, "見本 太郎")
        XCTAssertEqual(commits[0].authorEmail, "sample+shop@example.invalid")
        XCTAssertEqual(commits[0].authorDate, Date(timeIntervalSince1970: 86_400))
    }

    func testAcceptsOutputWithoutFinalTerminator() throws {
        // `-z` の NUL が「終端」ではなく「区切り」として出ても読めること。
        var text = record(hash: hash("b"), parents: [hash("a")], subject: "second") + record(hash: hash("a"), subject: "first")
        text.removeLast()
        XCTAssertEqual(try parse(text).map(\.subject), ["second", "first"])
    }

    func testSha256Hashes() throws {
        let long = String(repeating: "0123456789abcdef", count: 4)
        XCTAssertEqual(try parse(record(hash: long, subject: "s")).first?.hash, long)
    }

    func testBrokenOutputThrows() {
        // 項目が足りない。
        XCTAssertThrowsError(try parse([hash("a"), "aaaaaaa", "", "Test User"].joined(separator: "\0") + "\0")) {
            XCTAssertTrue($0 is LogParseError)
        }
        // ハッシュの位置にハッシュでないものがある。
        XCTAssertThrowsError(try parse(record(hash: "not-a-hash", subject: "s"))) { XCTAssertTrue($0 is LogParseError) }
        // 日時が数字でない。
        XCTAssertThrowsError(try parse(record(hash: hash("a"), subject: "s", seconds: "yesterday"))) {
            XCTAssertTrue($0 is LogParseError)
        }
        // 親がハッシュでない。
        XCTAssertThrowsError(try parse(record(hash: hash("a"), parents: ["zzz"], subject: "s"))) {
            XCTAssertTrue($0 is LogParseError)
        }
    }

    // MARK: - 参照

    func testRefsInFullForm() throws {
        let refs = "HEAD -> refs/heads/main, tag: refs/tags/v0.1.0, refs/remotes/origin/main, refs/remotes/origin/HEAD, "
            + "refs/heads/feature/cart-badge, refs/stash"
        let commits = try parse(record(hash: hash("a"), refs: refs, subject: "s"))
        XCTAssertEqual(commits[0].refs, [
            CommitRef(kind: .head, name: "HEAD"),
            CommitRef(kind: .localBranch, name: "main", isCurrent: true),
            CommitRef(kind: .tag, name: "v0.1.0"),
            CommitRef(kind: .remoteBranch, name: "origin/main"),
            CommitRef(kind: .remoteBranch, name: "origin/HEAD"),
            CommitRef(kind: .localBranch, name: "feature/cart-badge"),
            CommitRef(kind: .other, name: "refs/stash"),
        ])
    }

    func testRefsInShortForm() {
        XCTAssertEqual(LogParser.parseRefs("HEAD -> main, origin/main, tag: v0.1.0", remoteNames: ["origin"]), [
            CommitRef(kind: .head, name: "HEAD"),
            CommitRef(kind: .localBranch, name: "main", isCurrent: true),
            CommitRef(kind: .remoteBranch, name: "origin/main"),
            CommitRef(kind: .tag, name: "v0.1.0"),
        ])
        // `/` を含むローカルのブランチは、リモートの名前で始まらない限りローカル。
        XCTAssertEqual(LogParser.parseRefs("feature/cart-badge, backup/main", remoteNames: ["origin", "backup"]), [
            CommitRef(kind: .localBranch, name: "feature/cart-badge"),
            CommitRef(kind: .remoteBranch, name: "backup/main"),
        ])
    }

    func testDetachedHeadAndEmptyRefs() {
        XCTAssertEqual(LogParser.parseRefs("HEAD, refs/heads/main"), [
            CommitRef(kind: .head, name: "HEAD"),
            CommitRef(kind: .localBranch, name: "main"),
        ])
        XCTAssertEqual(LogParser.parseRefs(""), [])
    }

    func testRefNamesWithCommaAndJapanese() {
        // ブランチ名にコンマや日本語があっても、区切り（コンマ + 空白）とは取り違えない。
        XCTAssertEqual(LogParser.parseRefs("refs/heads/fix/a,b, tag: refs/tags/リリース,1, refs/heads/機能/カート"), [
            CommitRef(kind: .localBranch, name: "fix/a,b"),
            CommitRef(kind: .tag, name: "リリース,1"),
            CommitRef(kind: .localBranch, name: "機能/カート"),
        ])
    }

    func testUnprefixedNameInFullFormIsOther() {
        // 浅いクローンの境界に付く `grafted` のような、参照ではない印。
        XCTAssertEqual(LogParser.parseRefs("grafted, refs/heads/main"), [
            CommitRef(kind: .other, name: "grafted"),
            CommitRef(kind: .localBranch, name: "main"),
        ])
    }

    // MARK: - 変更ファイル・ブランチ一覧

    func testChangedFiles() throws {
        let text = "A\0Sources/Cart/BadgeLabel.swift\0M\0ドキュメント/設計 メモ.md\0D\0Sources/Legacy/OldCart.swift\0"
            + "R100\0Sources/Cart/CartView.swift\0Sources/Cart/CartScreen.swift\0C75\0a\tb.txt\0c d.txt\0T\0link\0"
        XCTAssertEqual(try LogService.parseChangedFiles(Data(text.utf8)), [
            ChangedFile(path: "Sources/Cart/BadgeLabel.swift", status: .added),
            ChangedFile(path: "ドキュメント/設計 メモ.md", status: .modified),
            ChangedFile(path: "Sources/Legacy/OldCart.swift", status: .deleted),
            ChangedFile(path: "Sources/Cart/CartScreen.swift", status: .renamed, originalPath: "Sources/Cart/CartView.swift"),
            ChangedFile(path: "c d.txt", status: .copied, originalPath: "a\tb.txt"),
            ChangedFile(path: "link", status: .typeChanged),
        ])
        XCTAssertEqual(try LogService.parseChangedFiles(Data()), [])
    }

    func testBrokenChangedFilesThrows() {
        XCTAssertThrowsError(try LogService.parseChangedFiles(Data("R100\0only-one-path\0".utf8)))
        XCTAssertThrowsError(try LogService.parseChangedFiles(Data("?\0path\0".utf8)))
        XCTAssertThrowsError(try LogService.parseChangedFiles(Data("M\0".utf8)))
    }

    func testBranches() throws {
        let text = [
            "refs/heads/feature/cart-badge\0\(hash("b"))\0\0",
            "refs/heads/main\0\(hash("a"))\0refs/remotes/origin/main\0",
            "refs/remotes/origin/HEAD\0\(hash("a"))\0\0refs/remotes/origin/main",
            "refs/remotes/origin/main\0\(hash("a"))\0\0",
        ].joined(separator: "\n") + "\n"
        let list = try LogService.parseBranches(Data(text.utf8), current: "main")
        XCTAssertEqual(list, BranchList(
            current: "main",
            local: [
                Branch(name: "feature/cart-badge", fullName: "refs/heads/feature/cart-badge", isRemote: false, commitHash: hash("b")),
                Branch(
                    name: "main", fullName: "refs/heads/main", isRemote: false, commitHash: hash("a"),
                    upstream: "origin/main", isCurrent: true
                ),
            ],
            remote: [Branch(name: "origin/main", fullName: "refs/remotes/origin/main", isRemote: true, commitHash: hash("a"))]
        ))
        XCTAssertEqual(try LogService.parseBranches(Data(), current: nil), BranchList())
        XCTAssertThrowsError(try LogService.parseBranches(Data("refs/heads/main\n".utf8), current: nil))
    }

    // MARK: - 引数

    func testLogArguments() {
        XCTAssertEqual(LogService.logArguments(LogQuery()), ["log"] + LogParser.outputArguments + ["--date-order"])
        XCTAssertEqual(
            LogService.logArguments(LogQuery(
                scope: .ref("feature/cart-badge"), maxCount: 50, skip: 100, messageSearch: "バッジ [WIP]",
                authorSearch: "test", path: "pages/[id].txt"
            )),
            ["log"] + LogParser.outputArguments + [
                "--date-order", "--max-count=50", "--skip=100", "--regexp-ignore-case", "--fixed-strings",
                "--grep=バッジ [WIP]", "--author=test", "--follow", "--end-of-options", "feature/cart-badge",
                "--", ":(literal)pages/[id].txt",
            ]
        )
        // フォルダの履歴はリネームを辿らない（`--follow` は 1 つのファイルにしか使えない）。
        XCTAssertEqual(
            LogService.logArguments(LogQuery(scope: .ref("refs/tags/v0.1.0"), path: "Sources/Cart", followsRenames: false)),
            ["log"] + LogParser.outputArguments + [
                "--date-order", "--end-of-options", "refs/tags/v0.1.0", "--", ":(literal)Sources/Cart",
            ]
        )
        XCTAssertEqual(
            LogService.logArguments(LogQuery(scope: .all, messageSearch: "", authorSearch: "", path: "")),
            ["log"] + LogParser.outputArguments + ["--date-order", "--exclude=refs/terrapin/*", "--all"]
        )
    }
    func testLogArgumentsWithFilters() {
        let since = Date(timeIntervalSince1970: 1_700_000_000)
        let until = Date(timeIntervalSince1970: 1_700_086_399.5)
        XCTAssertEqual(
            LogService.logArguments(LogQuery(
                scope: .all, maxCount: 200, authorSearch: "dev", since: since, until: until, excludesMerges: true,
                firstParentOnly: true
            )),
            ["log"] + LogParser.outputArguments + [
                "--date-order", "--max-count=200", "--regexp-ignore-case", "--fixed-strings", "--author=dev",
                "--no-merges", "--first-parent", "--since=@1700000000 +0000", "--until=@1700086399 +0000", "--exclude=refs/terrapin/*", "--all",
            ]
        )
        // 変更パスの検索。記号は文字どおりにする。
        XCTAssertEqual(
            LogService.logArguments(LogQuery(pathSearch: "pages/[id]*?\\x")),
            ["log"] + LogParser.outputArguments + ["--date-order", "--", ":(icase)*pages/\\[id\\]\\*\\?\\\\x*"]
        )
        // パスで絞っているときは、変更パスの検索を使わない。
        XCTAssertEqual(
            LogService.logArguments(LogQuery(path: "README.md", followsRenames: false, pathSearch: "cart")),
            ["log"] + LogParser.outputArguments + ["--date-order", "--", ":(literal)README.md"]
        )
        // 変更の中身。-S は文字どおり、-G は正規表現。大文字小文字の区別は検索語と同じ指定に従う。
        // メッセージの検索の解釈（--fixed-strings など）は、メッセージがあるときだけ付ける。
        XCTAssertEqual(
            LogService.logArguments(LogQuery(contentSearch: "-applyCoupon(")),
            ["log"] + LogParser.outputArguments + ["--date-order", "--regexp-ignore-case", "-S-applyCoupon("]
        )
        XCTAssertEqual(
            LogService.logArguments(LogQuery(messageSearch: "fix", ignoresCase: false, contentSearch: "apply.*", contentSearchKind: .changedLines)),
            ["log"] + LogParser.outputArguments + ["--date-order", "--fixed-strings", "--grep=fix", "-Gapply.*"]
        )
        // ハッシュで探すときは、そのコミットだけ。
        XCTAssertEqual(
            LogService.logArguments(LogQuery(scope: .ref("1a2b3c4"), maxCount: 200, noWalk: true)),
            ["log"] + LogParser.outputArguments + ["--date-order", "--max-count=200", "--no-walk", "--end-of-options", "1a2b3c4"]
        )
    }

    func testShortlogAndTimestampArguments() {
        XCTAssertEqual(LogService.shortlogArguments(LogQuery()), ["shortlog", "-sne", "HEAD"])
        XCTAssertEqual(
            LogService.shortlogArguments(LogQuery(scope: .ref("main"), maxCount: 10, skip: 5, excludesMerges: true)),
            ["shortlog", "-sne", "--no-merges", "--end-of-options", "main"],
            "件数の上限と読み飛ばしは数えるときに使わない"
        )
        XCTAssertEqual(
            LogService.shortlogArguments(LogQuery(scope: .all, path: "Sources")),
            ["shortlog", "-sne", "--exclude=refs/terrapin/*", "--all", "--", ":(literal)Sources"]
        )
        XCTAssertEqual(LogService.timestampArguments(LogQuery()), ["log", "--format=%at"])
        XCTAssertEqual(
            LogService.timestampArguments(LogQuery(scope: .all, messageSearch: "fix")),
            ["log", "--format=%at", "--regexp-ignore-case", "--fixed-strings", "--grep=fix", "--exclude=refs/terrapin/*", "--all"]
        )
    }

    func testCommitDetailAndContainmentArguments() {
        XCTAssertEqual(
            LogService.commitDetailArguments("abc"),
            ["show", "-s", "--no-show-signature", "--format=%cn%x00%ce%x00%ct%x00%B", "--end-of-options", "abc^{commit}"]
        )
        XCTAssertEqual(
            LogService.containmentArguments("-x"),
            ["for-each-ref", "--format=%(refname)%00%(symref)", "--contains=-x", "refs/heads", "refs/remotes", "refs/tags"]
        )
    }

    func testParseCommitDetail() throws {
        let data = Data("Sample Dev\0dev@example.invalid\01700000060\0件名\n\n本文\0っぽい\n\n".utf8)
        let detail = try LogService.parseCommitDetail(data)
        XCTAssertEqual(detail, CommitDetail(
            committerName: "Sample Dev", committerEmail: "dev@example.invalid",
            committerDate: Date(timeIntervalSince1970: 1_700_000_060), message: "件名\n\n本文\0っぽい"
        ))
        XCTAssertThrowsError(try LogService.parseCommitDetail(Data("a\0b\0not-a-number\0msg".utf8)))
        XCTAssertThrowsError(try LogService.parseCommitDetail(Data("a\0b".utf8)))
    }

    func testParseContainment() throws {
        let data = Data((
            "refs/heads/main\0\nrefs/heads/feature/cart-badge\0\nrefs/remotes/origin/HEAD\0refs/remotes/origin/main\n"
                + "refs/remotes/origin/main\0\nrefs/tags/v0.1.0\0\n"
        ).utf8)
        XCTAssertEqual(try LogService.parseContainment(data), CommitContainment(
            localBranches: ["main", "feature/cart-badge"], remoteBranches: ["origin/main"], tags: ["v0.1.0"]
        ))
        XCTAssertEqual(try LogService.parseContainment(Data()), CommitContainment())
        XCTAssertTrue(CommitContainment().isEmpty)
        XCTAssertThrowsError(try LogService.parseContainment(Data("refs/stash\0\n".utf8)))
        XCTAssertThrowsError(try LogService.parseContainment(Data("refs/heads/main\n".utf8)))
    }
}
