import Foundation
import TerrapinIPC

/// 状態の一覧画面（TortoiseGit の Check for modifications）に出す情報のまとめ。
public struct StatusOverview: Equatable, Sendable {
    /// 一覧に出す状態の種類。
    public enum Kind: String, CaseIterable, Equatable, Sendable {
        case modified = "Modified"
        case added = "Added"
        case deleted = "Deleted"
        case renamed = "Renamed"
        case conflicted = "Conflicted"
        case untracked = "Untracked"
        case ignored = "Ignored"
    }

    public struct File: Identifiable, Equatable, Sendable {
        /// リポジトリの最上位からの相対パス（リネームは新しい名前）。
        public let path: String
        public let kind: Kind
        /// バッジに使う状態。
        public let state: BadgeState
        /// 未追跡・無視のフォルダ（git が中身を列挙せずフォルダ 1 行で返したもの）。
        public let isDirectory: Bool
        /// リネーム・コピーのときの元のパス。
        public let originalPath: String?
        /// 索引側と作業ツリー側の状態を表す 2 文字。
        public let xy: String
        /// HEAD との差の増減行数。未追跡・無視・バイナリ、まだコミットが無いときは nil。
        public let count: LineCount?

        public var id: String { path }

        public init(
            path: String, kind: Kind, state: BadgeState, isDirectory: Bool = false, originalPath: String? = nil,
            xy: String, count: LineCount? = nil
        ) {
            self.path = path
            self.kind = kind
            self.state = state
            self.isDirectory = isDirectory
            self.originalPath = originalPath
            self.xy = xy
            self.count = count
        }
    }

    /// 現在のブランチ名。detached なら nil。
    public var branch: String?
    /// 上流の短い名前（`origin/main`）。未設定・参照が無いときは nil。
    public var upstream: String?
    /// 現在のブランチと上流の差（ahead = 送っていない数、behind = 取り込んでいない数）。上流が無ければ nil。
    /// 「behind」は最後に取得（fetch）した時点のリモートの状態で数える。
    public var aheadBehind: HistoryOperations.AheadBehind?
    public var files: [File]

    public init(
        branch: String? = nil, upstream: String? = nil, aheadBehind: HistoryOperations.AheadBehind? = nil,
        files: [File] = []
    ) {
        self.branch = branch
        self.upstream = upstream
        self.aheadBehind = aheadBehind
        self.files = files
    }
}

/// 状態の一覧を git から読み取る。読むだけで、何も書き換えない。
public struct StatusOverviewService: Sendable {
    public let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// `git status` の引数。未追跡はファイル単位で並べる（1 つずつ差分を見られるように）。
    /// git は「未追跡を出さずに無視だけ出す」組み合わせ（`-uno --ignored=matching`）を受け付けないので、
    /// そのときは未追跡も出させて、`load` の中で取り除く。
    public static func statusArguments(includeUntracked: Bool, includeIgnored: Bool) -> [String] {
        [
            "status", "--porcelain=v2", "--branch", "-z",
            includeUntracked || includeIgnored ? "-uall" : "-uno",
            includeIgnored ? "--ignored=matching" : "--ignored=no",
        ]
    }

    /// 1 件の状態から、一覧に出す種類を決める。
    public static func kind(of entry: StatusEntry) -> StatusOverview.Kind {
        if entry.state == .conflict { return .conflicted }
        if entry.xy == "??" { return .untracked }
        if entry.xy == "!!" { return .ignored }
        if entry.originalPath != nil || entry.xy.contains("R") { return .renamed }
        if entry.xy.contains("D") { return .deleted }
        if entry.xy.first == "A" || entry.xy.contains("C") { return .added }
        return .modified
    }

    /// 解析済みの結果を組み合わせる（git を呼ばない）。並びはパスの順。
    public static func make(
        report: StatusReport, counts: [String: LineCount], upstream: String?,
        aheadBehind: HistoryOperations.AheadBehind?
    ) -> StatusOverview {
        let files = report.entries.map { entry in
            StatusOverview.File(
                path: entry.path, kind: kind(of: entry), state: entry.state, isDirectory: entry.isDirectory,
                originalPath: entry.originalPath, xy: entry.xy, count: counts[entry.path]
            )
        }
        .sorted { $0.path < $1.path }
        return StatusOverview(branch: report.branch, upstream: upstream, aheadBehind: aheadBehind, files: files)
    }

    /// 一覧に必要な情報をまとめて読む。
    /// - Parameters:
    ///   - root: リポジトリの最上位（正規化済みの絶対パス）。
    ///   - includeUntracked: 未追跡のファイルを含めるか。
    ///   - includeIgnored: 無視されているものを含めるか。
    public func load(root: String, includeUntracked: Bool = true, includeIgnored: Bool = false) async throws -> StatusOverview {
        let status = try await runner.run(
            Self.statusArguments(includeUntracked: includeUntracked, includeIgnored: includeIgnored), in: root, readOnly: true
        )
        var report = try StatusParser.parse(status.stdout)
        if !includeUntracked { report.entries.removeAll { $0.xy == "??" } }

        // 最初のコミットの前は比べる相手（HEAD）が無いので、増減行数も上流との差も出さない。
        guard try await UpstreamLookup.exists("HEAD", root: root, runner: runner) else {
            return Self.make(report: report, counts: [:], upstream: nil, aheadBehind: nil)
        }
        let numstat = try await runner.run(NumstatParser.argumentsAgainstHead, in: root, readOnly: true)
        let counts = try NumstatParser.parse(numstat.stdout)

        var upstream: String?
        var aheadBehind: HistoryOperations.AheadBehind?
        if let branch = report.branch,
           let ref = try await UpstreamLookup.upstreamRef(of: branch, root: root, runner: runner) {
            upstream = UpstreamLookup.shortName(ref)
            aheadBehind = try await HistoryOperations(root: root, runner: runner).aheadBehind("HEAD", ref)
        }
        return Self.make(report: report, counts: counts, upstream: upstream, aheadBehind: aheadBehind)
    }
}
