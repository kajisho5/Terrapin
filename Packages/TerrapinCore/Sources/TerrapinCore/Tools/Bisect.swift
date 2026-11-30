import Foundation

/// 調べたコミットへの印。
public enum BisectVerdict: String, Equatable, Sendable {
    case good
    case bad
    case skip
}

/// 印を付けたあとの状況。
public enum BisectResult: Equatable, Sendable {
    /// まだ続く。`next` はいま取り出されている（次に調べる）コミット。
    /// `revisionsLeft` は次の 1 件のあとに調べる必要のあるおおよその件数、`estimatedSteps` はおおよその残り回数。
    case continuing(next: String, revisionsLeft: Int, estimatedSteps: Int)
    /// 原因のコミットが確定した。
    case found(commit: String)
}

/// `git bisect` の操作。bisect 中かどうかの判定は含まない。
///
/// 結果の判定には git の出力文面を使わない。`refs/bisect/bad` と `refs/bisect/good-*` から、
/// 「bad から辿れて good から辿れないコミット」の数を数える。それが 1 件（bad 自身だけ）なら確定。
/// そうでなければ `git rev-list --bisect-vars` の `bisect_nr` / `bisect_steps`（`key=値` の機械向けの出力）で残りを出し、
/// 次に調べるコミットは取り出し済みの `HEAD` から得る。
public struct BisectService: Sendable {
    private let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// bisect を始める。bad と good を最低 1 つずつ指定する。指定したコミットのうち途中のものが取り出される。
    public func start(root: String, bad: String, good: [String]) async throws -> BisectResult {
        let badRevision = try ToolsSupport.requireRevision(bad, label: tr("bad のコミット"))
        guard !good.isEmpty else { throw ToolsInputError(tr("good のコミットを 1 つ以上指定してください")) }
        let goodRevisions = try good.map { try ToolsSupport.requireRevision($0, label: tr("good のコミット")) }
        try await runner.run(["bisect", "start", badRevision] + goodRevisions + ["--"], in: root)
        return try await currentResult(root: root)
    }

    /// 取り出し中（または指定した）コミットに印を付ける。
    public func mark(root: String, _ verdict: BisectVerdict, revision: String? = nil) async throws -> BisectResult {
        var arguments = ["bisect", verdict.rawValue]
        if let revision { arguments.append(try ToolsSupport.requireRevision(revision, label: tr("コミット"))) }
        try await runner.run(arguments, in: root)
        return try await currentResult(root: root)
    }

    /// bisect を終えて、始める前のブランチ（`to` を指定したときはそのコミット）に戻る。
    public func reset(root: String, to commit: String? = nil) async throws {
        var arguments = ["bisect", "reset"]
        if let commit { arguments.append(try ToolsSupport.requireRevision(commit, label: tr("コミット"))) }
        try await runner.run(arguments, in: root)
    }

    /// 現在の bisect の状況を、参照から計算する。
    func currentResult(root: String) async throws -> BisectResult {
        let bad = ToolsSupport.trimmed(try await runner.run(
            ["rev-parse", "--verify", "refs/bisect/bad"], in: root, readOnly: true
        ).stdout)
        let goodRefs = ToolsSupport.lines(try await runner.run(
            ["for-each-ref", "--format=%(refname)", "refs/bisect/good-*"], in: root, readOnly: true
        ).stdout)
        guard !goodRefs.isEmpty else {
            throw ToolsInputError(tr("good のコミットがまだ指定されていません"))
        }
        let range = ["refs/bisect/bad", "--not"] + goodRefs

        let countText = ToolsSupport.trimmed(try await runner.run(
            ["rev-list", "--count"] + range, in: root, readOnly: true
        ).stdout)
        guard let count = Int(countText) else {
            throw ToolsInputError(tr("候補の数を読めませんでした: \(countText)"))
        }
        if count <= 1 { return .found(commit: bad) }

        let vars = Self.parseVariables(try await runner.run(
            ["rev-list", "--bisect-vars"] + range, in: root, readOnly: true
        ).stdout)
        guard let left = vars["bisect_nr"].flatMap(Int.init), let steps = vars["bisect_steps"].flatMap(Int.init) else {
            throw ToolsInputError(tr("残りの回数を読めませんでした"))
        }
        let head = ToolsSupport.trimmed(try await runner.run(["rev-parse", "HEAD"], in: root, readOnly: true).stdout)
        return .continuing(next: head, revisionsLeft: left, estimatedSteps: steps)
    }

    /// `bisect_rev='abc'` / `bisect_nr=4` の形の行を読む。
    static func parseVariables(_ data: Data) -> [String: String] {
        var values: [String: String] = [:]
        for line in ToolsSupport.lines(data) {
            guard let equal = line.firstIndex(of: "=") else { continue }
            var value = String(line[line.index(after: equal)...])
            if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") { value = String(value.dropFirst().dropLast()) }
            values[String(line[..<equal])] = value
        }
        return values
    }
}
