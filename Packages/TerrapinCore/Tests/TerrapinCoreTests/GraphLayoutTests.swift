import XCTest
@testable import TerrapinCore

/// 枝分かれ図の列割り当てを、小さな履歴で確かめる。ハッシュの代わりに短い名前を使う。
final class GraphLayoutTests: XCTestCase {
    private typealias Node = (hash: String, parents: [String])

    private func edge(_ from: Int, _ to: Int, lane: Int) -> GraphEdge {
        GraphEdge(fromColumn: from, toColumn: to, lane: lane)
    }

    func testEmpty() {
        let layout = GraphLayout.compute([Node]())
        XCTAssertEqual(layout.rows, [])
        XCTAssertEqual(layout.columnCount, 0)
    }

    /// c3 → c2 → c1 の一直線。
    func testStraightLine() {
        let layout = GraphLayout.compute([("c3", ["c2"]), ("c2", ["c1"]), ("c1", [])])
        XCTAssertEqual(layout.rows, [
            GraphRow(hash: "c3", column: 0, lane: 0, outgoing: [edge(0, 0, lane: 0)], columnCount: 1),
            GraphRow(hash: "c2", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0)], outgoing: [edge(0, 0, lane: 0)], columnCount: 1),
            GraphRow(hash: "c1", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0)], columnCount: 1),
        ])
        XCTAssertEqual(layout.columnCount, 1)
    }

    /// a1 から分かれた b1 を、a2 の上でマージした形。
    ///
    ///     m    ●
    ///          |\
    ///     a2   ● |
    ///     b1   | ●
    ///          |/
    ///     a1   ●
    func testBranchAndMerge() {
        let layout = GraphLayout.compute([("m", ["a2", "b1"]), ("a2", ["a1"]), ("b1", ["a1"]), ("a1", [])])
        XCTAssertEqual(layout.rows, [
            GraphRow(hash: "m", column: 0, lane: 0, outgoing: [edge(0, 0, lane: 0), edge(0, 1, lane: 1)], columnCount: 2),
            GraphRow(
                hash: "a2", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0)], passing: [edge(1, 1, lane: 1)],
                outgoing: [edge(0, 0, lane: 0)], columnCount: 2
            ),
            GraphRow(
                hash: "b1", column: 1, lane: 1, incoming: [edge(1, 1, lane: 1)], passing: [edge(0, 0, lane: 0)],
                outgoing: [edge(1, 1, lane: 1)], columnCount: 2
            ),
            GraphRow(hash: "a1", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0), edge(1, 0, lane: 1)], columnCount: 2),
        ])
        XCTAssertEqual(layout.columnCount, 2)
    }

    /// マージが 2 回続く。m2 が c1 を、その親の m1 が b1 を取り込む。3 本とも a1 で合流する。
    func testConsecutiveMerges() {
        let layout = GraphLayout.compute(consecutiveMerges)
        XCTAssertEqual(layout.rows, [
            GraphRow(hash: "m2", column: 0, lane: 0, outgoing: [edge(0, 0, lane: 0), edge(0, 1, lane: 1)], columnCount: 2),
            GraphRow(
                hash: "m1", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0)], passing: [edge(1, 1, lane: 1)],
                outgoing: [edge(0, 0, lane: 0), edge(0, 2, lane: 2)], columnCount: 3
            ),
            GraphRow(
                hash: "c1", column: 1, lane: 1, incoming: [edge(1, 1, lane: 1)],
                passing: [edge(0, 0, lane: 0), edge(2, 2, lane: 2)], outgoing: [edge(1, 1, lane: 1)], columnCount: 3
            ),
            GraphRow(
                hash: "b1", column: 2, lane: 2, incoming: [edge(2, 2, lane: 2)],
                passing: [edge(0, 0, lane: 0), edge(1, 1, lane: 1)], outgoing: [edge(2, 2, lane: 2)], columnCount: 3
            ),
            GraphRow(
                hash: "a1", column: 0, lane: 0,
                incoming: [edge(0, 0, lane: 0), edge(1, 0, lane: 1), edge(2, 0, lane: 2)], columnCount: 3
            ),
        ])
        XCTAssertEqual(layout.columnCount, 3)
    }

    private let consecutiveMerges: [Node] = [
        ("m2", ["m1", "c1"]), ("m1", ["a1", "b1"]), ("c1", ["a1"]), ("b1", ["a1"]), ("a1", []),
    ]

    /// マージで取り込む側が、すでに別の先端から線が伸びているコミットだった場合。新しい列は作らず、その線につなぐ。
    func testMergeIntoExistingLane() {
        let layout = GraphLayout.compute([("t", ["b"]), ("m", ["a", "b"]), ("b", ["a"]), ("a", [])])
        XCTAssertEqual(layout.rows, [
            GraphRow(hash: "t", column: 0, lane: 0, outgoing: [edge(0, 0, lane: 0)], columnCount: 1),
            GraphRow(
                hash: "m", column: 1, lane: 1, passing: [edge(0, 0, lane: 0)],
                outgoing: [edge(1, 1, lane: 1), edge(1, 0, lane: 0)], columnCount: 2
            ),
            GraphRow(
                hash: "b", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0)], passing: [edge(1, 1, lane: 1)],
                outgoing: [edge(0, 0, lane: 0)], columnCount: 2
            ),
            GraphRow(hash: "a", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0), edge(1, 0, lane: 1)], columnCount: 2),
        ])
    }

    /// 先端が 3 つ（--all）。a と b は x で合流し、空いた列へ c の線が左に詰まる。
    ///
    ///     a   ●
    ///     b   | ●
    ///     c   | | ●
    ///     x   ●─╯ ╱      ← b の線が合流して 1 列目が空き、c の線が 2 列目から 1 列目へ寄る
    ///     y   | ●
    ///     z   ●─╯
    func testMultipleTipsAndCompaction() {
        let layout = GraphLayout.compute([
            ("a", ["x"]), ("b", ["x"]), ("c", ["y"]), ("x", ["z"]), ("y", ["z"]), ("z", []),
        ])
        XCTAssertEqual(layout.rows, [
            GraphRow(hash: "a", column: 0, lane: 0, outgoing: [edge(0, 0, lane: 0)], columnCount: 1),
            GraphRow(hash: "b", column: 1, lane: 1, passing: [edge(0, 0, lane: 0)], outgoing: [edge(1, 1, lane: 1)], columnCount: 2),
            GraphRow(
                hash: "c", column: 2, lane: 2, passing: [edge(0, 0, lane: 0), edge(1, 1, lane: 1)],
                outgoing: [edge(2, 2, lane: 2)], columnCount: 3
            ),
            GraphRow(
                hash: "x", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0), edge(1, 0, lane: 1)],
                passing: [edge(2, 1, lane: 2)], outgoing: [edge(0, 0, lane: 0)], columnCount: 3
            ),
            GraphRow(
                hash: "y", column: 1, lane: 2, incoming: [edge(1, 1, lane: 2)], passing: [edge(0, 0, lane: 0)],
                outgoing: [edge(1, 1, lane: 2)], columnCount: 2
            ),
            GraphRow(hash: "z", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0), edge(1, 0, lane: 2)], columnCount: 2),
        ])
        XCTAssertEqual(layout.columnCount, 3)
    }

    /// つながりの無い履歴が 2 本（親の無いコミットが 2 つ）。1 本目が終わると列が空き、2 本目が左へ寄る。
    func testUnrelatedHistories() {
        let layout = GraphLayout.compute([("p2", ["p1"]), ("q2", ["q1"]), ("p1", []), ("q1", [])])
        XCTAssertEqual(layout.rows, [
            GraphRow(hash: "p2", column: 0, lane: 0, outgoing: [edge(0, 0, lane: 0)], columnCount: 1),
            GraphRow(hash: "q2", column: 1, lane: 1, passing: [edge(0, 0, lane: 0)], outgoing: [edge(1, 1, lane: 1)], columnCount: 2),
            GraphRow(hash: "p1", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0)], passing: [edge(1, 0, lane: 1)], columnCount: 2),
            GraphRow(hash: "q1", column: 0, lane: 1, incoming: [edge(0, 0, lane: 1)], columnCount: 1),
        ])
    }

    /// 読み込みの上限で打ち切られた履歴。親（a0 と old）が配列に無いので、線は最後の行の下まで伸びたままになる。
    func testTruncatedHistory() {
        let layout = GraphLayout.compute([("m", ["a1", "old"]), ("a1", ["a0"])])
        XCTAssertEqual(layout.rows, [
            GraphRow(hash: "m", column: 0, lane: 0, outgoing: [edge(0, 0, lane: 0), edge(0, 1, lane: 1)], columnCount: 2),
            GraphRow(
                hash: "a1", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0)], passing: [edge(1, 1, lane: 1)],
                outgoing: [edge(0, 0, lane: 0)], columnCount: 2
            ),
        ])
    }

    /// 続きを読み込んで配列が伸びても、すでに描いた行の結果は変わらない。
    func testPrefixIsStableWhenMoreCommitsAreLoaded() {
        let full = GraphLayout.compute(consecutiveMerges)
        for count in 0...consecutiveMerges.count {
            let partial = GraphLayout.compute(Array(consecutiveMerges.prefix(count)))
            XCTAssertEqual(partial.rows, Array(full.rows.prefix(count)), "先頭 \(count) 件")
        }
    }

    /// 親が 3 つのマージ（octopus）。
    func testOctopusMerge() {
        let layout = GraphLayout.compute([("m", ["a", "b", "c"]), ("a", []), ("b", []), ("c", [])])
        XCTAssertEqual(layout.rows, [
            GraphRow(
                hash: "m", column: 0, lane: 0,
                outgoing: [edge(0, 0, lane: 0), edge(0, 1, lane: 1), edge(0, 2, lane: 2)], columnCount: 3
            ),
            GraphRow(
                hash: "a", column: 0, lane: 0, incoming: [edge(0, 0, lane: 0)],
                passing: [edge(1, 0, lane: 1), edge(2, 1, lane: 2)], columnCount: 3
            ),
            GraphRow(hash: "b", column: 0, lane: 1, incoming: [edge(0, 0, lane: 1)], passing: [edge(1, 0, lane: 2)], columnCount: 2),
            GraphRow(hash: "c", column: 0, lane: 2, incoming: [edge(0, 0, lane: 2)], columnCount: 1),
        ])
    }

    func testCommitOverloadMatchesNodeOverload() {
        func commit(_ hash: String, _ parents: [String]) -> Commit {
            Commit(
                hash: hash, shortHash: hash, parents: parents, authorName: "Test User",
                authorEmail: "test@example.invalid", authorDate: Date(timeIntervalSince1970: 0), subject: hash
            )
        }
        XCTAssertEqual(
            GraphLayout.compute(consecutiveMerges.map { commit($0.hash, $0.parents) }),
            GraphLayout.compute(consecutiveMerges)
        )
    }
}
