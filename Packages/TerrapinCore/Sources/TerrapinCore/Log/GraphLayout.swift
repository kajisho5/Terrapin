import Foundation

/// 枝分かれ図の線 1 本ぶん（1 行の中での区間）。
public struct GraphEdge: Equatable, Sendable {
    /// 線の上側の端がある列。
    public let fromColumn: Int
    /// 線の下側の端がある列。
    public let toColumn: Int
    /// 色分け用のレーン番号。同じ枝を辿っている間は行をまたいでも変わらない。
    public let lane: Int

    public init(fromColumn: Int, toColumn: Int, lane: Int) {
        self.fromColumn = fromColumn
        self.toColumn = toColumn
        self.lane = lane
    }
}

/// 枝分かれ図の 1 行（コミット 1 件ぶん）。
///
/// 行の高さを 上端 → 丸（コミット）→ 下端 と見て、線を 3 種類に分けて持つ。
/// - `incoming`: 上端の `fromColumn` 列から、丸のある `column` 列へ入る線（このコミットの子から来た線）。
/// - `passing`: このコミットに関係なく、上端の `fromColumn` 列から下端の `toColumn` 列へ通り抜ける線。
/// - `outgoing`: 丸のある `column` 列から、下端の `toColumn` 列へ出る線（親へ向かう線。親の順）。
///
/// ある行の下端の列は、次の行の上端の列とそのままつながる。
public struct GraphRow: Equatable, Sendable {
    public let hash: String
    /// このコミットの丸を描く列（0 始まり）。
    public let column: Int
    /// このコミットのレーン番号（丸の色）。
    public let lane: Int
    public let incoming: [GraphEdge]
    public let passing: [GraphEdge]
    public let outgoing: [GraphEdge]
    /// この行を描くのに必要な列の数。
    public let columnCount: Int

    public init(
        hash: String, column: Int, lane: Int, incoming: [GraphEdge] = [], passing: [GraphEdge] = [],
        outgoing: [GraphEdge] = [], columnCount: Int
    ) {
        self.hash = hash
        self.column = column
        self.lane = lane
        self.incoming = incoming
        self.passing = passing
        self.outgoing = outgoing
        self.columnCount = columnCount
    }
}

/// コミットの並びから、枝分かれ図の列（レーン）割り当てを計算する。
///
/// 決まりごと:
/// - 先端（どの線からも待たれていないコミット）は、空いている右端の列に新しいレーン番号で置く。
/// - 1 番目の親は同じ列・同じレーン番号で下へ続く。2 番目以降の親（マージで入ってきた側）は、
///   すでにその親へ向かう線があればそこへつなぎ、無ければ右に新しいレーンを作る。
/// - 同じ親へ向かう線が複数あるとき（分岐点）、いちばん左の列に丸を置き、残りはそこへ合流して終わる。
/// - 線が終わって列が空いたら、右側の線を左へ詰める（`passing` の `toColumn` が `fromColumn` より小さくなる）。
/// - 親が配列に無い（読み込みの上限で打ち切られた）線は、最後の行の下端まで伸びたままになる。
///
/// 上から順に 1 行ずつ決めるので、配列の後ろにコミットを足しても、それより前の行の結果は変わらない。
/// 配列は「子が親より先」に並んでいること（`git log --date-order` か `--topo-order`）。親が子より先に
/// 出てくると、その線は打ち切られたものと同じ扱いになる。検索やファイルで絞り込んだ履歴は親が抜けるので、
/// 図には向かない。
public struct GraphLayout: Equatable, Sendable {
    public let rows: [GraphRow]
    /// 全体を描くのに必要な列の数（各行の `columnCount` の最大）。
    public let columnCount: Int

    public init(rows: [GraphRow]) {
        self.rows = rows
        self.columnCount = rows.map(\.columnCount).max() ?? 0
    }

    /// - Parameter commits: 新しい順のコミット。
    public static func compute(_ commits: [Commit]) -> GraphLayout {
        compute(commits.map { (hash: $0.hash, parents: $0.parents) })
    }

    /// ハッシュと親だけを受け取る版。
    public static func compute(_ nodes: [(hash: String, parents: [String])]) -> GraphLayout {
        /// 下へ伸びている線 1 本。`awaiting` はその線が向かっているコミット。
        struct Lane {
            var awaiting: String
            var id: Int
        }

        var lanes: [Lane] = []   // 現在の行の上端に並んでいる線（左から）。空きは無い。
        var nextLaneID = 0
        var rows: [GraphRow] = []
        rows.reserveCapacity(nodes.count)

        for node in nodes {
            let topCount = lanes.count
            let matches = lanes.indices.filter { lanes[$0].awaiting == node.hash }
            var slots: [Lane?] = lanes

            let column: Int
            let laneID: Int
            if let first = matches.first {
                column = first
                laneID = lanes[first].id
            } else {
                // どの線からも待たれていない = 先端。右端に新しい列を作る。
                column = slots.count
                laneID = nextLaneID
                nextLaneID += 1
                slots.append(nil)
            }
            let incoming = matches.map { GraphEdge(fromColumn: $0, toColumn: column, lane: lanes[$0].id) }
            for index in matches { slots[index] = nil }

            // 親へ向かう線を決める。(列, レーン番号) の列は詰める前の位置。
            var targets: [(slot: Int, lane: Int)] = []
            for (order, parent) in node.parents.enumerated() {
                if order == 0 {
                    slots[column] = Lane(awaiting: parent, id: laneID)
                    targets.append((column, laneID))
                } else if let existing = slots.firstIndex(where: { $0?.awaiting == parent }) {
                    targets.append((existing, slots[existing]!.id))
                } else {
                    let lane = Lane(awaiting: parent, id: nextLaneID)
                    nextLaneID += 1
                    if let free = slots.firstIndex(where: { $0 == nil }) {
                        slots[free] = lane
                        targets.append((free, lane.id))
                    } else {
                        slots.append(lane)
                        targets.append((slots.count - 1, lane.id))
                    }
                }
            }

            // 空いた列を左へ詰める。
            var compacted: [Int?] = []
            var next: [Lane] = []
            for slot in slots {
                if let slot {
                    compacted.append(next.count)
                    next.append(slot)
                } else {
                    compacted.append(nil)
                }
            }

            let matched = Set(matches)
            let passing = (0..<topCount).filter { !matched.contains($0) }.map {
                GraphEdge(fromColumn: $0, toColumn: compacted[$0]!, lane: lanes[$0].id)
            }
            let outgoing = targets.map { GraphEdge(fromColumn: column, toColumn: compacted[$0.slot]!, lane: $0.lane) }

            rows.append(GraphRow(
                hash: node.hash, column: column, lane: laneID, incoming: incoming, passing: passing, outgoing: outgoing,
                columnCount: max(topCount, column + 1, next.count)
            ))
            lanes = next
        }
        return GraphLayout(rows: rows)
    }
}
