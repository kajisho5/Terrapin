import Foundation

extension HistoryOperations {
    /// リモートの 1 件。
    public struct Remote: Equatable, Sendable {
        public let name: String
        /// 取得に使う URL（設定された文字のまま。`insteadOf` による書き換えは反映しない）。
        public let fetchURL: String
        /// 送信に使う URL。`pushurl` が設定されていなければ `fetchURL` と同じ。
        public let pushURL: String

        public init(name: String, fetchURL: String, pushURL: String) {
            self.name = name
            self.fetchURL = fetchURL
            self.pushURL = pushURL
        }
    }

    /// 2 つの参照の間で、それぞれにしかないコミットの数。
    public struct AheadBehind: Equatable, Sendable {
        /// 左（1 つ目）にあって右にないコミットの数。
        public let ahead: Int
        /// 右（2 つ目）にあって左にないコミットの数。
        public let behind: Int

        public init(ahead: Int, behind: Int) {
            self.ahead = ahead
            self.behind = behind
        }
    }

    // MARK: - ブランチ

    /// ローカルのブランチの名前を変える。新しい名前のブランチが既にあれば失敗する。
    public func renameBranch(_ name: String, to newName: String) async throws {
        try await runner.run(["branch", "-m", "--end-of-options", name, newName], in: root)
    }

    /// ローカルのブランチを消す。
    ///
    /// - Parameter force: マージ済みでなくても消す（`-D`）。
    /// - Throws: force なしで、マージ済みでないために消せなかったときは `HistoryError.branchNotFullyMerged`。
    ///   それ以外（存在しない、いま使っているブランチ、など）は `GitError`。
    public func deleteBranch(_ name: String, force: Bool = false) async throws {
        do {
            try await runner.run(["branch", force ? "-D" : "-d", "--end-of-options", name], in: root)
        } catch let error as GitError where !force && error.kind != .launchFailed {
            if try await isUnmergedBranch(name) { throw HistoryError.branchNotFullyMerged(branch: name, underlying: error) }
            throw error
        }
    }

    /// 「マージ済みでない」ことを、git の文面ではなく git と同じ基準で確かめる。
    /// git は、上流が設定されていれば上流に、なければ HEAD に取り込まれているかで判断する。
    /// 上流が設定されていても、その参照が無ければ（fetch --prune のあとなど）、git と同じく HEAD と比べる。
    private func isUnmergedBranch(_ name: String) async throws -> Bool {
        guard let branch = try await tipAndUpstream(ofBranch: name) else { return false }   // ブランチが無い
        let tip = branch.tip
        var reference: String?
        if let upstream = branch.upstream { reference = try await verify(upstream) }
        if reference == nil { reference = try await verify("HEAD") }
        guard let reference else { return false }
        do {
            try await runner.run(["merge-base", "--is-ancestor", tip, reference], in: root, readOnly: true)
            return false
        } catch let error as GitError where error.exitCode == 1 {
            // `--is-ancestor` は「祖先ではない」ときだけ終了コード 1 を返す。
            return true
        }
    }

    /// `ancestor` が `descendant` の祖先か（同じコミットも祖先に含める。`git merge-base --is-ancestor` と同じ）。
    public func isAncestor(_ ancestor: String, of descendant: String) async throws -> Bool {
        let first = try await resolveCommit(ancestor)
        let second = try await resolveCommit(descendant)
        do {
            try await runner.run(["merge-base", "--is-ancestor", first, second], in: root, readOnly: true)
            return true
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `--is-ancestor` は「祖先ではない」ときだけ終了コード 1 を返す。
            return false
        }
    }

    /// ローカルのブランチの先端のハッシュと、上流の完全な名前（`refs/remotes/origin/main`。設定されていなければ nil）。
    /// ブランチが無ければ nil。
    ///
    /// 上流は `for-each-ref` の `%(upstream)` で読む。`refs/heads/<名前>@{upstream}` のように、
    /// 完全な名前に `@{upstream}` を付けた形は git が解決できない（Issue #107）。
    /// 先端と上流は 1 回の実行で読む（分けると、そのあいだに変わって食い違う）。
    private func tipAndUpstream(ofBranch name: String) async throws -> (tip: String, upstream: String?)? {
        let ref = "refs/heads/" + name
        let result = try await runner.run(
            ["for-each-ref", "--format=%(refname)%00%(objectname)%00%(upstream)", ref], in: root, readOnly: true
        )
        // パターンは前方一致（`refs/heads/<名前>/…` にも当たる）なので、名前が同じ行だけを使う。
        let fields = String(decoding: result.stdout, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.split(separator: "\0", omittingEmptySubsequences: false).map(String.init) }
            .first { $0.count == 3 && $0[0] == ref }
        guard let fields else { return nil }
        return (fields[1], fields[2].isEmpty ? nil : fields[2])
    }

    /// 名前が指すオブジェクトのハッシュ。無ければ nil。
    private func verify(_ name: String) async throws -> String? {
        do {
            let result = try await runner.run(["rev-parse", "--verify", "-q", "--end-of-options", name], in: root, readOnly: true)
            return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `--verify -q` は、名前が解決できないときだけ何も言わずに終了コード 1 を返す。
            return nil
        }
    }

    /// ブランチの上流（追跡先）を設定する。
    /// - Parameter upstream: 上流の名前（`origin/main`）。
    public func setUpstream(branch: String, upstream: String) async throws {
        try await runner.run(["branch", "--set-upstream-to=" + upstream, "--end-of-options", branch], in: root)
    }

    /// ブランチの上流の設定を外す。
    public func unsetUpstream(branch: String) async throws {
        try await runner.run(["branch", "--unset-upstream", "--end-of-options", branch], in: root)
    }

    /// リモート側のブランチを消す。
    public func deleteRemoteBranch(_ branch: String, remote: String) async throws {
        try await runner.run(["push", "--delete", "--end-of-options", remote, "refs/heads/" + branch], in: root)
    }

    // MARK: - リモート

    static let remoteConfigArguments = ["config", "-z", "--get-regexp", "^remote\\..+\\.(url|pushurl)$"]

    /// リモートの一覧（設定ファイルに書かれた順）。URL が設定されていないリモートは含めない。
    public func remotes() async throws -> [Remote] {
        do {
            let result = try await runner.run(Self.remoteConfigArguments, in: root, readOnly: true)
            return try Self.parseRemotes(result.stdout)
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `--get-regexp` は、当てはまる設定が 1 つも無いときに終了コード 1 を返す。
            return []
        }
    }

    /// `config -z --get-regexp` の出力を読む。1 件は「キー 改行 値 NUL」。
    /// リモートの名前には `.` が入りうるので、キーの最初の `remote.` と最後の `.url` / `.pushurl` の間を名前とする。
    /// 同じキーが複数あるときは最初のものを使う。
    public static func parseRemotes(_ data: Data) throws -> [Remote] {
        var order: [String] = []
        var fetch: [String: String] = [:]
        var push: [String: String] = [:]
        for item in data.split(separator: 0, omittingEmptySubsequences: true) {
            let text = String(decoding: item, as: UTF8.self)
            guard let newline = text.firstIndex(of: "\n") else { throw LogParseError(record: text) }
            let key = String(text[..<newline])
            let value = String(text[text.index(after: newline)...])
            let name: String
            let isPush: Bool
            if key.hasPrefix("remote."), key.hasSuffix(".pushurl") {
                name = String(key.dropFirst("remote.".count).dropLast(".pushurl".count))
                isPush = true
            } else if key.hasPrefix("remote."), key.hasSuffix(".url") {
                name = String(key.dropFirst("remote.".count).dropLast(".url".count))
                isPush = false
            } else {
                throw LogParseError(record: text)
            }
            guard !name.isEmpty else { throw LogParseError(record: text) }
            if !order.contains(name) { order.append(name) }
            if isPush {
                if push[name] == nil { push[name] = value }
            } else if fetch[name] == nil {
                fetch[name] = value
            }
        }
        return order.compactMap { name in
            guard let url = fetch[name] else { return nil }
            return Remote(name: name, fetchURL: url, pushURL: push[name] ?? url)
        }
    }

    public func addRemote(name: String, url: String) async throws {
        try await runner.run(["remote", "add", "--end-of-options", name, url], in: root)
    }

    /// リモートの URL を変える。
    /// - Parameter push: true なら送信用の URL（`pushurl`）を変える。
    public func setRemoteURL(name: String, url: String, push: Bool = false) async throws {
        try await runner.run(["remote", "set-url"] + (push ? ["--push"] : []) + ["--end-of-options", name, url], in: root)
    }

    /// 送信用の URL（`pushurl`）の指定を消し、送信にも取得用の URL を使う状態に戻す。
    /// `pushurl` が設定されているときに呼ぶこと（設定が無いと git はエラーを返す）。
    public func clearRemotePushURL(name: String) async throws {
        try await runner.run(["config", "--unset-all", "remote.\(name).pushurl"], in: root)
    }

    /// リモートの名前を変える。追跡しているブランチの設定とリモートのブランチの名前も一緒に変わる。
    public func renameRemote(_ name: String, to newName: String) async throws {
        try await runner.run(["remote", "rename", "--end-of-options", name, newName], in: root)
    }

    /// リモートを消す。そのリモートのブランチ（`refs/remotes/<name>/…`）と追跡の設定も消える。
    public func removeRemote(_ name: String) async throws {
        try await runner.run(["remote", "remove", "--end-of-options", name], in: root)
    }

    // MARK: - 比較

    /// `left` と `right` の間の、それぞれにしかないコミットの数（`rev-list --left-right --count`）。
    public func aheadBehind(_ left: String, _ right: String) async throws -> AheadBehind {
        let result = try await runner.run(
            ["rev-list", "--left-right", "--count", "--end-of-options", left + "..." + right], in: root, readOnly: true
        )
        let numbers = String(decoding: result.stdout, as: UTF8.self)
            .split(whereSeparator: { $0 == "\t" || $0 == " " || $0 == "\n" }).compactMap { Int($0) }
        guard numbers.count == 2 else {
            throw LogParseError(record: String(decoding: result.stdout, as: UTF8.self))
        }
        return AheadBehind(ahead: numbers[0], behind: numbers[1])
    }

    /// ローカルのブランチと、その上流との差（左がブランチ、右が上流）。ブランチが無いか、上流が設定されていなければ nil。
    /// 上流が設定されていても、その参照が無い（fetch --prune のあとなど）ときは git のエラーになる。
    public func aheadBehindUpstream(ofBranch name: String) async throws -> AheadBehind? {
        guard let branch = try await tipAndUpstream(ofBranch: name), let upstream = branch.upstream else { return nil }
        return try await aheadBehind(branch.tip, upstream)
    }

    /// 2 つの参照のマージベース（共通の祖先のうち最も新しいもの）。共通の祖先が無ければ nil。
    public func mergeBase(_ left: String, _ right: String) async throws -> String? {
        do {
            let result = try await runner.run(["merge-base", "--end-of-options", left, right], in: root, readOnly: true)
            return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // 共通の祖先が無いときは何も出さずに終了コード 1 を返す（参照が無いなどは 128）。
            return nil
        }
    }
}
