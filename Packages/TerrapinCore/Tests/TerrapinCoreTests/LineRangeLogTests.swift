import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 行の範囲の履歴（`git log -L`）の、引数の組み立て・出力の読み方・行番号の直し方。名前はすべて架空。
final class LineRangeLogTests: XCTestCase {
    // MARK: - 範囲

    func testRangeRejectsImpossibleValues() {
        XCTAssertNil(LogLineRange(start: 0, end: 3))
        XCTAssertNil(LogLineRange(start: 5, end: 4))
        XCTAssertEqual(LogLineRange(start: 3, end: 3)?.count, 1)
        XCTAssertEqual(LogLineRange(start: 12, end: 20)?.displayText, "12-20")
        XCTAssertEqual(LogLineRange(start: 7, end: 7)?.displayText, "7")
    }

    func testPathFilterDropsRangeForFolders() throws {
        let range = try XCTUnwrap(LogLineRange(start: 2, end: 4))
        XCTAssertNil(LogPathFilter(path: "Sources", isFolder: true, lineRange: range).lineRange)
        let file = LogPathFilter(path: "Sources/Cart.swift", isFolder: false, lineRange: range)
        XCTAssertEqual(file.displayText, "Sources/Cart.swift:2-4")
        XCTAssertEqual(LogPathFilter(path: "Sources/Cart.swift", isFolder: false).displayText, "Sources/Cart.swift")
    }

    // MARK: - 引数

    private func lineQuery(_ configure: (inout LogQuery) -> Void = { _ in }) throws -> LogQuery {
        var query = LogQuery(maxCount: 200, path: "Sources/Cart.swift")
        query.lineRange = try XCTUnwrap(LogLineRange(start: 12, end: 20))
        configure(&query)
        return query
    }

    func testArgumentsUseLineOptionWithoutPathspecOrFollow() throws {
        let arguments = LogService.logArguments(try lineQuery())
        XCTAssertEqual(arguments, [
            "log", "--decorate=full", "--format=" + LineRangeLogParser.format, "--no-color", "--no-ext-diff",
            "--date-order", "--max-count=200", "-L12,20:Sources/Cart.swift",
        ])
        XCTAssertFalse(arguments.contains("--follow"))
        XCTAssertFalse(arguments.contains("--"))
        XCTAssertFalse(arguments.contains("-z"))
    }

    func testArgumentsKeepFiltersThatWorkWithLineOption() throws {
        let arguments = LogService.logArguments(try lineQuery {
            $0.skip = 200
            $0.messageSearch = "税"
            $0.authorSearch = "Kana"
            $0.excludesMerges = true
            $0.firstParentOnly = true
            $0.since = Date(timeIntervalSince1970: 1_700_000_000)
        })
        XCTAssertTrue(arguments.contains("--skip=200"))
        XCTAssertTrue(arguments.contains("--grep=税"))
        XCTAssertTrue(arguments.contains("--author=Kana"))
        XCTAssertTrue(arguments.contains("--no-merges"))
        XCTAssertTrue(arguments.contains("--first-parent"))
        XCTAssertTrue(arguments.contains("--since=@1700000000 +0000"))
    }

    func testArgumentsDropWhatLineOptionCannotTake() throws {
        let arguments = LogService.logArguments(try lineQuery {
            $0.scope = .all
            $0.pathSearch = "Cart"
            $0.contentSearch = "total"
            $0.noWalk = true
        })
        XCTAssertFalse(arguments.contains("--all"))
        XCTAssertFalse(arguments.contains("--no-walk"))
        XCTAssertFalse(arguments.contains { $0.hasPrefix("-S") || $0.hasPrefix("-G") })
        XCTAssertFalse(arguments.contains { $0.hasPrefix(":(") })
    }

    func testArgumentsStartFromGivenRevision() throws {
        let arguments = LogService.logArguments(try lineQuery { $0.scope = .ref("-odd-name") })
        XCTAssertEqual(Array(arguments.suffix(3)), ["-L12,20:Sources/Cart.swift", "--end-of-options", "-odd-name"])
    }

    func testRangeWithoutPathFallsBackToPlainLog() throws {
        var query = LogQuery(maxCount: 10)
        query.lineRange = try XCTUnwrap(LogLineRange(start: 1, end: 2))
        XCTAssertTrue(LogService.logArguments(query).contains("-z"))
    }

    // MARK: - 検索の対象と条件

    func testQueryFromDisplayCarriesRangeAndSkipsUnavailableSearches() throws {
        let range = try XCTUnwrap(LogLineRange(start: 3, end: 9))
        let filter = LogPathFilter(path: "Sources/Cart.swift", isFolder: false, lineRange: range)
        func query(_ field: LogSearchField) -> LogQuery {
            LogDisplay.query(scope: .current, searchText: "abcd1234", searchField: field, pageSize: 50, skip: 0, pathFilter: filter)
        }
        XCTAssertEqual(query(.message).lineRange, range)
        XCTAssertEqual(query(.message).messageSearch, "abcd1234")
        XCTAssertEqual(query(.author).authorSearch, "abcd1234")
        XCTAssertEqual(query(.hash).scope, .head)
        XCTAssertFalse(query(.hash).noWalk)
        XCTAssertNil(query(.addedOrRemovedText).contentSearch)
        XCTAssertNil(query(.changedLines).contentSearch)
        XCTAssertNil(query(.path).pathSearch)
    }

    func testSearchFieldAvailability() throws {
        let range = try XCTUnwrap(LogLineRange(start: 3, end: 9))
        let lines = LogPathFilter(path: "Sources/Cart.swift", isFolder: false, lineRange: range)
        let file = LogPathFilter(path: "Sources/Cart.swift", isFolder: false)
        for field in LogSearchField.allCases {
            XCTAssertTrue(LogDisplay.isAvailable(field, pathFilter: nil), "\(field)")
        }
        XCTAssertEqual(LogSearchField.allCases.filter { LogDisplay.isAvailable($0, pathFilter: file) },
                       [.message, .author, .hash, .addedOrRemovedText, .changedLines])
        XCTAssertEqual(LogSearchField.allCases.filter { LogDisplay.isAvailable($0, pathFilter: lines) }, [.message, .author])
    }

    // MARK: - 出力の読み方

    private let first = String(repeating: "a", count: 40)
    private let second = String(repeating: "b", count: 40)

    private func record(_ hash: String, parents: String, subject: String, body: String = "") -> String {
        "\u{0}\(hash)\u{0}\(hash.prefix(7))\u{0}\(parents)\u{0}Kana Sample\u{0}kana@example.invalid\u{0}\u{0}\(subject)\u{0}\(body)\u{0}1700000000\u{0}"
    }

    func testParsesCommitsAndTheirPatches() throws {
        let output = record(second, parents: first, subject: "税の計算を直す", body: "本文\n2 行目\n")
            + "\n\ndiff --git a/Cart.swift b/Cart.swift\n--- a/Cart.swift\n+++ b/Cart.swift\n@@ -2,2 +2,2 @@\n let a = 1\n-let tax = 8\n+let tax = 10\n\n"
            + record(first, parents: "", subject: "最初")
            + "\n\ndiff --git a/Cart.swift b/Cart.swift\n--- /dev/null\n+++ b/Cart.swift\n@@ -0,0 +2,2 @@\n+let a = 1\n+let tax = 8\n"
        let page = try LineRangeLogParser.parse(Data(output.utf8))
        XCTAssertEqual(page.commits.map(\.hash), [second, first])
        XCTAssertEqual(page.commits[0].subject, "税の計算を直す")
        XCTAssertEqual(page.commits[0].body, "本文\n2 行目")
        XCTAssertEqual(page.commits[0].parents, [first])
        let patch = try XCTUnwrap(page.patches[second])
        XCTAssertTrue(patch.hasPrefix("diff --git a/Cart.swift b/Cart.swift\n"))
        XCTAssertTrue(patch.hasSuffix("+let tax = 10\n"))
        let diff = try XCTUnwrap(try DiffParser.parse(patch).first)
        XCTAssertEqual(diff.path, "Cart.swift")
        XCTAssertEqual(diff.hunks.count, 1)
        let added = try XCTUnwrap(try DiffParser.parse(try XCTUnwrap(page.patches[first])).first)
        XCTAssertEqual(added.kind, .added)
    }

    func testCommitWithoutPatchHasNoEntry() throws {
        let page = try LineRangeLogParser.parse(Data((record(first, parents: "", subject: "最初") + "\n").utf8))
        XCTAssertEqual(page.commits.count, 1)
        XCTAssertTrue(page.patches.isEmpty)
    }

    func testEmptyOutputIsNoCommits() throws {
        XCTAssertEqual(try LineRangeLogParser.parse(Data()).commits, [])
    }

    func testBrokenOutputThrows() {
        XCTAssertThrowsError(try LineRangeLogParser.parse(Data("fatal: something\n".utf8)))
        XCTAssertThrowsError(try LineRangeLogParser.parse(Data("\u{0}abc\u{0}def\u{0}".utf8)))
    }

    // MARK: - 作業ツリーの行番号を HEAD の行番号に直す

    func testChangeSpansReadHunkHeaders() {
        let diff = """
        diff --git a/Cart.swift b/Cart.swift
        index 1111111..2222222 100644
        --- a/Cart.swift
        +++ b/Cart.swift
        @@ -3 +3,2 @@ func total() {
        -old
        +new
        +more
        @@ -10,2 +10,0 @@
        -gone
        -gone too
        @@ -20,0 +19,3 @@
        +a
        +b
        +c
        """
        XCTAssertEqual(LineRangeMapping.changeSpans(inDiff: diff), [
            LineChangeSpan(oldStart: 3, oldCount: 1, newStart: 3, newCount: 2),
            LineChangeSpan(oldStart: 10, oldCount: 2, newStart: 10, newCount: 0),
            LineChangeSpan(oldStart: 20, oldCount: 0, newStart: 19, newCount: 3),
        ])
    }

    private func mapped(_ start: Int, _ end: Int, _ spans: [LineChangeSpan]) throws -> String? {
        LineRangeMapping.committedRange(for: try XCTUnwrap(LogLineRange(start: start, end: end)), spans: spans)?.displayText
    }

    func testRangeIsUnchangedWithoutLocalChanges() throws {
        XCTAssertEqual(try mapped(4, 8, []), "4-8")
    }

    func testRangeShiftsBackPastLinesAddedAbove() throws {
        // 作業ツリーで 2〜4 行目に 3 行足した。作業ツリーの 10〜12 行目は HEAD の 7〜9 行目。
        let spans = [LineChangeSpan(oldStart: 1, oldCount: 0, newStart: 2, newCount: 3)]
        XCTAssertEqual(try mapped(10, 12, spans), "7-9")
        XCTAssertEqual(try mapped(1, 1, spans), "1")
    }

    func testRangeShiftsForwardPastLinesDeletedAbove() throws {
        // HEAD の 3〜4 行目を消した（作業ツリーでは 2 行目のすぐ後ろ）。作業ツリーの 3〜5 行目は HEAD の 5〜7 行目。
        let spans = [LineChangeSpan(oldStart: 3, oldCount: 2, newStart: 2, newCount: 0)]
        XCTAssertEqual(try mapped(3, 5, spans), "5-7")
        XCTAssertEqual(try mapped(1, 2, spans), "1-2")
    }

    func testRangeTouchingLocalChangeHasNoCommittedRange() throws {
        let rewritten = [LineChangeSpan(oldStart: 5, oldCount: 1, newStart: 5, newCount: 2)]
        XCTAssertNil(try mapped(4, 5, rewritten))
        XCTAssertNil(try mapped(6, 9, rewritten))
        XCTAssertEqual(try mapped(7, 9, rewritten), "6-8")
        // 範囲の中（3 行目と 4 行目の間）で行が消えている。
        let deletedInside = [LineChangeSpan(oldStart: 4, oldCount: 1, newStart: 3, newCount: 0)]
        XCTAssertNil(try mapped(2, 5, deletedInside))
        // 範囲の最後の行のすぐ後ろで消えているだけなら、範囲はそのまま。
        XCTAssertEqual(try mapped(2, 3, deletedInside), "2-3")
    }

    func testSeveralChangesAccumulate() throws {
        let spans = [
            LineChangeSpan(oldStart: 1, oldCount: 0, newStart: 2, newCount: 2),    // +2
            LineChangeSpan(oldStart: 6, oldCount: 3, newStart: 8, newCount: 0),    // -3
            LineChangeSpan(oldStart: 30, oldCount: 1, newStart: 29, newCount: 1),  // 範囲より後ろ
        ]
        XCTAssertEqual(try mapped(10, 11, spans), "11-12")
    }
}

/// 本物のリポジトリで `git log -L` を動かして確かめるテスト。名前はすべて架空。
final class LineRangeLogIntegrationTests: XCTestCase {
    private var root = ""
    private var runner: GitRunner!
    private var service: LogService!
    private var gitPath = ""
    private var environment: [String: String] = [:]
    private let baseTime = 1_700_000_000

    override func setUp() async throws {
        guard let git = GitBinaryLocator().locate() ?? ["/usr/bin/git", "/bin/git"].first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("git が見つからない")
        }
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
        let repo = base.appendingPathComponent("サンプル 店舗")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        root = PathKey.normalize(repo)
        try await runner.run(["init", "-b", "main"], in: root)
    }

    override func tearDown() async throws {
        if !root.isEmpty {
            try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent)
        }
    }

    private func write(_ relativePath: String, _ lines: [String]) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
    }

    private func commit(_ message: String, minute: Int) async throws {
        var dated = environment
        let stamp = "@\(baseTime + minute * 60) +0000"
        dated["GIT_AUTHOR_DATE"] = stamp
        dated["GIT_COMMITTER_DATE"] = stamp
        let datedRunner = GitRunner(gitPath: gitPath, environment: dated)
        try await datedRunner.run(["add", "-A"], in: root)
        try await datedRunner.run(["commit", "-m", message], in: root)
    }

    private func query(path: String, _ start: Int, _ end: Int, _ configure: (inout LogQuery) -> Void = { _ in }) throws -> LogQuery {
        var query = LogQuery(maxCount: 200, path: path)
        query.lineRange = try XCTUnwrap(LogLineRange(start: start, end: end))
        configure(&query)
        return query
    }

    /// 5 行のファイルを作り、2 行目・5 行目・（リネームのあと）先頭への追加と 4 行目、の順に変える。
    private func makeHistory() async throws {
        try write("Cart.swift", ["let a = 1", "let tax = 8", "let c = 3", "let d = 4", "let e = 5"])
        try await commit("最初のコミット", minute: 0)
        try write("Cart.swift", ["let a = 1", "let tax = 10", "let c = 3", "let d = 4", "let e = 5"])
        try await commit("税率を変える\n\n10 にした。", minute: 1)
        try write("Cart.swift", ["let a = 1", "let tax = 10", "let c = 3", "let d = 4", "let e = 50"])
        try await commit("範囲の外を変える", minute: 2)
        try await runner.run(["mv", "Cart.swift", "Basket [1].swift"], in: root)
        try await commit("名前を変える", minute: 3)
        try write("Basket [1].swift", ["// 先頭", "let a = 1", "let tax = 10", "let c = 30", "let d = 4", "let e = 50"])
        try await commit("先頭に足して c を変える", minute: 4)
    }

    func testTracesOnlyCommitsTouchingTheRangeAcrossRename() async throws {
        try await makeHistory()
        // いまの 2〜4 行目（a・tax・c）。5 行目だけを変えたコミットと、名前を変えただけのコミットは出ない。
        let page = try await service.lineRangePage(root: root, query: try query(path: "Basket [1].swift", 2, 4))
        XCTAssertEqual(page.commits.map(\.subject), ["先頭に足して c を変える", "税率を変える", "最初のコミット"])
        XCTAssertEqual(page.commits[1].body, "10 にした。")
        XCTAssertTrue(page.commits[0].refs.contains { $0.kind == .head })

        // パッチは範囲の中の変更だけ。リネーム前のコミットは、その時の名前で出る。
        let newest = try XCTUnwrap(try DiffParser.parse(try XCTUnwrap(page.patches[page.commits[0].hash])).first)
        XCTAssertEqual(newest.path, "Basket [1].swift")
        let newestLines = newest.hunks.flatMap(\.lines).map(\.text)
        XCTAssertTrue(newestLines.contains("let c = 30"))
        XCTAssertFalse(newestLines.contains("// 先頭"), "範囲の外（先頭に足した行）は出ない")
        let tax = try XCTUnwrap(try DiffParser.parse(try XCTUnwrap(page.patches[page.commits[1].hash])).first)
        XCTAssertEqual(tax.path, "Cart.swift")
        XCTAssertTrue(tax.hunks.flatMap(\.lines).map(\.text).contains("let tax = 10"))
        let created = try XCTUnwrap(try DiffParser.parse(try XCTUnwrap(page.patches[page.commits[2].hash])).first)
        XCTAssertEqual(created.kind, .added)
        XCTAssertFalse(created.hunks.flatMap(\.lines).map(\.text).contains("let e = 5"))

        // `commits(root:query:)` でも同じ一覧になる（続きを読む処理が使う）。
        let commits = try await service.commits(root: root, query: try query(path: "Basket [1].swift", 2, 4))
        XCTAssertEqual(commits, page.commits)
    }

    func testPagingAndFiltersWork() async throws {
        try await makeHistory()
        let firstPage = try await service.lineRangePage(root: root, query: try query(path: "Basket [1].swift", 2, 4) { $0.maxCount = 2 })
        XCTAssertEqual(firstPage.commits.map(\.subject), ["先頭に足して c を変える", "税率を変える"])
        let secondPage = try await service.lineRangePage(root: root, query: try query(path: "Basket [1].swift", 2, 4) {
            $0.maxCount = 2
            $0.skip = 2
        })
        XCTAssertEqual(secondPage.commits.map(\.subject), ["最初のコミット"])
        XCTAssertEqual(secondPage.patches.count, 1)

        let searched = try await service.lineRangePage(root: root, query: try query(path: "Basket [1].swift", 2, 4) { $0.messageSearch = "税率" })
        XCTAssertEqual(searched.commits.map(\.subject), ["税率を変える"])
        let since = try await service.lineRangePage(root: root, query: try query(path: "Basket [1].swift", 2, 4) {
            $0.since = Date(timeIntervalSince1970: TimeInterval(self.baseTime + 90))
        })
        XCTAssertEqual(since.commits.map(\.subject), ["先頭に足して c を変える"])
    }

    func testStartsFromGivenRevisionWithItsLineNumbers() async throws {
        try await makeHistory()
        // リネームの前のコミットでは名前が Cart.swift で、tax は 2 行目。
        let page = try await service.lineRangePage(root: root, query: try query(path: "Cart.swift", 2, 2) { $0.scope = .ref("HEAD~2") })
        XCTAssertEqual(page.commits.map(\.subject), ["税率を変える", "最初のコミット"])
    }

    func testRangeOutsideFileIsAnError() async throws {
        try await makeHistory()
        do {
            // 開始の行がファイルに無いとエラーになる（終了だけがはみ出すときは、git がファイルの最後までに縮める）。
            _ = try await service.lineRangePage(root: root, query: try query(path: "Basket [1].swift", 40, 41))
            XCTFail("ファイルに無い行から始まる範囲はエラーになるはず")
        } catch let error as GitError {
            XCTAssertNotEqual(error.exitCode, 0)
        }
        do {
            _ = try await service.lineRangePage(root: root, query: try query(path: "NoSuchFile.swift", 1, 2))
            XCTFail("無いファイルはエラーになるはず")
        } catch is GitError {}
    }

    func testEmptyRepositoryReturnsNoCommits() async throws {
        let page = try await service.lineRangePage(root: root, query: try query(path: "Cart.swift", 1, 2))
        XCTAssertTrue(page.commits.isEmpty)
    }

    func testWorkingTreeRangeMapsToCommittedLines() async throws {
        try await makeHistory()
        // コミットしていない変更: 先頭に 2 行足し、最後の行を書き換える。
        try write("Basket [1].swift", ["// 追加 1", "// 追加 2", "// 先頭", "let a = 1", "let tax = 10", "let c = 30", "let d = 4", "let e = 500"])
        // 作業ツリーの 5〜6 行目（tax・c）は、HEAD では 3〜4 行目。
        let mapped = try await service.committedLineRange(
            root: root, path: "Basket [1].swift", range: try XCTUnwrap(LogLineRange(start: 5, end: 6))
        )
        XCTAssertEqual(mapped, LogLineRange(start: 3, end: 4))
        let page = try await service.lineRangePage(root: root, query: try query(path: "Basket [1].swift", 3, 4))
        XCTAssertEqual(page.commits.map(\.subject), ["先頭に足して c を変える", "税率を変える", "最初のコミット"])

        // コミットしていない行（書き換えた最後の行、足した先頭の行）を含む範囲は、HEAD に同じ範囲が無い。
        let touching = try await service.committedLineRange(
            root: root, path: "Basket [1].swift", range: try XCTUnwrap(LogLineRange(start: 7, end: 8))
        )
        XCTAssertNil(touching)
        let added = try await service.committedLineRange(
            root: root, path: "Basket [1].swift", range: try XCTUnwrap(LogLineRange(start: 1, end: 3))
        )
        XCTAssertNil(added)
    }

    func testCleanWorkingTreeKeepsRange() async throws {
        try await makeHistory()
        let range = try XCTUnwrap(LogLineRange(start: 2, end: 4))
        let mapped = try await service.committedLineRange(root: root, path: "Basket [1].swift", range: range)
        XCTAssertEqual(mapped, range)
    }
}
