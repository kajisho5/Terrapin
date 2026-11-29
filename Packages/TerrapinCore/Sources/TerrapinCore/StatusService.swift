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
        async let cleanBase = fetchCleanBase(root: root)
        let report = try StatusParser.parse(try await statusResult.stdout)
        // 土台（追跡ファイルと親フォルダを「変更なし」で埋めたもの）は索引が変わらない間は共有し、毎回は差分だけを作る。
        let layered = RollUp.overlay(on: try await cleanBase, entries: report.entries, propagateUntracked: propagateUntracked)
        return RepoSnapshot(root: root, branch: report.branch, layered: layered, ahead: report.ahead, behind: report.behind)
    }

    private func fetchCleanBase(root: String) async throws -> RollUp.CleanBase {
        if let trackedFileCache {
            return try await trackedFileCache.cleanBase(root: root, runner: runner)
        }
        let result = try await runner.run(Self.trackedArguments, in: root, readOnly: true)
        return RollUp.CleanBase(tracked: Self.parseTrackedFiles(result.stdout))
    }

    /// `git ls-files -z` の出力を、正規化（NFC）済みの相対パスの並びにする。
    ///
    /// ASCII だけのパスは正規化しても変わらないので、正規化を飛ばす。それ以外（日本語・濁点つき・不正なバイトを含む）は
    /// 1 件ずつ正規化する。結果は全件を正規化した場合と同じ。
    static func parseTrackedFiles(_ data: Data) -> [String] {
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> [String] in
            let bytes = buffer.bindMemory(to: UInt8.self)
            var files: [String] = []
            var start = 0
            var isASCII = true
            for index in 0...bytes.count {
                let byte: UInt8 = index < bytes.count ? bytes[index] : 0
                if byte != 0 {
                    if byte >= 0x80 { isASCII = false }
                    continue
                }
                if index > start {
                    let text = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<index]), as: UTF8.self)
                    files.append(isASCII ? text : text.precomposedStringWithCanonicalMapping)
                }
                start = index + 1
                isASCII = true
            }
            return files
        }
    }
}
