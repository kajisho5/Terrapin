import Foundation

/// リビジョングラフで、どの参照を「節点にする理由」として数えるか。
public struct RevisionGraphOptions: Equatable, Sendable {
    /// タグの付いたコミットを節点にする。false のときはタグから辿れる履歴も読まない。
    public var includeTags: Bool
    /// リモートのブランチの付いたコミットを節点にする。false のときはリモートのブランチから辿れる履歴も読まない。
    public var includeRemoteBranches: Bool

    public init(includeTags: Bool = true, includeRemoteBranches: Bool = true) {
        self.includeTags = includeTags
        self.includeRemoteBranches = includeRemoteBranches
    }

    /// 節点の参照として見せるか。`.other`（`refs/pull/…` など）は読む範囲に入れていないので、見せない。
    func accepts(_ ref: CommitRef) -> Bool {
        switch ref.kind {
        case .head, .localBranch: return true
        case .remoteBranch: return includeRemoteBranches
        case .tag: return includeTags
        case .other: return false
        }
    }
}

/// 節点から親側の節点へ向かう辺。
public struct RevisionGraphEdge: Equatable, Sendable {
    /// 行き先（親側の節点）の完全なハッシュ。
    public let parent: String
    /// 途中で省いたコミットの数（親が 1 つ・子が 1 つの、一直線の途中のコミット）。
    public let hiddenCommitCount: Int

    public init(parent: String, hiddenCommitCount: Int) {
        self.parent = parent
        self.hiddenCommitCount = hiddenCommitCount
    }
}

/// リビジョングラフの節点 1 つ。
public struct RevisionGraphNode: Equatable, Sendable, Identifiable {
    /// 節点にした理由。1 つのコミットに複数当てはまることがある。
    public enum Reason: String, Hashable, Sendable, CaseIterable {
        /// ブランチ・タグ・HEAD が付いている。
        case referenced
        /// ここから 2 本以上に分かれている（子が 2 つ以上）。
        case branchPoint
        /// 2 本以上がここで合流している（親が 2 つ以上）。
        case mergePoint
        /// 最初のコミット（読んだ範囲に親が無い。浅いクローンの境目も含む）。
        case root
        /// 子が無い先端（参照の付いていない先端は、ふつうは現れない）。
        case tip
    }

    /// 参照は `options` で数えるものだけに絞ってある（並びは git の出力のまま）。
    public let commit: Commit
    public let reasons: Set<Reason>
    /// 親側の節点への辺。1 番目の親の側が先。同じ節点へ向かう辺は 1 本にまとめる。
    public let edges: [RevisionGraphEdge]

    public var id: String { commit.hash }

    public init(commit: Commit, reasons: Set<Reason>, edges: [RevisionGraphEdge]) {
        self.commit = commit
        self.reasons = reasons
        self.edges = edges
    }
}

/// 参照の付いたコミットと分岐点・合流点だけを節点にした、履歴の全体図。
public struct RevisionGraph: Equatable, Sendable {
    /// 子が親より先の順（`git log --topo-order` の順を保ったまま、節点でないコミットを抜いたもの）。
    public let nodes: [RevisionGraphNode]
    /// 節点の段組み（列とレーン）。`nodes` と同じ順に 1 行ずつ。`GraphLayout` をそのまま使う。
    public let layout: GraphLayout
    /// 読んだコミットの総数（省いたものを含む）。
    public let totalCommitCount: Int

    public init(nodes: [RevisionGraphNode], layout: GraphLayout, totalCommitCount: Int) {
        self.nodes = nodes
        self.layout = layout
        self.totalCommitCount = totalCommitCount
    }

    public static let empty = RevisionGraph(nodes: [], layout: GraphLayout(rows: []), totalCommitCount: 0)

    public func node(_ hash: String) -> RevisionGraphNode? {
        nodes.first { $0.commit.hash == hash }
    }

    /// 節点の並びの中の位置（上から 0 始まり）。
    public func index(of hash: String) -> Int? {
        nodes.firstIndex { $0.commit.hash == hash }
    }

    /// コミットの並び（子が親より先）から、節点と辺と段組みを計算する。
    ///
    /// 決まりごと:
    /// - 節点にするのは、`options` で数える参照が付いているもの、親が 2 つ以上（合流点）、子が 2 つ以上（分岐点）、
    ///   親が無い（最初のコミット）、子が無い（先端）のどれかに当てはまるコミット。
    /// - それ以外のコミットは親も子もちょうど 1 つなので、一直線の途中として省き、辺の `hiddenCommitCount` に数える。
    /// - 親が並びに無い（浅いクローンなどで読めなかった）ときは、その親は無いものとして扱う。
    ///
    /// - Parameter commits: `--topo-order` か `--date-order` で読んだコミット（子が親より先）。
    public static func build(_ commits: [Commit], options: RevisionGraphOptions = RevisionGraphOptions()) -> RevisionGraph {
        var position: [String: Int] = [:]
        position.reserveCapacity(commits.count)
        for (offset, commit) in commits.enumerated() where position[commit.hash] == nil {
            position[commit.hash] = offset
        }

        // 並びにある親だけを、重複なしで親の順に。
        var presentParents: [[String]] = []
        presentParents.reserveCapacity(commits.count)
        var childCount = [Int](repeating: 0, count: commits.count)
        for commit in commits {
            var seen = Set<String>()
            let parents = commit.parents.filter { position[$0] != nil && seen.insert($0).inserted }
            presentParents.append(parents)
            for parent in parents { childCount[position[parent]!] += 1 }
        }

        var reasonsByIndex: [Int: Set<RevisionGraphNode.Reason>] = [:]
        var filteredRefs: [Int: [CommitRef]] = [:]
        for (offset, commit) in commits.enumerated() where position[commit.hash] == offset {
            var reasons = Set<RevisionGraphNode.Reason>()
            let refs = commit.refs.filter(options.accepts)
            if !refs.isEmpty { reasons.insert(.referenced) }
            switch presentParents[offset].count {
            case 0: reasons.insert(.root)
            case 1: break
            default: reasons.insert(.mergePoint)
            }
            switch childCount[offset] {
            case 0: reasons.insert(.tip)
            case 1: break
            default: reasons.insert(.branchPoint)
            }
            if !reasons.isEmpty {
                reasonsByIndex[offset] = reasons
                filteredRefs[offset] = refs
            }
        }

        var nodes: [RevisionGraphNode] = []
        nodes.reserveCapacity(reasonsByIndex.count)
        for offset in commits.indices {
            guard let reasons = reasonsByIndex[offset] else { continue }
            var edges: [RevisionGraphEdge] = []
            for parent in presentParents[offset] {
                // 節点に当たるまで 1 番目の（唯一の）親を辿る。節点でないコミットは親がちょうど 1 つなので迷わない。
                var current = position[parent]!
                var hidden = 0
                while reasonsByIndex[current] == nil {
                    hidden += 1
                    current = position[presentParents[current][0]]!
                }
                let target = commits[current].hash
                if !edges.contains(where: { $0.parent == target }) {
                    edges.append(RevisionGraphEdge(parent: target, hiddenCommitCount: hidden))
                }
            }
            let original = commits[offset]
            let commit = Commit(
                hash: original.hash, shortHash: original.shortHash, parents: original.parents,
                authorName: original.authorName, authorEmail: original.authorEmail, authorDate: original.authorDate,
                subject: original.subject, body: original.body, refs: filteredRefs[offset] ?? []
            )
            nodes.append(RevisionGraphNode(commit: commit, reasons: reasons, edges: edges))
        }

        let layout = GraphLayout.compute(nodes.map { (hash: $0.commit.hash, parents: $0.edges.map(\.parent)) })
        return RevisionGraph(nodes: nodes, layout: layout, totalCommitCount: position.count)
    }
}
