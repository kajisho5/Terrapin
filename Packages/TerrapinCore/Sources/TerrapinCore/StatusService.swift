import Foundation
import TerrapinIPC

/// リポジトリの状態を git から読み取って `RepoSnapshot` にまとめる。
public struct StatusService: Sendable {
    public static let statusArguments = ["status", "--porcelain=v2", "--branch", "-z", "-unormal", "--ignored=matching"]
    /// 無視されたファイルを集めない `git status`（無視のバッジを出さない設定のとき）。
    public static let statusArgumentsWithoutIgnored = ["status", "--porcelain=v2", "--branch", "-z", "-unormal"]
    /// 未追跡のフォルダの中だけで、無視されたファイルを集める `git status`（後ろに `--` とフォルダが続く）。
    /// フォルダ名に `*` などがあっても文字どおりに扱わせるため、`--literal-pathspecs` を付ける。
    static let ignoredInsideArguments = ["--literal-pathspecs", "status", "--porcelain=v2", "-z", "-unormal", "--ignored=matching"]
    /// 未追跡のフォルダがこれより多いときは、フォルダを並べず全体を 1 回で読む（引数が長くなりすぎないように）。
    static let maxScopedUntrackedDirectories = 500
    public static let trackedArguments = ["ls-files", "-z"]

    public let runner: GitRunner
    public var propagateUntracked: Bool
    /// 無視されたファイルも集めるか。false のときは `--ignored` を付けずに読む（無視のバッジを出さない設定向け）。
    ///
    /// false のときの結果は、true の結果から無視のバッジ（`.ignored`）を「なし」に読み替えたものと同じになる。
    /// 未追跡のフォルダの中にある無視されたファイルは、無視の情報が無いとフォルダの「未追跡」を受け継いでしまうので、
    /// そのフォルダだけに絞ってもう 1 回読む（`--` でフォルダを指定すると、git は索引の確認もその中だけで済ませる）。
    public var includeIgnored: Bool
    /// 追跡ファイル一覧を覚えておく場所。nil なら毎回 `git ls-files` を実行する。
    public let trackedFileCache: TrackedFileCache?
    /// 自動の読み取り（Finder のバッジ）のとき、リポジトリの設定に書かれたプログラムを動かさないための確かめ。
    /// nil なら確かめない（利用者が開いた画面の読み取り。ターミナルの git と同じ動き）。
    public let configGuard: RepositoryConfigGuard?

    public init(
        runner: GitRunner, propagateUntracked: Bool = true, trackedFileCache: TrackedFileCache? = nil,
        includeIgnored: Bool = true, configGuard: RepositoryConfigGuard? = nil
    ) {
        self.runner = runner
        self.propagateUntracked = propagateUntracked
        self.includeIgnored = includeIgnored
        self.trackedFileCache = trackedFileCache
        self.configGuard = configGuard
    }

    /// - Parameter root: リポジトリの最上位（正規化済みの絶対パス）。
    public func snapshot(root: String) async throws -> RepoSnapshot {
        // `git status` はリポジトリの設定の fsmonitor のフックとフィルターを、`git ls-files` は fsmonitor のフックを
        // 動かしうる（確かめた事実）。`rev-parse` は動かさなかった。
        let overrides = try await configGuard?.overrideArguments(root: root, runner: runner) ?? []
        async let statusReport = fetchStatus(root: root, overrides: overrides)
        async let cleanBase = fetchCleanBase(root: root, overrides: overrides)
        let report = try await statusReport
        // 土台（追跡ファイルと親フォルダを「変更なし」で埋めたもの）は索引が変わらない間は共有し、毎回は差分だけを作る。
        let layered = RollUp.overlay(on: try await cleanBase, entries: report.entries, propagateUntracked: propagateUntracked)
        return RepoSnapshot(
            root: root, branch: report.branch, layered: layered, ahead: report.ahead, behind: report.behind,
            changeCounts: Self.changeCounts(of: report.entries)
        )
    }

    /// `git status` の項目を種類ごとに数える。無視されたものは数えない。
    public static func changeCounts(of entries: [StatusEntry]) -> MenuChangeCounts {
        var conflicted = 0, modified = 0, added = 0, untracked = 0
        for entry in entries {
            switch entry.state {
            case .conflict: conflicted += 1
            case .modified: modified += 1
            case .added: added += 1
            case .untracked: untracked += 1
            case .clean, .ignored, .none: break
            }
        }
        return MenuChangeCounts(conflicted: conflicted, modified: modified, added: added, untracked: untracked)
    }

    private func fetchStatus(root: String, overrides: [String]) async throws -> StatusReport {
        guard !includeIgnored else {
            return try StatusParser.parse(try await runner.run(overrides + Self.statusArguments, in: root, readOnly: true).stdout)
        }
        var report = try StatusParser.parse(
            try await runner.run(overrides + Self.statusArgumentsWithoutIgnored, in: root, readOnly: true).stdout
        )
        let untrackedDirectories = report.entries.filter { $0.state == .untracked && $0.isDirectory }.map(\.path)
        guard !untrackedDirectories.isEmpty else { return report }
        guard untrackedDirectories.count <= Self.maxScopedUntrackedDirectories else {
            // フォルダを並べると引数が長くなりすぎる。無視も集める設定のときと同じ読み方で、全体を読み直す。
            return try StatusParser.parse(try await runner.run(overrides + Self.statusArguments, in: root, readOnly: true).stdout)
        }
        let scoped = try await runner.run(
            overrides + Self.ignoredInsideArguments + ["--"] + untrackedDirectories.map { $0 + "/" }, in: root, readOnly: true
        )
        // 全体を無視つきで読んだときと同じく、無視の行は最後に並ぶ（git もそう出す）。
        report.entries += try StatusParser.parse(scoped.stdout).entries.filter { $0.state == .ignored }
        return report
    }

    private func fetchCleanBase(root: String, overrides: [String]) async throws -> RollUp.CleanBase {
        if let trackedFileCache {
            return try await trackedFileCache.cleanBase(root: root, runner: runner, overrides: overrides)
        }
        let result = try await runner.run(overrides + Self.trackedArguments, in: root, readOnly: true)
        return RollUp.CleanBase(tracked: Self.parseTrackedFiles(result.stdout))
    }

    /// `git ls-files -z` の出力を、正規化（NFC）済みの相対パスの並びにする。
    ///
    /// 区切りと ASCII の判定はバイト列のまま行い（`NULSeparatedRecords`）、文字列は 1 件につき 1 回だけ作る。
    /// ASCII だけのパスは正規化しても変わらないので、正規化を飛ばす。それ以外（日本語・濁点つき・不正なバイトを含む）は
    /// 1 件ずつ正規化する。結果は全件を正規化した場合と同じ。
    static func parseTrackedFiles(_ data: Data) -> [String] {
        var files: [String] = []
        NULSeparatedRecords.forEach(in: data) { bytes, isASCII in
            files.append(NULSeparatedRecords.normalizedPath(NULSeparatedRecords.string(bytes), isASCII: isASCII))
        }
        return files
    }
}
