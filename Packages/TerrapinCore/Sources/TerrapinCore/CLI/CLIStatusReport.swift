import Foundation
import TerrapinIPC

/// `terrapin status` が出す状態。値は常駐が `queryMenuContext` で答えたものだけを使う（ほかの道で作らない）。
///
/// JSON の形は docs/CLI.md に書いてあり、後から壊さない。項目を足すときは `schemaVersion` を変えずに足し、
/// 名前・型・意味を変える・項目を消すときだけ `schemaVersion` を上げる。値が無いときもキーは省かず `null` を出す。
public struct CLIStatusReport: Equatable, Sendable {
    public static let schemaVersion = 1

    public struct Upstream: Equatable, Sendable {
        public let ahead: Int
        public let behind: Int
    }

    /// 問い合わせたパス（正規化済みの絶対パス）。
    public let path: String
    public let repositoryRoot: String
    /// ブランチ上にいない（detached HEAD）ときは nil。
    public let branch: String?
    /// 上流が無いときは nil。`behind` は最後に取得（fetch）した時点のもの。
    public let upstream: Upstream?
    public let changes: MenuChangeCounts
    /// コミットできる変更（競合・変更・追加）があるか。
    public let hasChanges: Bool
    public let hasConflicts: Bool
    /// 途中の操作（`MenuOngoingOperation` の rawValue）。無ければ nil。
    public let ongoingOperation: MenuOngoingOperation?

    /// 常駐の答えから作る。リポジトリの外なら終了コード 3、状態を読めていない（`changes` が無い）なら終了コード 1。
    public static func make(path: String, context: MenuContext) -> Result<CLIStatusReport, CLIError> {
        guard context.isInsideRepository, let root = context.repositoryRoot else {
            return .failure(CommandLineInterface.notInRepository(path))
        }
        if context.hasOwnershipProblem { return .failure(ownershipProblem) }
        guard let changes = context.changes else { return .failure(stateUnavailable) }
        var upstream: Upstream?
        if let ahead = context.ahead, let behind = context.behind { upstream = Upstream(ahead: ahead, behind: behind) }
        return .success(CLIStatusReport(
            path: path, repositoryRoot: root, branch: context.branch, upstream: upstream, changes: changes,
            hasChanges: context.hasChanges, hasConflicts: context.hasConflicts, ongoingOperation: context.ongoingOperation
        ))
    }

    /// 常駐が答えたが、このリポジトリの状態をまだ読めていない（または、この項目を知らない古い常駐）。
    public static let stateUnavailable = CLIError(
        "Terrapin did not report the state of this repository (git may not be ready, 'git status' may have failed, "
            + "or the running background agent is an older version). Open Terrapin once and try again.",
        exitCode: .failure
    )

    /// 持ち主の違うフォルダで、git が状態の読み取りを断った（safe.directory）。
    public static let ownershipProblem = CLIError(
        "git refused to read this repository because its folder is owned by another user (safe.directory). "
            + "If you trust its contents, run 'terrapin safe-directory' in it to review and add the exception, "
            + "or add it yourself with 'git config --global --add safe.directory <path>'.",
        exitCode: .failure
    )

    /// 整形した JSON（キーは名前順、最後に改行なし）。
    public func json() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            return String(decoding: try encoder.encode(JSONShape(self)), as: UTF8.self)
        } catch {
            // 文字列と数だけなので失敗しない。失敗したら取り違えずに分かるようにする。
            preconditionFailure("status JSON encoding failed: \(error)")
        }
    }

    /// 人が読む形。
    public func text() -> String {
        var lines = [
            "Repository: \(repositoryRoot)",
            "Branch: \(branch ?? "(detached HEAD)")",
        ]
        if let upstream {
            if upstream.ahead == 0 && upstream.behind == 0 {
                lines.append("Upstream: up to date")
            } else {
                lines.append("Upstream: \(upstream.ahead) ahead, \(upstream.behind) behind")
            }
        } else {
            lines.append("Upstream: none")
        }
        if let ongoingOperation { lines.append("In progress: \(ongoingOperation.title)") }
        lines.append(
            "Changes: \(changes.total) (conflicted \(changes.conflicted), modified \(changes.modified), "
                + "added \(changes.added), untracked \(changes.untracked))"
        )
        return lines.joined(separator: "\n")
    }

    /// JSON に出す形。nil もキーを省かずに `null` として出す。
    private struct JSONShape: Encodable {
        let report: CLIStatusReport

        init(_ report: CLIStatusReport) {
            self.report = report
        }

        enum Keys: String, CodingKey {
            case schemaVersion, path, repositoryRoot, branch, upstream, changes, hasChanges, hasConflicts, ongoingOperation
        }

        enum UpstreamKeys: String, CodingKey { case ahead, behind }
        enum ChangeKeys: String, CodingKey { case conflicted, modified, added, untracked, total }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(CLIStatusReport.schemaVersion, forKey: .schemaVersion)
            try container.encode(report.path, forKey: .path)
            try container.encode(report.repositoryRoot, forKey: .repositoryRoot)
            if let branch = report.branch {
                try container.encode(branch, forKey: .branch)
            } else {
                try container.encodeNil(forKey: .branch)
            }
            if let upstream = report.upstream {
                var nested = container.nestedContainer(keyedBy: UpstreamKeys.self, forKey: .upstream)
                try nested.encode(upstream.ahead, forKey: .ahead)
                try nested.encode(upstream.behind, forKey: .behind)
            } else {
                try container.encodeNil(forKey: .upstream)
            }
            var changes = container.nestedContainer(keyedBy: ChangeKeys.self, forKey: .changes)
            try changes.encode(report.changes.conflicted, forKey: .conflicted)
            try changes.encode(report.changes.modified, forKey: .modified)
            try changes.encode(report.changes.added, forKey: .added)
            try changes.encode(report.changes.untracked, forKey: .untracked)
            try changes.encode(report.changes.total, forKey: .total)
            try container.encode(report.hasChanges, forKey: .hasChanges)
            try container.encode(report.hasConflicts, forKey: .hasConflicts)
            if let operation = report.ongoingOperation {
                try container.encode(operation.rawValue, forKey: .ongoingOperation)
            } else {
                try container.encodeNil(forKey: .ongoingOperation)
            }
        }
    }
}
