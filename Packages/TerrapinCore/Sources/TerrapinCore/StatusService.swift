import Foundation

/// リポジトリの状態を git から読み取って `RepoSnapshot` にまとめる。
public struct StatusService: Sendable {
    public static let statusArguments = ["status", "--porcelain=v2", "--branch", "-z", "-unormal", "--ignored=matching"]
    public static let trackedArguments = ["ls-files", "-z"]

    public let runner: GitRunner
    public var propagateUntracked: Bool

    public init(runner: GitRunner, propagateUntracked: Bool = true) {
        self.runner = runner
        self.propagateUntracked = propagateUntracked
    }

    /// - Parameter root: リポジトリの最上位（正規化済みの絶対パス）。
    public func snapshot(root: String) async throws -> RepoSnapshot {
        async let statusResult = runner.run(Self.statusArguments, in: root, readOnly: true)
        async let trackedResult = runner.run(Self.trackedArguments, in: root, readOnly: true)
        let report = try StatusParser.parse(try await statusResult.stdout)
        let tracked = Self.parseTrackedFiles(try await trackedResult.stdout)
        let rollUp = RollUp.compute(tracked: tracked, entries: report.entries, propagateUntracked: propagateUntracked)
        return RepoSnapshot(
            root: root, branch: report.branch, badges: rollUp.badges, inheritedDirectories: rollUp.inheritedDirectories
        )
    }

    static func parseTrackedFiles(_ data: Data) -> [String] {
        data.split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self).precomposedStringWithCanonicalMapping }
    }
}
