import Foundation

/// リポジトリの状態を git から読み取って `RepoSnapshot` にまとめる。
public struct StatusService: Sendable {
    public static let statusArguments = ["status", "--porcelain=v2", "--branch", "-z", "-unormal", "--ignored=matching"]
    public static let trackedArguments = ["ls-files", "-z"]

    public let runner: GitRunner
    public var propagateUntracked: Bool
    /// 追跡ファイル一覧を覚えておく場所。nil なら毎回 `git ls-files` を実行する。
    public let trackedFileCache: TrackedFileCache?

    public init(runner: GitRunner, propagateUntracked: Bool = true, trackedFileCache: TrackedFileCache? = nil) {
        self.runner = runner
        self.propagateUntracked = propagateUntracked
        self.trackedFileCache = trackedFileCache
    }

    /// - Parameter root: リポジトリの最上位（正規化済みの絶対パス）。
    public func snapshot(root: String) async throws -> RepoSnapshot {
        async let statusResult = runner.run(Self.statusArguments, in: root, readOnly: true)
        async let trackedFiles = fetchTrackedFiles(root: root)
        let report = try StatusParser.parse(try await statusResult.stdout)
        let tracked = try await trackedFiles
        let rollUp = RollUp.compute(tracked: tracked, entries: report.entries, propagateUntracked: propagateUntracked)
        return RepoSnapshot(
            root: root, branch: report.branch, badges: rollUp.badges, inheritedDirectories: rollUp.inheritedDirectories
        )
    }

    private func fetchTrackedFiles(root: String) async throws -> [String] {
        if let trackedFileCache {
            return try await trackedFileCache.trackedFiles(root: root, runner: runner)
        }
        let result = try await runner.run(Self.trackedArguments, in: root, readOnly: true)
        return Self.parseTrackedFiles(result.stdout)
    }

    static func parseTrackedFiles(_ data: Data) -> [String] {
        data.split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self).precomposedStringWithCanonicalMapping }
    }
}
