import Foundation
import TerrapinIPC

/// `git worktree list` の 1 件。
public struct Worktree: Equatable, Sendable {
    public let path: String
    /// 先頭のコミット。bare のときは nil。
    public let head: String?
    /// 展開されているブランチの完全な名前（`refs/heads/main`）。detached・bare のときは nil。
    public let branch: String?
    /// 一覧の先頭（元のワークツリー）かどうか。
    public let isMain: Bool
    public let isDetached: Bool
    public let isBare: Bool
    public let isLocked: Bool
    public let lockReason: String?
    /// 実体が消えていて `prune` で掃除できる登録。
    public let isPrunable: Bool
    public let prunableReason: String?

    /// `refs/heads/` を除いたブランチ名。
    public var branchName: String? {
        guard let branch else { return nil }
        return branch.hasPrefix("refs/heads/") ? String(branch.dropFirst("refs/heads/".count)) : branch
    }
}

public enum WorktreeParser {
    /// `git worktree list --porcelain -z` の出力を読む。
    /// 項目は NUL で終わり、ワークツリーの区切りは空の項目（NUL が 2 つ続く）。
    public static func parse(_ data: Data) -> [Worktree] {
        var result: [Worktree] = []
        var fields: [String: String] = [:]
        var flags: Set<String> = []

        func flush() {
            defer { fields = [:]; flags = [] }
            guard let path = fields["worktree"] else { return }
            result.append(Worktree(
                path: path, head: fields["HEAD"], branch: fields["branch"], isMain: result.isEmpty,
                isDetached: flags.contains("detached"), isBare: flags.contains("bare"),
                isLocked: flags.contains("locked"), lockReason: fields["locked"].flatMap { $0.isEmpty ? nil : $0 },
                isPrunable: flags.contains("prunable"), prunableReason: fields["prunable"].flatMap { $0.isEmpty ? nil : $0 }
            ))
        }

        for record in data.split(separator: 0, omittingEmptySubsequences: false) {
            let text = String(decoding: record, as: UTF8.self)
            if text.isEmpty {
                flush()
                continue
            }
            // `キー 値` または値のない `キー`。
            if let space = text.firstIndex(of: " ") {
                fields[String(text[..<space])] = String(text[text.index(after: space)...])
                flags.insert(String(text[..<space]))
            } else {
                flags.insert(text)
            }
        }
        flush()
        return result
    }
}

/// ワークツリーの一覧と操作。
public struct WorktreeService: Sendable {
    public let runner: GitRunner
    /// いずれかのワークツリーの最上位（正規化済みの絶対パス）。
    public let root: String
    public let extraGitArguments: [String]

    public init(runner: GitRunner, root: String, extraGitArguments: [String] = []) {
        self.runner = runner
        self.root = root
        self.extraGitArguments = extraGitArguments
    }

    @discardableResult
    private func git(_ arguments: [String], readOnly: Bool = false) async throws -> GitCommandResult {
        try await runner.run(extraGitArguments + arguments, in: root, readOnly: readOnly)
    }

    public func list() async throws -> [Worktree] {
        let parsed = WorktreeParser.parse(try await git(["worktree", "list", "--porcelain", "-z"], readOnly: true).stdout)
        // git は実体のパス（macOS では /private/var/... など）を返す。アプリの他の場所と同じ表記にそろえる。
        return parsed.map { item in
            Worktree(
                path: PathKey.normalize(path: item.path), head: item.head, branch: item.branch, isMain: item.isMain,
                isDetached: item.isDetached, isBare: item.isBare, isLocked: item.isLocked, lockReason: item.lockReason,
                isPrunable: item.isPrunable, prunableReason: item.prunableReason
            )
        }
    }

    /// 既存のブランチを新しいワークツリーに展開する。
    public func add(path: String, existingBranch: String) async throws {
        try await git(["worktree", "add", "--", path, existingBranch])
    }

    /// 新しいブランチを作って、新しいワークツリーに展開する。
    /// - Parameter startPoint: 新しいブランチの起点。nil なら現在の HEAD。
    public func add(path: String, newBranch: String, startPoint: String? = nil) async throws {
        var arguments = ["worktree", "add", "-b", newBranch, "--", path]
        if let startPoint { arguments.append(startPoint) }
        try await git(arguments)
    }

    /// 削除する。`force` のときは、未コミットの変更や未追跡のファイルがあっても消す
    /// （ロック中のワークツリーは `force` でも消えない。先に `unlock` する）。
    public func remove(path: String, force: Bool = false) async throws {
        try await git(["worktree", "remove"] + (force ? ["--force"] : []) + ["--", path])
    }

    /// 実体の無くなった登録を掃除する。
    public func prune() async throws {
        try await git(["worktree", "prune"])
    }

    public func lock(path: String, reason: String? = nil) async throws {
        var arguments = ["worktree", "lock"]
        if let reason { arguments += ["--reason", reason] }
        arguments += ["--", path]
        try await git(arguments)
    }

    public func unlock(path: String) async throws {
        try await git(["worktree", "unlock", "--", path])
    }
}
