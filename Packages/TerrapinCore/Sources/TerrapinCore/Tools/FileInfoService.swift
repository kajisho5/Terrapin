import Foundation

/// 1 つのファイル・フォルダの情報を読み、索引の印と実行権を切り替える。
/// 読み取り（`load`）は何も書き換えない。切り替えは索引を書き換えるので、呼び出し側で書き込みの順番待ちを通すこと。
public struct FileInfoService: Sendable {
    public let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// パスに `*` や `[` が含まれていてもそのままの名前として扱わせる。
    private static let literal = ["--literal-pathspecs"]

    /// 情報をまとめて読む。
    /// - Parameter path: リポジトリの最上位からの相対パス（最上位そのものは受け付けない）。
    public func load(root: String, path: String) async throws -> FileInfo {
        let path = try ToolsSupport.requirePath(path, label: tr("対象のパス"))

        let staged = try await runner.run(Self.literal + ["ls-files", "-s", "-z", "--", path], in: root, readOnly: true)
        let stageEntries = try FileInfoParser.parseStageEntries(staged.stdout)
        let exact = stageEntries.filter { $0.path == path }
        // 索引に 1 項目として記録されていれば（サブモジュールも含めて）ファイルとして扱う。
        let entry = exact.first { $0.stage == 0 } ?? exact.first
        let isDirectory: Bool
        if entry != nil {
            isDirectory = false
        } else {
            var directoryFlag: ObjCBool = false
            let absolute = (root as NSString).appendingPathComponent(path)
            let exists = FileManager.default.fileExists(atPath: absolute, isDirectory: &directoryFlag)
            isDirectory = (exists && directoryFlag.boolValue) || stageEntries.contains { $0.path.hasPrefix(path + "/") }
        }

        let mode = entry.map { FileInfo.IndexMode(octal: $0.mode) }
        var flags: FileInfo.Flags?
        if entry != nil {
            let listed = try await runner.run(Self.literal + ["ls-files", "-v", "-z", "--", path], in: root, readOnly: true)
            flags = try FileInfoParser.parseFlags(listed.stdout, path: path)
        }

        let status = try await runner.run(
            Self.literal + ["status", "--porcelain=v2", "-z", "-uall", "--ignored=matching", "--", path],
            in: root, readOnly: true
        )
        let entries = try StatusParser.parse(status.stdout).entries.filter {
            $0.path == path || $0.path.hasPrefix(path + "/")
        }
        let summary = FileInfoParser.summarize(entries: entries, isTracked: !stageEntries.isEmpty)

        var lastCommit: FileInfo.LastCommit?
        if try await UpstreamLookup.exists("HEAD", root: root, runner: runner) {
            let log = try await runner.run(
                Self.literal + ["log", "-1", "--no-show-signature", "--format=" + FileInfoParser.lastCommitFormat, "--", path],
                in: root, readOnly: true
            )
            lastCommit = try FileInfoParser.parseLastCommit(log.stdout)
        }

        let attributes = try await runner.run(["check-attr", "-a", "-z", "--", path], in: root, readOnly: true)

        return FileInfo(
            path: path, isDirectory: isDirectory, state: summary.state, kinds: summary.kinds,
            isTracked: !stageEntries.isEmpty, mode: mode, lastCommit: lastCommit,
            lfsPointer: try await lfsPointer(root: root, entry: entry),
            attributes: try FileInfoParser.parseAttributes(attributes.stdout),
            ignoreRule: try await ignoreRule(root: root, path: path),
            flags: flags
        )
    }

    /// 無視している規則。無視されていなければ nil。
    /// 追跡中のファイルは（規則に当たっていても）無視されていないものとして扱われる（git と同じ）。
    private func ignoreRule(root: String, path: String) async throws -> FileInfo.IgnoreRule? {
        var input = Data(path.utf8)
        input.append(0)
        do {
            let result = try await runner.run(
                ["check-ignore", "-v", "-z", "--stdin"], in: root, standardInput: input, readOnly: true
            )
            return try FileInfoParser.parseIgnoreRule(result.stdout)
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // check-ignore は「どれも無視されていない」を終了コード 1 で知らせる（エラーは 128）。
            return nil
        }
    }

    /// 索引に記録された中身が LFS のポインタなら読む。普通のファイル以外・ポインタより大きいものは nil。
    private func lfsPointer(root: String, entry: FileInfoParser.StageEntry?) async throws -> LFSPointer? {
        guard let entry, FileInfo.IndexMode(octal: entry.mode).canToggleExecutable else { return nil }
        let hash = try ToolsSupport.requireRevision(entry.hash, label: tr("ファイルのハッシュ"))
        let sizeText = ToolsSupport.trimmed(try await runner.run(["cat-file", "-s", hash], in: root, readOnly: true).stdout)
        guard let size = Int(sizeText) else {
            throw FileInfoParseError(record: sizeText)
        }
        guard size <= LFSPointer.maximumSize else { return nil }
        let blob = try await runner.run(["cat-file", "blob", hash], in: root, readOnly: true)
        return LFSPointer.parse(blob.stdout)
    }

    // MARK: - 切り替え（索引を書き換える）

    /// `assume-unchanged` の印を付ける・外す（`git update-index --[no-]assume-unchanged`）。
    public func setAssumeUnchanged(root: String, path: String, _ value: Bool) async throws {
        let path = try ToolsSupport.requirePath(path, label: tr("対象のパス"))
        try await runner.run(
            ["update-index", value ? "--assume-unchanged" : "--no-assume-unchanged", "--", path], in: root
        )
    }

    /// `skip-worktree` の印を付ける・外す（`git update-index --[no-]skip-worktree`）。
    public func setSkipWorktree(root: String, path: String, _ value: Bool) async throws {
        let path = try ToolsSupport.requirePath(path, label: tr("対象のパス"))
        try await runner.run(
            ["update-index", value ? "--skip-worktree" : "--no-skip-worktree", "--", path], in: root
        )
    }

    /// 索引の実行権を付ける・外す（`git update-index --chmod=+x / -x`）。
    /// 索引だけを変えると、作業ツリーのファイルの権限と食い違って「変更あり」に見えるので、
    /// 作業ツリーにファイルがあれば、その実行権も同じにそろえる（読み取りの権限がある人に実行権を付ける・すべて外す）。
    public func setExecutable(root: String, path: String, _ value: Bool) async throws {
        let path = try ToolsSupport.requirePath(path, label: tr("対象のパス"))
        try await runner.run(["update-index", value ? "--chmod=+x" : "--chmod=-x", "--", path], in: root)

        let absolute = (root as NSString).appendingPathComponent(path)
        // 作業ツリーに無い（消してある）ファイルは索引だけ変える。
        guard FileManager.default.fileExists(atPath: absolute) else { return }
        let attributes = try FileManager.default.attributesOfItem(atPath: absolute)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let current = (attributes[.posixPermissions] as? NSNumber)?.intValue else { return }
        let updated = Self.permissions(current, executable: value)
        if updated != current {
            try FileManager.default.setAttributes([.posixPermissions: updated], ofItemAtPath: absolute)
        }
    }

    /// 実行権を付けた・外した後の権限。付けるときは、読み取りの権限がある人（所有者・グループ・その他）に付ける。
    public static func permissions(_ current: Int, executable: Bool) -> Int {
        guard executable else { return current & ~0o111 }
        var result = current | 0o100
        if current & 0o040 != 0 { result |= 0o010 }
        if current & 0o004 != 0 { result |= 0o001 }
        return result
    }
}
