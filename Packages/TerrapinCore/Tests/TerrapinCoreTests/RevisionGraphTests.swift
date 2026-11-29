import XCTest
@testable import TerrapinCore

/// リビジョングラフの節点・辺・段組みを、小さな履歴で確かめる。ハッシュの代わりに短い名前を使う。
final class RevisionGraphTests: XCTestCase {
    private func commit(_ hash: String, _ parents: [String], refs: [CommitRef] = []) -> Commit {
        Commit(
            hash: hash, shortHash: hash, parents: parents, authorName: "Test User", authorEmail: "test@example.invalid",
            authorDate: Date(timeIntervalSince1970: 0), subject: "件名 \(hash)", refs: refs
        )
    }

    private func branch(_ name: String, current: Bool = false) -> CommitRef {
        CommitRef(kind: .localBranch, name: name, isCurrent: current)
    }

    private func hashes(_ graph: RevisionGraph) -> [String] {
        graph.nodes.map(\.commit.hash)
    }

    func testEmpty() {
        let graph = RevisionGraph.build([])
        XCTAssertEqual(graph, .empty)
    }

    /// 一直線の履歴は、先端（参照あり）と最初のコミットだけになり、途中は省いた数として辺に残る。
    func testStraightLineKeepsTipAndRoot() {
        let graph = RevisionGraph.build([
            commit("c4", ["c3"], refs: [CommitRef(kind: .head, name: "HEAD"), branch("main", current: true)]),
            commit("c3", ["c2"]),
            commit("c2", ["c1"]),
            commit("c1", []),
        ])
        XCTAssertEqual(hashes(graph), ["c4", "c1"])
        XCTAssertEqual(graph.nodes[0].edges, [RevisionGraphEdge(parent: "c1", hiddenCommitCount: 2)])
        XCTAssertEqual(graph.nodes[0].reasons, [.referenced, .tip])
        XCTAssertEqual(graph.nodes[1].reasons, [.root])
        XCTAssertEqual(graph.nodes[1].edges, [])
        XCTAssertEqual(graph.totalCommitCount, 4)
        XCTAssertEqual(graph.layout.rows.map(\.hash), ["c4", "c1"])
        XCTAssertEqual(graph.layout.columnCount, 1)
    }

    /// 分岐点と合流点は参照が無くても節点になる。
    ///
    ///     m    ●  main
    ///          |\
    ///     a3   ● |
    ///     a2   ● |
    ///     b2   | ●
    ///     b1   | ●
    ///          |/
    ///     a1   ●       （分岐点）
    ///     a0   ●
    func testBranchAndMergePoints() {
        let graph = RevisionGraph.build([
            commit("m", ["a3", "b2"], refs: [branch("main")]),
            commit("a3", ["a2"]),
            commit("a2", ["a1"]),
            commit("b2", ["b1"]),
            commit("b1", ["a1"]),
            commit("a1", ["a0"]),
            commit("a0", []),
        ])
        XCTAssertEqual(hashes(graph), ["m", "a1", "a0"])
        XCTAssertEqual(graph.nodes[0].reasons, [.referenced, .mergePoint, .tip])
        // 1 番目の親（a3 → a2 → a1）の側が先、2 本とも分岐点 a1 に着く。
        XCTAssertEqual(graph.nodes[0].edges, [
            RevisionGraphEdge(parent: "a1", hiddenCommitCount: 2),
        ])
        XCTAssertEqual(graph.nodes[1].reasons, [.branchPoint])
        XCTAssertEqual(graph.nodes[1].edges, [RevisionGraphEdge(parent: "a0", hiddenCommitCount: 0)])
    }

    /// 別のブランチの先端が、分岐点からの 2 本目の線として段組みされる。
    func testTwoBranchesLayout() {
        let graph = RevisionGraph.build([
            commit("f2", ["f1"], refs: [branch("feature")]),
            commit("f1", ["a1"]),
            commit("a2", ["a1"], refs: [branch("main", current: true)]),
            commit("a1", ["a0"]),
            commit("a0", []),
        ])
        XCTAssertEqual(hashes(graph), ["f2", "a2", "a1", "a0"])
        XCTAssertEqual(graph.node("f2")?.edges, [RevisionGraphEdge(parent: "a1", hiddenCommitCount: 1)])
        XCTAssertEqual(graph.node("a2")?.edges, [RevisionGraphEdge(parent: "a1", hiddenCommitCount: 0)])
        XCTAssertEqual(graph.node("a1")?.reasons, [.branchPoint])
        // 段組みは GraphLayout と同じ（先端 2 つが 2 列に並び、a1 で 1 列に戻る）。
        XCTAssertEqual(graph.layout, GraphLayout.compute([
            (hash: "f2", parents: ["a1"]), (hash: "a2", parents: ["a1"]), (hash: "a1", parents: ["a0"]),
            (hash: "a0", parents: []),
        ]))
        XCTAssertEqual(graph.layout.rows[0].column, 0)
        XCTAssertEqual(graph.layout.rows[1].column, 1)
        XCTAssertEqual(graph.layout.rows[2].column, 0)
    }

    /// 数えない参照（タグを外したとき・`.other`）は節点の理由にも表示にも入らない。
    func testOptionsFilterRefs() {
        let commits = [
            commit("c3", ["c2"], refs: [branch("main")]),
            commit("c2", ["c1"], refs: [
                CommitRef(kind: .tag, name: "v1.0"), CommitRef(kind: .remoteBranch, name: "origin/main"),
                CommitRef(kind: .other, name: "refs/pull/1/head"),
            ]),
            commit("c1", []),
        ]
        let all = RevisionGraph.build(commits)
        XCTAssertEqual(hashes(all), ["c3", "c2", "c1"])
        XCTAssertEqual(all.node("c2")?.commit.refs.map(\.name), ["v1.0", "origin/main"])

        let noTags = RevisionGraph.build(commits, options: RevisionGraphOptions(includeTags: false))
        XCTAssertEqual(noTags.node("c2")?.commit.refs.map(\.name), ["origin/main"])

        let branchesOnly = RevisionGraph.build(
            commits, options: RevisionGraphOptions(includeTags: false, includeRemoteBranches: false)
        )
        XCTAssertEqual(hashes(branchesOnly), ["c3", "c1"])
        XCTAssertEqual(branchesOnly.node("c3")?.edges, [RevisionGraphEdge(parent: "c1", hiddenCommitCount: 1)])
    }

    /// 親が読んだ範囲に無い（浅いクローンの境目）コミットは、最初のコミットとして扱う。
    func testMissingParentIsTreatedAsRoot() {
        let graph = RevisionGraph.build([
            commit("c3", ["c2"], refs: [branch("main")]),
            commit("c2", ["gone"]),
        ])
        XCTAssertEqual(hashes(graph), ["c3", "c2"])
        XCTAssertEqual(graph.node("c2")?.reasons, [.root])
        XCTAssertEqual(graph.node("c3")?.edges, [RevisionGraphEdge(parent: "c2", hiddenCommitCount: 0)])
    }

    /// 2 本の親が同じ節点に着くマージでも、辺は 1 本にまとめる。
    func testDuplicateEdgesAreMerged() {
        let graph = RevisionGraph.build([
            commit("m", ["x", "x"], refs: [branch("main")]),
            commit("x", []),
        ])
        XCTAssertEqual(graph.node("m")?.edges, [RevisionGraphEdge(parent: "x", hiddenCommitCount: 0)])
        XCTAssertEqual(graph.node("m")?.reasons, [.referenced, .tip])
    }

    // MARK: - 選択

    private var sampleGraph: RevisionGraph {
        RevisionGraph.build([
            commit("f2", ["a1"], refs: [branch("feature")]),
            commit("a2", ["a1"], refs: [branch("main")]),
            commit("a1", []),
        ])
    }

    func testSelectionKeepsAtMostTwo() {
        var selection = RevisionGraphSelection()
        selection.select("f2")
        XCTAssertEqual(selection.hashes, ["f2"])
        selection.toggle("a2")
        XCTAssertEqual(selection.hashes, ["f2", "a2"])
        selection.toggle("a1")
        XCTAssertEqual(selection.hashes, ["a2", "a1"])
        selection.toggle("a2")
        XCTAssertEqual(selection.hashes, ["a1"])
        selection.select("f2")
        XCTAssertEqual(selection.hashes, ["f2"])
        selection.clear()
        XCTAssertEqual(selection.hashes, [])
        XCTAssertEqual(RevisionGraphSelection(hashes: ["a", "b", "c"]).hashes, ["b", "c"])
    }

    /// 比べる向きは、選んだ順に関係なく図の下（古い側）が base。
    func testComparisonOrder() {
        let graph = sampleGraph
        var selection = RevisionGraphSelection()
        selection.select("a1")
        XCTAssertNil(selection.comparison(in: graph))
        selection.toggle("f2")
        XCTAssertEqual(selection.comparison(in: graph)?.base, "a1")
        XCTAssertEqual(selection.comparison(in: graph)?.target, "f2")

        var reversed = RevisionGraphSelection()
        reversed.select("f2")
        reversed.toggle("a1")
        XCTAssertEqual(reversed.comparison(in: graph)?.base, "a1")
        XCTAssertEqual(reversed.comparison(in: graph)?.target, "f2")
    }

    func testKeepOnlyDropsVanishedNodes() {
        var selection = RevisionGraphSelection(hashes: ["gone", "a2"])
        selection.keepOnly(in: sampleGraph)
        XCTAssertEqual(selection.hashes, ["a2"])
    }

    // MARK: - git の引数

    func testArguments() {
        XCTAssertEqual(
            RevisionGraphService.arguments(options: RevisionGraphOptions(), includeHead: true),
            ["log", "-z", "--decorate=full", "--format=" + RevisionGraphService.format, "--topo-order",
             "--branches", "--tags", "--remotes", "HEAD", "--"]
        )
        XCTAssertEqual(
            RevisionGraphService.arguments(
                options: RevisionGraphOptions(includeTags: false, includeRemoteBranches: false), includeHead: false
            ),
            ["log", "-z", "--decorate=full", "--format=" + RevisionGraphService.format, "--topo-order", "--branches", "--"]
        )
    }

    /// 本文を読まない形式でも、項目の数が `LogParser` と同じなのでそのまま読める。
    func testFormatIsReadableByLogParser() throws {
        let hash = String(repeating: "a", count: 40)
        let record = [hash, "aaaaaaa", "", "Test User", "test@example.invalid", "HEAD -> refs/heads/main", "件名", "", "0"]
        let data = Data((record.joined(separator: "\0") + "\0").utf8)
        let commits = try LogParser.parse(data)
        XCTAssertEqual(commits.count, 1)
        XCTAssertEqual(commits[0].refs.map(\.name), ["HEAD", "main"])
        XCTAssertEqual(RevisionGraphService.format.components(separatedBy: "%x00").count, LogParser.fieldCount)
    }
}

/// 一時フォルダの本物のリポジトリで、リビジョングラフの読み込みを確かめる。名前はすべて架空。
final class RevisionGraphIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var repo: RepositoryOperations!

    override func setUp() async throws {
        sandbox = try GitSandbox()
        repo = try await sandbox.makeRepository()
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private func git(_ arguments: [String]) async throws {
        try await sandbox.runner.run(arguments, in: repo.root)
    }

    @discardableResult
    private func commitFile(_ name: String, _ text: String, message: String) async throws -> String {
        try repo.write(name, text)
        try await git(["add", "-A"])
        try await git(["commit", "-m", message])
        return try await repo.output(["rev-parse", "HEAD"])
    }

    func testEmptyRepository() async throws {
        let graph = try await RevisionGraphService(runner: sandbox.runner).load(root: repo.root)
        XCTAssertEqual(graph, .empty)
    }

    func testBranchesTagsAndMerge() async throws {
        let base = try await commitFile("a.txt", "1\n", message: "最初")
        let fork = try await commitFile("a.txt", "2\n", message: "二つ目")
        try await git(["switch", "-c", "feature/検索"])
        try await commitFile("b.txt", "1\n", message: "検索 1")
        let featureTip = try await commitFile("b.txt", "2\n", message: "検索 2")
        try await git(["switch", "main"])
        let tagged = try await commitFile("a.txt", "3\n", message: "三つ目")
        try await git(["tag", "-a", "v0.1", "-m", "注釈つき"])
        try await git(["merge", "--no-ff", "-m", "取り込み", "feature/検索"])
        let merge = try await repo.output(["rev-parse", "HEAD"])
        // stash は図に入れない。
        try repo.write("a.txt", "作業中\n")
        try await git(["stash"])

        let service = RevisionGraphService(runner: sandbox.runner)
        let graph = try await service.load(root: repo.root)
        XCTAssertEqual(graph.totalCommitCount, 6)
        XCTAssertEqual(Set(graph.nodes.map(\.commit.hash)), [merge, featureTip, tagged, fork, base])
        XCTAssertEqual(graph.nodes.first?.commit.hash, merge)
        XCTAssertEqual(graph.node(merge)?.reasons, [.referenced, .mergePoint, .tip])
        XCTAssertEqual(graph.node(merge)?.commit.refs.map(\.name), ["HEAD", "main"])
        XCTAssertEqual(graph.node(featureTip)?.commit.refs.map(\.name), ["feature/検索"])
        XCTAssertEqual(graph.node(featureTip)?.edges, [RevisionGraphEdge(parent: fork, hiddenCommitCount: 1)])
        XCTAssertEqual(graph.node(tagged)?.commit.refs.map(\.name), ["v0.1"])
        XCTAssertEqual(graph.node(fork)?.reasons, [.branchPoint])
        XCTAssertEqual(graph.node(base)?.reasons, [.root])
        XCTAssertEqual(graph.layout.rows.count, graph.nodes.count)

        // タグを数えないと、タグだけが理由だった節点は省かれる。
        let noTags = try await service.load(root: repo.root, options: RevisionGraphOptions(includeTags: false))
        XCTAssertNil(noTags.node(tagged))
        XCTAssertEqual(noTags.node(merge)?.edges.first, RevisionGraphEdge(parent: fork, hiddenCommitCount: 1))
    }

    /// ブランチの外にいる HEAD も図に入る。
    func testDetachedHead() async throws {
        try await commitFile("a.txt", "1\n", message: "最初")
        try await git(["switch", "--detach", "HEAD"])
        let detached = try await commitFile("a.txt", "2\n", message: "切り離し")
        let graph = try await RevisionGraphService(runner: sandbox.runner).load(root: repo.root)
        XCTAssertEqual(graph.nodes.first?.commit.hash, detached)
        XCTAssertEqual(graph.nodes.first?.commit.refs.map(\.kind), [.head])
    }
}
