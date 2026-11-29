import Foundation

/// リビジョングラフを git から読む。
public struct RevisionGraphService: Sendable {
    /// 節点を決めるのに要るのは親と参照だけなので、本文（`%b`）は読まない。
    /// 項目の数と並びを `LogParser.format` と揃え、本文の位置を空にしておくことで `LogParser.parse` でそのまま読める。
    public static let format = "%H%x00%h%x00%P%x00%an%x00%ae%x00%D%x00%s%x00%x00%at"

    static let headArguments = ["rev-parse", "--verify", "-q", "HEAD^{commit}"]

    public let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// `git log` に渡す引数。
    ///
    /// `--all` ではなく、ブランチ・（指定があれば）タグ・リモートのブランチを個別に指定する。
    /// `--all` だと `refs/stash` や `refs/notes/…` の、作業の履歴とは別の系列まで図に入ってしまうため。
    /// 子が親より先に出る順（`--topo-order`）は `GraphLayout` の前提。同じ枝のコミットがまとまって並ぶので、
    /// `--date-order` より図が読みやすい。
    /// - Parameter includeHead: HEAD がコミットを指しているとき true（ブランチの外にいる HEAD も図に入れる）。
    public static func arguments(options: RevisionGraphOptions, includeHead: Bool) -> [String] {
        var arguments = ["log", "-z", "--decorate=full", "--format=" + format, "--topo-order", "--branches"]
        if options.includeTags { arguments.append("--tags") }
        if options.includeRemoteBranches { arguments.append("--remotes") }
        if includeHead { arguments.append("HEAD") }
        arguments.append("--")
        return arguments
    }

    /// リポジトリ全体のリビジョングラフ。コミットが 1 件も無いときは空の図を返す。
    public func load(root: String, options: RevisionGraphOptions = RevisionGraphOptions()) async throws -> RevisionGraph {
        let includeHead = try await headHasCommit(root: root)
        let result = try await runner.run(Self.arguments(options: options, includeHead: includeHead), in: root, readOnly: true)
        return RevisionGraph.build(try LogParser.parse(result.stdout), options: options)
    }

    /// HEAD がコミットを指しているか（init 直後は指していない）。
    private func headHasCommit(root: String) async throws -> Bool {
        do {
            try await runner.run(Self.headArguments, in: root, readOnly: true)
            return true
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed && error.stderr.isEmpty {
            // `--verify -q` は、名前が解決できないだけなら何も出さずに終了コード 1 を返す。
            // それ以外の失敗（リポジトリではない、など）は標準エラーに理由が出るので、そのまま投げる。
            return false
        }
    }
}

/// リビジョングラフで選んでいる節点（最大 2 つ）。選んだ順を覚えておき、3 つ目を選ぶと古い方から外す。
public struct RevisionGraphSelection: Equatable, Sendable {
    public static let limit = 2

    /// 選んだ順のハッシュ。
    public private(set) var hashes: [String] = []

    public init(hashes: [String] = []) {
        self.hashes = Array(hashes.suffix(Self.limit))
    }

    /// クリックで 1 つだけを選ぶ。
    public mutating func select(_ hash: String) {
        hashes = [hash]
    }

    /// ⌘ クリック: 選んでいなければ加え（上限を超えたら最初に選んだものを外す）、選んでいれば外す。
    public mutating func toggle(_ hash: String) {
        if let index = hashes.firstIndex(of: hash) {
            hashes.remove(at: index)
        } else {
            hashes.append(hash)
            if hashes.count > Self.limit { hashes.removeFirst(hashes.count - Self.limit) }
        }
    }

    public mutating func clear() {
        hashes = []
    }

    public func contains(_ hash: String) -> Bool {
        hashes.contains(hash)
    }

    /// 図を読み直したあと、図から消えた節点を選択から外す。
    public mutating func keepOnly(in graph: RevisionGraph) {
        hashes = hashes.filter { graph.index(of: $0) != nil }
    }

    /// 2 つ選んでいるとき、比べる向き。図の下にある方（古い側）を `base`、上にある方を `target` にする。
    public func comparison(in graph: RevisionGraph) -> (base: String, target: String)? {
        guard hashes.count == 2, let first = graph.index(of: hashes[0]), let second = graph.index(of: hashes[1]) else {
            return nil
        }
        return first > second ? (hashes[0], hashes[1]) : (hashes[1], hashes[0])
    }
}
