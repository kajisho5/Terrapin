import Foundation

// Push / Pull / Fetch の詳細オプション（TortoiseGit の各画面と同等）と、送受信の予定の一覧。
// 引数の組み立ては純粋な static 関数にして、git を呼ばずに確かめられるようにしてある。

/// 実行の前に分かる、オプションの組み合わせの誤り。
public enum TransferOptionsError: Error, Equatable, Sendable {
    /// 一緒に使えない 2 つのオプション（git のオプション名）。
    case conflicting(String, String)
    /// ブランチを指定するには、リモート名も必要。
    case remoteRequired
    /// 浅い取得の深さは 1 以上。
    case invalidDepth(Int)

    /// 画面に出す説明。
    public var message: String {
        switch self {
        case .conflicting(let first, let second):
            return tr("\(first) と \(second) は一緒に指定できません。")
        case .remoteRequired:
            return tr("ブランチやタグを指定するときは、リモートも指定してください。")
        case .invalidDepth(let depth):
            return tr("取得する深さには 1 以上を指定してください（指定: \(depth)）。")
        }
    }
}

// MARK: - Push

/// Push の force の種類。
public enum PushForce: String, CaseIterable, Equatable, Sendable {
    case none
    /// 最後に取得したあとでリモートが進んでいなければ上書きする（`--force-with-lease`）。
    case forceWithLease
    /// 無条件に上書きする（`--force`）。リモート側のコミットを失わせることがある。
    case force
}

/// Push でタグを送るかどうか。
public enum PushTagMode: String, CaseIterable, Equatable, Sendable {
    case none
    /// 手元のタグをすべて送る（`--tags`）。
    case all
    /// 送るコミットに付いた注釈つきタグだけを送る（`--follow-tags`）。
    case follow
}

/// サブモジュールの扱い（`--recurse-submodules=`）。
public enum SubmoduleRecursion: String, CaseIterable, Equatable, Sendable {
    /// サブモジュールの新しいコミットが送られていなければ止める。
    case check
    /// 送られていないサブモジュールのコミットも先に送る。
    case onDemand = "on-demand"
    /// 確かめない。
    case no
}

public struct PushOptions: Equatable, Sendable {
    /// 送り先のリモート名。nil なら git の既定（上流の設定）に任せる。
    public var remote: String?
    /// 送るローカルブランチ。nil なら現在のブランチ。
    public var localBranch: String?
    /// リモート側のブランチ名。nil ならローカルと同じ名前。
    public var remoteBranch: String?
    /// すべてのローカルブランチを送る（`--all`）。
    public var allBranches: Bool
    public var tags: PushTagMode
    /// 送ったブランチを上流として設定する（`--set-upstream`）。
    public var setUpstream: Bool
    public var force: PushForce
    /// nil なら指定しない（git の設定に任せる）。
    public var recurseSubmodules: SubmoduleRecursion?
    /// このタグだけを送る（`refs/tags/<名前>`）。nil ならブランチを送る。ブランチの指定・`--all`・`--tags` とは一緒に使えない。
    public var tag: String?

    public init(
        remote: String? = nil, localBranch: String? = nil, remoteBranch: String? = nil, allBranches: Bool = false,
        tags: PushTagMode = .none, setUpstream: Bool = false, force: PushForce = .none,
        recurseSubmodules: SubmoduleRecursion? = nil, tag: String? = nil
    ) {
        self.remote = remote
        self.localBranch = localBranch
        self.remoteBranch = remoteBranch
        self.allBranches = allBranches
        self.tags = tags
        self.setUpstream = setUpstream
        self.force = force
        self.recurseSubmodules = recurseSubmodules
        self.tag = tag
    }

    /// ブランチを名指しで送るか（`ローカル:リモート` の形を付けるか）。タグを送るときは付けない。
    var needsRefspec: Bool {
        tag == nil && !allBranches && (localBranch != nil || remoteBranch != nil || setUpstream)
    }

    /// 組み合わせの誤りを確かめる。
    public func validate() throws {
        if allBranches {
            if tags == .all { throw TransferOptionsError.conflicting("--all", "--tags") }
            if localBranch != nil || remoteBranch != nil {
                throw TransferOptionsError.conflicting("--all", tr("ブランチの指定"))
            }
        }
        if tag != nil {
            if allBranches { throw TransferOptionsError.conflicting("--all", tr("タグの指定")) }
            if tags == .all { throw TransferOptionsError.conflicting("--tags", tr("タグの指定")) }
            if localBranch != nil || remoteBranch != nil || setUpstream {
                throw TransferOptionsError.conflicting(tr("タグの指定"), tr("ブランチの指定"))
            }
            if remote == nil { throw TransferOptionsError.remoteRequired }
        }
        if needsRefspec || (allBranches && setUpstream), remote == nil { throw TransferOptionsError.remoteRequired }
        for name in [remote, localBranch, remoteBranch, tag].compactMap({ $0 }) { try TransferNames.validate(name) }
    }

    /// `git push` の引数。
    /// - Parameter currentBranch: 現在のブランチ名（detached なら nil）。`localBranch` が nil でブランチを名指しするときに使う。
    /// - Throws: `TransferOptionsError`、名前が使えない形なら `RepositoryOperationError.invalidArgument`、
    ///   送るブランチが決まらない（detached）なら `RepositoryOperationError.detachedHead`。
    public static func arguments(_ options: PushOptions, currentBranch: String?) throws -> [String] {
        try options.validate()
        var arguments = ["push", "--progress"]
        switch options.force {
        case .none: break
        case .forceWithLease: arguments.append("--force-with-lease")
        case .force: arguments.append("--force")
        }
        switch options.tags {
        case .none: break
        case .all: arguments.append("--tags")
        case .follow: arguments.append("--follow-tags")
        }
        if options.setUpstream { arguments.append("--set-upstream") }
        if let recursion = options.recurseSubmodules { arguments.append("--recurse-submodules=" + recursion.rawValue) }
        if options.allBranches { arguments.append("--all") }
        if let remote = options.remote { arguments.append(remote) }
        if options.needsRefspec {
            guard let local = options.localBranch ?? currentBranch else { throw RepositoryOperationError.detachedHead }
            try TransferNames.validate(local)
            let target = options.remoteBranch ?? local
            arguments.append("refs/heads/\(local):refs/heads/\(target)")
        }
        if let tag = options.tag { arguments.append("refs/tags/\(tag):refs/tags/\(tag)") }
        return arguments
    }
}

// MARK: - Pull / Fetch

/// Pull での取り込み方。
public enum PullIntegration: String, CaseIterable, Equatable, Sendable {
    /// マージする（必要ならマージコミットを作る）。
    case merge
    /// 手元のコミットを付け替える（`--rebase`）。
    case rebase
    /// 早送りできるときだけ取り込む（`--ff-only`）。履歴が分かれていれば失敗する。
    case fastForwardOnly
}

/// タグの取得のしかた。
public enum TagFetchMode: String, CaseIterable, Equatable, Sendable {
    /// git の既定（取得したコミットに付いたタグだけ）。
    case automatic
    /// すべてのタグを取得する（`--tags`）。
    case all
    /// タグを取得しない（`--no-tags`）。
    case none

    var argument: String? {
        switch self {
        case .automatic: return nil
        case .all: return "--tags"
        case .none: return "--no-tags"
        }
    }
}

public struct PullOptions: Equatable, Sendable {
    /// 取り込み元のリモート名。nil なら上流の設定に任せる。
    public var remote: String?
    /// 取り込むリモート側のブランチ名。nil なら上流。指定するときは `remote` も必要。
    public var remoteBranch: String?
    public var integration: PullIntegration
    /// 変更を 1 つにまとめて索引に載せるだけで、コミットしない（`--squash`）。マージのときだけ。
    public var squash: Bool
    /// マージの途中で止めて、コミットしない（`--no-commit`）。マージのときだけ。
    public var noCommit: Bool
    public var tags: TagFetchMode
    /// リモートで消されたブランチを、手元の追跡情報からも消す（`--prune`）。
    public var prune: Bool

    public init(
        remote: String? = nil, remoteBranch: String? = nil, integration: PullIntegration = .merge,
        squash: Bool = false, noCommit: Bool = false, tags: TagFetchMode = .automatic, prune: Bool = false
    ) {
        self.remote = remote
        self.remoteBranch = remoteBranch
        self.integration = integration
        self.squash = squash
        self.noCommit = noCommit
        self.tags = tags
        self.prune = prune
    }

    public func validate() throws {
        switch integration {
        case .merge:
            break
        case .rebase:
            if squash { throw TransferOptionsError.conflicting("--rebase", "--squash") }
            if noCommit { throw TransferOptionsError.conflicting("--rebase", "--no-commit") }
        case .fastForwardOnly:
            if squash { throw TransferOptionsError.conflicting("--ff-only", "--squash") }
            if noCommit { throw TransferOptionsError.conflicting("--ff-only", "--no-commit") }
        }
        if remoteBranch != nil, remote == nil { throw TransferOptionsError.remoteRequired }
        for name in [remote, remoteBranch].compactMap({ $0 }) { try TransferNames.validate(name) }
    }

    /// `git pull` の引数。マージのときもメッセージの編集画面は開かせない。
    public static func arguments(_ options: PullOptions) throws -> [String] {
        try options.validate()
        var arguments = ["pull", "--progress"]
        switch options.integration {
        case .merge:
            arguments += ["--no-rebase", "--no-edit"]
            if options.squash { arguments.append("--squash") }
            if options.noCommit { arguments.append("--no-commit") }
        case .rebase:
            arguments.append("--rebase")
        case .fastForwardOnly:
            // 利用者の設定（pull.rebase）で rebase に変わらないよう、明示的に外す。
            arguments += ["--no-rebase", "--ff-only"]
        }
        if let tags = options.tags.argument { arguments.append(tags) }
        if options.prune { arguments.append("--prune") }
        if let remote = options.remote {
            arguments.append(remote)
            if let branch = options.remoteBranch { arguments.append("refs/heads/" + branch) }
        }
        return arguments
    }
}

public struct FetchOptions: Equatable, Sendable {
    /// 取得元のリモート名。nil なら既定のリモート。
    public var remote: String?
    /// すべてのリモートから取得する（`--all`）。
    public var allRemotes: Bool
    public var prune: Bool
    public var tags: TagFetchMode
    /// 浅い取得の深さ（`--depth`）。nil なら指定しない。
    public var depth: Int?

    public init(
        remote: String? = nil, allRemotes: Bool = false, prune: Bool = false, tags: TagFetchMode = .automatic,
        depth: Int? = nil
    ) {
        self.remote = remote
        self.allRemotes = allRemotes
        self.prune = prune
        self.tags = tags
        self.depth = depth
    }

    public func validate() throws {
        if allRemotes, remote != nil { throw TransferOptionsError.conflicting("--all", tr("リモートの指定")) }
        if let depth, depth < 1 { throw TransferOptionsError.invalidDepth(depth) }
        if let remote { try TransferNames.validate(remote) }
    }

    /// `git fetch` の引数。
    public static func arguments(_ options: FetchOptions) throws -> [String] {
        try options.validate()
        var arguments = ["fetch", "--progress"]
        if options.prune { arguments.append("--prune") }
        if let tags = options.tags.argument { arguments.append(tags) }
        if let depth = options.depth { arguments.append("--depth=\(depth)") }
        if options.allRemotes {
            arguments.append("--all")
        } else if let remote = options.remote {
            arguments.append(remote)
        }
        return arguments
    }
}

/// 名前の確かめ。
enum TransferNames {
    /// オプションと取り違えられる名前を断る。
    static func validate(_ name: String) throws {
        guard !name.isEmpty, !name.hasPrefix("-"), !name.contains(where: { $0.isNewline || $0 == "\0" }) else {
            throw RepositoryOperationError.invalidArgument(name)
        }
    }
}

// MARK: - 送受信の予定

/// 送受信の予定。現在の（または指定した）ブランチと、比べる相手のリモートのブランチの差。
public struct TransferPlan: Equatable, Sendable {
    /// 手元のブランチ名（`main`）。
    public let localBranch: String
    /// 比べる相手の短い名前（`origin/main`）。
    public let upstream: String
    /// 比べる相手の完全な名前（`refs/remotes/origin/main`）。
    public let upstreamRef: String
    /// 出ていくコミット（`upstream..local`）。新しい順。件数の上限で切ることがある。
    public let outgoing: [Commit]
    /// 入ってくるコミット（`local..upstream`）。新しい順。件数の上限で切ることがある。
    public let incoming: [Commit]
    /// 出ていくコミットの本当の件数（上限で切る前）。
    public let outgoingCount: Int
    /// 入ってくるコミットの本当の件数（上限で切る前）。
    public let incomingCount: Int

    public init(
        localBranch: String, upstream: String, upstreamRef: String, outgoing: [Commit], incoming: [Commit],
        outgoingCount: Int, incomingCount: Int
    ) {
        self.localBranch = localBranch
        self.upstream = upstream
        self.upstreamRef = upstreamRef
        self.outgoing = outgoing
        self.incoming = incoming
        self.outgoingCount = outgoingCount
        self.incomingCount = incomingCount
    }
}

/// 上流の調べ方（StatusOverview と共用）。
enum UpstreamLookup {
    /// ブランチの上流の完全な名前（`refs/remotes/origin/main`）。設定されていないか、参照が無ければ nil。
    static func upstreamRef(of branch: String, root: String, runner: GitRunner) async throws -> String? {
        let full = "refs/heads/" + branch
        // パターンは前方一致（`refs/heads/a` は `refs/heads/a/b` にも当たる）なので、名前が一致する行だけ使う。
        let result = try await runner.run(
            ["for-each-ref", "--format=%(refname)%00%(upstream)", full], in: root, readOnly: true
        )
        for line in result.stdout.split(separator: 0x0A, omittingEmptySubsequences: true) {
            let fields = line.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count == 2, fields[0] == full else { continue }
            guard !fields[1].isEmpty else { return nil }
            return try await exists(fields[1], root: root, runner: runner) ? fields[1] : nil
        }
        return nil
    }

    /// 参照がコミットを指して存在するか。
    static func exists(_ ref: String, root: String, runner: GitRunner) async throws -> Bool {
        do {
            try await runner.run(["rev-parse", "--verify", "-q", "--end-of-options", ref + "^{commit}"], in: root, readOnly: true)
            return true
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `--verify -q` は、名前が解決できないときだけ何も言わずに終了コード 1 を返す。
            return false
        }
    }

    /// 表示用の短い名前。
    static func shortName(_ ref: String) -> String {
        for prefix in ["refs/remotes/", "refs/heads/"] where ref.hasPrefix(prefix) {
            return String(ref.dropFirst(prefix.count))
        }
        return ref
    }
}

extension RepositoryOperations {
    // MARK: - 詳細オプションつきの通信

    /// オプションを指定して送る。認証の入力を許す。Task のキャンセルで中止できる。
    ///
    /// **`force` が `.force` / `.forceWithLease` のときは取り消せない操作。** 確認は画面側の責任。
    public func push(
        _ options: PushOptions, onOutput: @escaping @Sendable (GitOutputLine) -> Void = { _ in }
    ) async throws {
        try options.validate()
        try await UndoRefs.checkBeforePush(runner: runner, root: root)
        var current: String?
        if options.needsRefspec, options.localBranch == nil {
            current = try await LogService(runner: runner).currentBranch(root: root)
        }
        let arguments = try PushOptions.arguments(options, currentBranch: current)
        try await runner.runStreaming(arguments, in: root, interactive: true, onOutput: onOutput)
    }

    /// オプションを指定して取り込む。認証の入力を許す。Task のキャンセルで中止できる。
    /// 競合したときや、早送りだけの指定で履歴が分かれていたときは `GitError` になる。
    public func pull(
        _ options: PullOptions, onOutput: @escaping @Sendable (GitOutputLine) -> Void = { _ in }
    ) async throws {
        let arguments = try PullOptions.arguments(options)
        try await runner.runStreaming(arguments, in: root, interactive: true, onOutput: onOutput)
    }

    /// オプションを指定して取得する。認証の入力を許す。Task のキャンセルで中止できる。
    public func fetch(
        _ options: FetchOptions, onOutput: @escaping @Sendable (GitOutputLine) -> Void = { _ in }
    ) async throws {
        let arguments = try FetchOptions.arguments(options)
        try await runner.runStreaming(arguments, in: root, interactive: true, onOutput: onOutput)
    }

    // MARK: - 送受信の予定

    /// 送受信の予定（出ていくコミットと入ってくるコミット）を調べる。git の通信はしない。
    ///
    /// 「入ってくる」コミットは、最後に取得（fetch）した時点のリモートの状態から計算する。
    /// まだ取得していないリモートの変更は含まれないので、正確に知るには先に fetch すること。
    ///
    /// - Parameters:
    ///   - localBranch: 手元のブランチ。nil なら現在のブランチ。
    ///   - remote: 比べる相手のリモート。nil なら `localBranch` の上流と比べる。
    ///   - remoteBranch: 比べる相手のリモート側のブランチ名。nil なら `localBranch` と同じ名前。`remote` があるときだけ使う。
    ///   - limit: 一覧に入れるコミットの上限（件数そのものは別に正確に数える）。nil なら上限なし。
    /// - Returns: 比べる相手が無い（上流が未設定、リモートのブランチがまだ無い、detached、コミットがまだ無い）ときは nil。
    public func transferPlan(
        localBranch: String? = nil, remote: String? = nil, remoteBranch: String? = nil, limit: Int? = 100
    ) async throws -> TransferPlan? {
        let resolvedBranch: String?
        if let localBranch {
            resolvedBranch = localBranch
        } else {
            resolvedBranch = try await LogService(runner: runner).currentBranch(root: root)
        }
        guard let branch = resolvedBranch else { return nil }
        try TransferNames.validate(branch)
        let localRef = "refs/heads/" + branch
        guard try await UpstreamLookup.exists(localRef, root: root, runner: runner) else { return nil }

        let targetRef: String
        if let remote {
            try TransferNames.validate(remote)
            let name = remoteBranch ?? branch
            try TransferNames.validate(name)
            targetRef = "refs/remotes/\(remote)/\(name)"
            guard try await UpstreamLookup.exists(targetRef, root: root, runner: runner) else { return nil }
        } else {
            guard let upstream = try await UpstreamLookup.upstreamRef(of: branch, root: root, runner: runner) else {
                return nil
            }
            targetRef = upstream
        }

        let log = LogService(runner: runner)
        let outgoing = try await log.commits(root: root, query: LogQuery(scope: .ref("\(targetRef)..\(localRef)"), maxCount: limit))
        let incoming = try await log.commits(root: root, query: LogQuery(scope: .ref("\(localRef)..\(targetRef)"), maxCount: limit))
        let counts = try await HistoryOperations(root: root, runner: runner).aheadBehind(localRef, targetRef)
        return TransferPlan(
            localBranch: branch, upstream: UpstreamLookup.shortName(targetRef), upstreamRef: targetRef,
            outgoing: outgoing, incoming: incoming, outgoingCount: counts.ahead, incomingCount: counts.behind
        )
    }
}
