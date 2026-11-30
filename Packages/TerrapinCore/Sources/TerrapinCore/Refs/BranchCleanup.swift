import Foundation

/// 取り込み済みのブランチの掃除（Issue #86）で、手元のブランチ 1 つをどう扱うか。
public struct BranchCleanupCandidate: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        /// 取り込み先から辿れる。
        case merged
        /// 上流が消えた。取り込み先からは辿れない（まとめて 1 個のコミットにして取り込まれた可能性がある。要確認）。
        case upstreamGone
        /// 候補から外した。
        case skipped(SkipReason)
    }

    public enum SkipReason: Equatable, Sendable {
        /// 現在のブランチ。
        case current
        /// 別の作業ツリーで使用中。
        case checkedOutElsewhere(path: String)
        /// 取り込み先そのもの（取り込み先に手元のブランチを選んだとき）。
        case isBase
        /// 取り込み先を上流にしているブランチ（`main` など）。
        case tracksBase
        /// 取り込まれていないコミットがある。
        case notMerged(ahead: Int)
    }

    /// 短い名前（`feature/payment`）。git が返した文字のまま。
    public let name: String
    /// 先端の完全なハッシュ。
    public let hash: String
    /// 上流の短い名前（`origin/feature/payment`）。設定されていなければ nil。
    public let upstream: String?
    /// 上流が設定されているのに、その参照が手元に無い（リモートで消えて、Fetch の prune で片付いた）。
    public let upstreamIsGone: Bool
    public let lastCommitDate: Date
    public let verdict: Verdict

    public init(
        name: String, hash: String, upstream: String?, upstreamIsGone: Bool, lastCommitDate: Date, verdict: Verdict
    ) {
        self.name = name
        self.hash = hash
        self.upstream = upstream
        self.upstreamIsGone = upstreamIsGone
        self.lastCommitDate = lastCommitDate
        self.verdict = verdict
    }

    /// 完全な名前（`refs/heads/feature/payment`）。
    public var ref: String { "refs/heads/" + name }

    /// 消せるブランチとして並べるか。
    public var isDeletable: Bool {
        if case .skipped = verdict { return false }
        return true
    }
}

/// 取り込み先（そこから辿れるブランチを「取り込み済み」とみなす参照）。
public struct BranchCleanupBase: Equatable, Hashable, Sendable {
    /// 完全な名前（`refs/remotes/origin/main`、`refs/heads/main`）。
    public let ref: String

    public init(ref: String) {
        self.ref = ref
    }

    /// 短い名前（`origin/main`、`main`）。
    public var name: String {
        for prefix in ["refs/heads/", "refs/remotes/"] where ref.hasPrefix(prefix) {
            return String(ref.dropFirst(prefix.count))
        }
        return ref
    }
}

/// 掃除の窓に並べるもの。
public struct BranchCleanupListing: Equatable, Sendable {
    /// 判定に使った取り込み先。決められなかった（上流も `origin/HEAD` も無く、ブランチ上にもいない）ときは nil で、候補は空。
    public let base: BranchCleanupBase?
    /// 取り込み先の、判定したときの位置（完全なハッシュ）。
    public let baseHash: String?
    /// 取り込み先に選べるもの（リモートのブランチ、手元のブランチの順）。
    public let baseOptions: [BranchCleanupBase]
    /// 消せるブランチ（取り込み済みが先、要確認があと。それぞれ名前の順）。
    public let deletable: [BranchCleanupCandidate]
    /// 候補から外したもの（現在のブランチが先頭、あとは名前の順）。
    public let skipped: [BranchCleanupCandidate]
    /// `remote.<名前>.mirror` が真のリモート。1 つでもあれば、消したブランチのコミットを控えの参照に結ばない
    /// （mirror のリモートへの Push は `refs/` の下を全部送るため）。
    public let mirrorRemotes: [String]

    public init(
        base: BranchCleanupBase?, baseHash: String?, baseOptions: [BranchCleanupBase],
        deletable: [BranchCleanupCandidate], skipped: [BranchCleanupCandidate], mirrorRemotes: [String] = []
    ) {
        self.base = base
        self.baseHash = baseHash
        self.baseOptions = baseOptions
        self.deletable = deletable
        self.skipped = skipped
        self.mirrorRemotes = mirrorRemotes
    }
}

public enum BranchCleanupError: Error, Equatable, Sendable {
    /// 選んだ取り込み先が見つからない。
    case baseNotFound(String)
    /// 控えが見つからない（件数の上限を超えて捨てられた、など）。
    case recordNotFound(branch: String)
    /// もう元に戻してある。
    case alreadyRestored(branch: String)
    /// 同じ名前のブランチが、もうある。
    case branchExists(branch: String)
    /// 控えたコミットがリポジトリに無い。
    case commitMissing(branch: String, hash: String)

    public var message: String {
        switch self {
        case .baseNotFound(let name): return tr("取り込み先「\(name)」が見つかりません。読み直してから選び直してください。")
        case .recordNotFound(let branch): return tr("「\(branch)」の控えが見つかりません。")
        case .alreadyRestored(let branch): return tr("「\(branch)」は、もう元に戻してあります。")
        case .branchExists(let branch): return tr("「\(branch)」という名前のブランチが、もうあります。元に戻すには、先にそのブランチの名前を変えてください。")
        case .commitMissing(let branch, let hash): return tr("「\(branch)」の先端だったコミット \(hash) が、リポジトリに見つかりません。")
        }
    }
}

/// 削除を 1 回実行した結果。1 個ずつ消し、失敗したらそこで止める。
public struct BranchCleanupDeletion: Sendable {
    public struct Deleted: Equatable, Sendable {
        public let name: String
        /// 削除する前の先端（完全なハッシュ）。
        public let hash: String
        /// 控えの名前。「元に戻す」に渡す。
        public let recordID: String

        public init(name: String, hash: String, recordID: String) {
            self.name = name
            self.hash = hash
            self.recordID = recordID
        }

        public var ref: String { "refs/heads/" + name }
    }

    /// 消さずに飛ばした理由。
    public enum SkipReason: Equatable, Sendable {
        /// 一覧を作ったあとに先端が動いた（または、ブランチがもう無い）。
        case moved
        /// 一覧を作ったあとに、取り込み先から辿れなくなった。
        case noLongerMerged
    }

    public struct Skipped: Equatable, Sendable {
        public let name: String
        public let reason: SkipReason
    }

    public struct Failure: Sendable {
        public let name: String
        public let error: Error
    }

    /// 消したブランチ（消した順）。
    public var deleted: [Deleted] = []
    /// 消さずに飛ばしたブランチ。
    public var skipped: [Skipped] = []
    /// 失敗して止まったブランチと理由。
    public var failure: Failure?
    /// 失敗のあとに残り、手を付けなかったブランチ。
    public var notAttempted: [String] = []
    /// mirror のリモート。空でなければ、消したブランチのコミットを控えの参照に結んでいない
    /// （控えの JSON にはハッシュがあるが、`git gc` がコミットを消したあとは元に戻せない）。
    public var mirrorRemotes: [String] = []
}

extension HistoryOperations {
    // MARK: - 一覧

    /// 末尾の NUL で 1 件が終わる。欄は NUL 区切り（作業ツリーのパスに改行があっても壊れない）。
    static let branchCleanupFormat = "%(refname)%00%(objectname)%00%(upstream)%00%(HEAD)%00%(committerdate:unix)"
        + "%00%(symref)%00%(worktreepath)%00"
    static let branchCleanupFieldCount = 7
    static let branchCleanupArguments = ["for-each-ref", "--format=" + branchCleanupFormat, "refs/heads", "refs/remotes"]

    struct BranchCleanupRef: Equatable {
        let ref: String
        let hash: String
        /// 上流の完全な名前。設定が無ければ空。
        let upstream: String
        let isCurrent: Bool
        let committerDate: Date
        /// 別の参照を指すだけの参照（`origin/HEAD`）なら、その指す先。
        let symref: String
        /// このブランチを使っている作業ツリー。無ければ空。
        let worktreePath: String
    }

    static func parseBranchCleanupRefs(_ data: Data) throws -> [BranchCleanupRef] {
        var fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        // 最後の 1 件のあとには、git が足した改行だけが残る。
        guard let last = fields.popLast(), last.isEmpty || last == "\n" else {
            throw LogParseError(record: String(decoding: data.suffix(200), as: UTF8.self))
        }
        guard fields.count % branchCleanupFieldCount == 0 else {
            throw LogParseError(record: String(decoding: data.prefix(200), as: UTF8.self))
        }
        var refs: [BranchCleanupRef] = []
        var index = 0
        while index < fields.count {
            var name = fields[index]
            // 2 件目からは、前の 1 件の終わりの改行が先頭に付く。
            if index > 0, name.hasPrefix("\n") { name.removeFirst() }
            guard name.hasPrefix("refs/"), let seconds = TimeInterval(fields[index + 4]) else {
                throw LogParseError(record: fields[index..<(index + branchCleanupFieldCount)].joined(separator: " "))
            }
            refs.append(BranchCleanupRef(
                ref: name, hash: fields[index + 1], upstream: fields[index + 2], isCurrent: fields[index + 3] == "*",
                committerDate: Date(timeIntervalSince1970: seconds), symref: fields[index + 5], worktreePath: fields[index + 6]
            ))
            index += branchCleanupFieldCount
        }
        return refs
    }

    /// 取り込み先を指定しないときの選び方。現在のブランチの上流、`origin/HEAD` の指す先、現在のブランチの順。
    static func defaultCleanupBase(_ refs: [BranchCleanupRef]) -> BranchCleanupBase? {
        let existing = Set(refs.map(\.ref))
        let current = refs.first { $0.isCurrent && $0.ref.hasPrefix("refs/heads/") }
        if let upstream = current?.upstream, existing.contains(upstream) { return BranchCleanupBase(ref: upstream) }
        if let head = refs.first(where: { $0.ref == "refs/remotes/origin/HEAD" }), existing.contains(head.symref) {
            return BranchCleanupBase(ref: head.symref)
        }
        return current.map { BranchCleanupBase(ref: $0.ref) }
    }

    /// 手元のブランチを、取り込み先に取り込み済みか・候補から外すか、に分ける。読むだけで、通信しない。
    ///
    /// 上流が消えたかどうかは、最後の Fetch（prune つき）の時点の情報で決まる。
    /// - Parameters:
    ///   - base: 取り込み先の完全な名前。nil なら `defaultCleanupBase` で選ぶ。
    ///   - includeGone: 上流が消えていて取り込み先から辿れないブランチを、要確認の候補として出すか。
    /// - Throws: 選んだ取り込み先が無ければ `BranchCleanupError.baseNotFound`。
    public func branchCleanupListing(base: String? = nil, includeGone: Bool = true) async throws -> BranchCleanupListing {
        let listed = try await runner.run(Self.branchCleanupArguments, in: root, readOnly: true)
        let refs = try Self.parseBranchCleanupRefs(listed.stdout)
        let existing = Set(refs.map(\.ref))
        let options = refs.filter { $0.ref.hasPrefix("refs/remotes/") && $0.symref.isEmpty }.map { BranchCleanupBase(ref: $0.ref) }
            + refs.filter { $0.ref.hasPrefix("refs/heads/") }.map { BranchCleanupBase(ref: $0.ref) }

        let chosen: BranchCleanupBase?
        if let base {
            guard existing.contains(base) else { throw BranchCleanupError.baseNotFound(BranchCleanupBase(ref: base).name) }
            chosen = BranchCleanupBase(ref: base)
        } else {
            chosen = Self.defaultCleanupBase(refs)
        }
        let mirrors = try await UndoRefs.mirrorRemotes(runner: runner, root: root)
        guard let chosen, let baseHash = refs.first(where: { $0.ref == chosen.ref })?.hash else {
            return BranchCleanupListing(
                base: nil, baseHash: nil, baseOptions: options, deletable: [], skipped: [], mirrorRemotes: mirrors
            )
        }

        let mergedResult = try await runner.run(
            ["for-each-ref", "--merged=" + baseHash, "--format=%(refname)%00", "refs/heads"], in: root, readOnly: true
        )
        let merged = Set(
            mergedResult.stdout.split(separator: 0, omittingEmptySubsequences: true)
                .map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }
        )

        var deletable: [BranchCleanupCandidate] = []
        var skipped: [BranchCleanupCandidate] = []
        for ref in refs where ref.ref.hasPrefix("refs/heads/") {
            let isGone = !ref.upstream.isEmpty && !existing.contains(ref.upstream)
            let verdict: BranchCleanupCandidate.Verdict
            if ref.isCurrent {
                verdict = .skipped(.current)
            } else if !ref.worktreePath.isEmpty {
                verdict = .skipped(.checkedOutElsewhere(path: ref.worktreePath))
            } else if ref.ref == chosen.ref {
                verdict = .skipped(.isBase)
            } else if ref.upstream == chosen.ref {
                verdict = .skipped(.tracksBase)
            } else if merged.contains(ref.ref) {
                verdict = .merged
            } else if isGone && includeGone {
                verdict = .upstreamGone
            } else {
                let counted = try await runner.run(
                    ["rev-list", "--count", "--end-of-options", baseHash + ".." + ref.hash], in: root, readOnly: true
                )
                let text = String(decoding: counted.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let ahead = Int(text) else { throw LogParseError(record: text) }
                verdict = .skipped(.notMerged(ahead: ahead))
            }
            let candidate = BranchCleanupCandidate(
                name: String(ref.ref.dropFirst("refs/heads/".count)), hash: ref.hash,
                upstream: ref.upstream.isEmpty ? nil : BranchCleanupBase(ref: ref.upstream).name,
                upstreamIsGone: isGone, lastCommitDate: ref.committerDate, verdict: verdict
            )
            if candidate.isDeletable { deletable.append(candidate) } else { skipped.append(candidate) }
        }
        // for-each-ref は名前の順に返す。その順を保ったまま、取り込み済みを先に、現在のブランチを先頭にする。
        let mergedFirst = deletable.filter { $0.verdict == .merged } + deletable.filter { $0.verdict != .merged }
        let currentFirst = skipped.filter { $0.verdict == .skipped(.current) } + skipped.filter { $0.verdict != .skipped(.current) }
        return BranchCleanupListing(
            base: chosen, baseHash: baseHash, baseOptions: options, deletable: mergedFirst, skipped: currentFirst,
            mirrorRemotes: mirrors
        )
    }

    // MARK: - 削除

    /// 選んだブランチを 1 個ずつ消す。消すのは手元のブランチだけ。順番待ち（`RepositoryQueue.write`）の中で呼ぶこと。
    ///
    /// 1 個ごとに、先端が一覧を作ったときと同じか（取り込み済みのものは、いまも取り込み先から辿れるか）を確かめ、
    /// 先端と上流の設定を控えてから消す。控えたコミットは `refs/terrapin/undo/` の参照に結び、`git gc` に消されないようにする。
    /// ただし mirror のリモートがあるリポジトリでは参照を作らない（Push で送られてしまうため）。結果の `mirrorRemotes` で分かる。
    /// git が失敗したら、そこで止める（それまでに消した分は結果に入る）。
    /// - Parameters:
    ///   - candidates: 消すブランチ（`branchCleanupListing` が返したもの）。
    ///   - base: 一覧を作ったときの取り込み先。
    public func deleteBranches(
        _ candidates: [BranchCleanupCandidate], base: BranchCleanupBase, journal: OperationJournal
    ) async -> BranchCleanupDeletion {
        var outcome = BranchCleanupDeletion()
        var record: OperationRecord?
        do {
            // 一覧を作ったあとに mirror のリモートが足されていることがあるので、消す直前に読み直す。
            outcome.mirrorRemotes = try await UndoRefs.mirrorRemotes(runner: runner, root: root)
        } catch {
            if let first = candidates.first {
                outcome.failure = BranchCleanupDeletion.Failure(name: first.name, error: error)
                outcome.notAttempted = candidates.dropFirst().map(\.name)
            }
            return outcome
        }
        let bindsRefs = outcome.mirrorRemotes.isEmpty
        for (position, candidate) in candidates.enumerated() {
            do {
                if let reason = try await cleanupSkipReason(candidate, base: base) {
                    outcome.skipped.append(BranchCleanupDeletion.Skipped(name: candidate.name, reason: reason))
                    continue
                }
                var current: OperationRecord
                if let record {
                    current = record
                } else {
                    // 日時は秒までにする（保存した JSON と同じ値になるように）。
                    current = OperationRecord(
                        id: OperationRecord.makeID(), kind: .branchDelete, detail: base.name,
                        date: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)),
                        headBefore: try await headDescription()
                    )
                }
                let index = current.changes.count
                let before = current
                for key in ["remote", "merge"] {
                    let name = "branch.\(candidate.name).\(key)"
                    if let value = try await configValue(name) { current.branchConfig[name] = value }
                }
                current.changes.append(OperationRecord.RefChange(ref: candidate.ref, before: candidate.hash, after: nil))
                let keepRef = UndoRefs.name(recordID: current.id, index: index)
                if bindsRefs {
                    // 3 つ目の引数の空文字は「まだ無いこと」の条件。同じ名前の参照があれば失敗する。
                    try await runner.run(["update-ref", keepRef, candidate.hash, ""], in: root)
                }
                do {
                    let dropped = try journal.save(current, for: root)
                    for old in dropped { try await removeUndoRefs(recordID: old.id) }
                    // `-d` は使わない。git の基準（上流に取り込み済みか）は、この窓の基準（取り込み先から辿れるか）と違う。
                    try await runner.run(["branch", "-D", "--end-of-options", candidate.name], in: root)
                } catch {
                    // 消せなかった。控えを元の形に戻す（消していないブランチの控えを残さない）。
                    if bindsRefs { try await runner.run(["update-ref", "-d", keepRef, candidate.hash], in: root) }
                    if before.changes.isEmpty {
                        try journal.remove(id: before.id, for: root)
                    } else {
                        try journal.save(before, for: root)
                    }
                    throw error
                }
                record = current
                outcome.deleted.append(BranchCleanupDeletion.Deleted(name: candidate.name, hash: candidate.hash, recordID: current.id))
            } catch {
                outcome.failure = BranchCleanupDeletion.Failure(name: candidate.name, error: error)
                outcome.notAttempted = candidates[(position + 1)...].map(\.name)
                break
            }
        }
        return outcome
    }

    /// いま消してはいけない理由。消してよければ nil。
    private func cleanupSkipReason(
        _ candidate: BranchCleanupCandidate, base: BranchCleanupBase
    ) async throws -> BranchCleanupDeletion.SkipReason? {
        guard try await verifiedHash(candidate.ref) == candidate.hash else { return .moved }
        guard candidate.verdict == .merged else { return nil }
        guard let baseHash = try await verifiedHash(base.ref) else { throw BranchCleanupError.baseNotFound(base.name) }
        do {
            try await runner.run(["merge-base", "--is-ancestor", candidate.hash, baseHash], in: root, readOnly: true)
            return nil
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `--is-ancestor` は「祖先ではない」ときだけ終了コード 1 を返す。
            return .noLongerMerged
        }
    }

    /// 参照が指すハッシュ。参照が無ければ nil。
    private func verifiedHash(_ ref: String) async throws -> String? {
        do {
            let result = try await runner.run(["rev-parse", "--verify", "-q", "--end-of-options", ref], in: root, readOnly: true)
            return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `--verify -q` は、名前が解決できないときだけ何も言わずに終了コード 1 を返す。
            return nil
        }
    }

    /// リポジトリの設定の値。設定が無ければ nil。
    private func configValue(_ name: String) async throws -> String? {
        do {
            let result = try await runner.run(["config", "--local", "--null", "--get", name], in: root, readOnly: true)
            return result.stdout.split(separator: 0, omittingEmptySubsequences: false).first
                .map { String(decoding: $0, as: UTF8.self) }
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // 設定が無いとき、git config --get は終了コード 1 で何も出さない。
            return nil
        }
    }

    /// HEAD のいまの場所。ブランチの名前か、切り離された HEAD のハッシュ。
    private func headDescription() async throws -> String {
        do {
            let result = try await runner.run(["symbolic-ref", "-q", "--short", "HEAD"], in: root, readOnly: true)
            return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `-q` つきの symbolic-ref は、HEAD がブランチを指していないときだけ終了コード 1 を返す。
            return try await resolveCommit("HEAD")
        }
    }

    // MARK: - 元に戻す

    /// 控え `recordID` に結んである参照を全部消す。控えを捨てるときに呼ぶ。
    public func removeUndoRefs(recordID: String) async throws {
        let listed = try await runner.run(
            ["for-each-ref", "--format=%(refname)%00", UndoRefs.prefix + recordID + "/"], in: root, readOnly: true
        )
        for item in listed.stdout.split(separator: 0, omittingEmptySubsequences: true) {
            let name = String(decoding: item, as: UTF8.self).trimmingCharacters(in: .newlines)
            guard !name.isEmpty else { continue }
            try await runner.run(["update-ref", "-d", name], in: root)
        }
    }

    /// 消したブランチを、同じ名前・同じコミットで作り直し、上流の設定も戻す。順番待ちの中で呼ぶこと。
    ///
    /// - Parameter branch: ブランチの短い名前（控えたときの文字のまま）。
    /// - Throws: 控えが無い・もう戻してある・同じ名前のブランチがある・コミットが無いときは `BranchCleanupError`。
    public func restoreDeletedBranch(_ branch: String, recordID: String, journal: OperationJournal) async throws {
        let ref = "refs/heads/" + branch
        guard var record = try journal.record(id: recordID, for: root),
              let index = record.changes.firstIndex(where: { $0.ref == ref }), let hash = record.changes[index].before
        else { throw BranchCleanupError.recordNotFound(branch: branch) }
        guard record.changes[index].undoneAt == nil else { throw BranchCleanupError.alreadyRestored(branch: branch) }
        guard try await verifiedHash(ref) == nil else { throw BranchCleanupError.branchExists(branch: branch) }
        do {
            try await runner.run(["cat-file", "-e", hash + "^{commit}"], in: root, readOnly: true)
        } catch let error as GitError where error.kind != .launchFailed {
            throw BranchCleanupError.commitMissing(branch: branch, hash: hash)
        }
        // 始点がハッシュなので上流は付かないが、利用者の設定（branch.autoSetupMerge）に左右されないよう明示する。
        try await runner.run(["branch", "--no-track", "--end-of-options", branch, hash], in: root)
        for key in ["remote", "merge"] {
            let name = "branch.\(branch).\(key)"
            if let value = record.branchConfig[name] {
                try await runner.run(["config", "--local", name, value], in: root)
            }
        }
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        record.changes[index].undoneAt = now
        if record.changes.allSatisfy({ $0.undoneAt != nil }) { record.undoneAt = now }
        try journal.save(record, for: root)
        // ブランチが戻ったので、コミットを結んでおく参照は要らない（mirror のリモートがあって結ばなかったときは、初めから無い）。
        let keepRef = UndoRefs.name(recordID: recordID, index: index)
        if try await verifiedHash(keepRef) != nil {
            try await runner.run(["update-ref", "-d", keepRef], in: root)
        }
    }
}

/// 掃除の窓の部品に付ける識別子。
public enum BranchCleanupIdentifier {
    /// 識別子の長さの上限（UTF-16 の単位。画面操作のテストの道具は、これより長い文字列での照会を受け付けない）。
    public static let limit = 128

    /// `prefix` とブランチの名前をつないだ識別子。長すぎる名前は途中で切り、名前のハッシュを付けて重ならないようにする。
    public static func make(_ prefix: String, _ name: String) -> String {
        let full = prefix + name
        guard full.utf16.count > limit else { return full }
        let suffix = "-" + String(OperationJournal.fileName(for: name).dropLast(".json".count))
        var kept = ""
        for character in name {
            guard (prefix + kept + String(character) + suffix).utf16.count <= limit else { break }
            kept.append(character)
        }
        return prefix + kept + suffix
    }
}
