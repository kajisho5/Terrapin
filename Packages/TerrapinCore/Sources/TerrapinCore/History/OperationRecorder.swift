import Foundation

/// 控える操作の種類と、控えるもの（Issue #89）。
public struct RecordedOperation: Equatable, Sendable {
    /// 操作の前に、参照の位置のほかに控えるもの。
    enum Capture: Equatable, Sendable {
        /// 参照の位置だけ。
        case refsOnly
        /// 索引のツリー（`git write-tree`）。作業フォルダは読まないので軽い。
        case indexTree
        /// 索引と作業フォルダの変更（`git stash create`）。作業フォルダを読むので、`git status` と同じくらいかかる。
        case worktree
        /// 破棄する Stash のコミットと説明。
        case stash(index: Int)
        /// 消すブランチの先端と上流の設定。
        case branch(name: String)
    }

    public let kind: OperationRecord.Kind
    public let detail: String
    let capture: Capture

    /// Commit。`amend` なら直前のコミットの作り直し。
    public static func commit(amend: Bool) -> RecordedOperation {
        RecordedOperation(kind: amend ? .amend : .commit, detail: "", capture: .refsOnly)
    }

    /// Reset。Soft は参照だけ、Mixed と Keep は索引、Hard は索引と作業フォルダの変更を控える。
    public static func reset(_ mode: HistoryOperations.ResetMode) -> RecordedOperation {
        switch mode {
        case .soft: return RecordedOperation(kind: .reset, detail: ResetDetail.soft, capture: .refsOnly)
        case .mixed: return RecordedOperation(kind: .reset, detail: ResetDetail.mixed, capture: .indexTree)
        case .keep: return RecordedOperation(kind: .reset, detail: ResetDetail.keep, capture: .indexTree)
        case .hard: return RecordedOperation(kind: .reset, detail: ResetDetail.hard, capture: .worktree)
        }
    }

    /// Merge。`ref` は取り込んだ相手の名前。
    public static func merge(ref: String) -> RecordedOperation {
        RecordedOperation(kind: .merge, detail: ref, capture: .refsOnly)
    }

    /// Rebase。`upstream` は載せ替え先の名前。
    public static func rebase(upstream: String) -> RecordedOperation {
        RecordedOperation(kind: .rebase, detail: upstream, capture: .refsOnly)
    }

    /// 手元のブランチ 1 つの削除。`name` は短い名前。
    public static func branchDelete(name: String) -> RecordedOperation {
        RecordedOperation(kind: .branchDelete, detail: "", capture: .branch(name: name))
    }

    /// Stash の破棄（Drop）。
    public static func stashDrop(index: Int) -> RecordedOperation {
        RecordedOperation(kind: .stashDrop, detail: "", capture: .stash(index: index))
    }

    /// Push（タグの Push も含む）。取り消せない操作として控える。
    public static let push = RecordedOperation(kind: .push, detail: "", capture: .refsOnly)

    /// リモートのブランチやタグの削除。取り消せない操作として控える。`name` は消したものの名前。
    public static func remoteDelete(name: String) -> RecordedOperation {
        RecordedOperation(kind: .remoteDelete, detail: name, capture: .refsOnly)
    }

    /// 控えの `detail` に書く、Reset のモードの名前。
    enum ResetDetail {
        static let soft = "soft"
        static let mixed = "mixed"
        static let hard = "hard"
        static let keep = "keep"
    }
}

extension OperationRecord {
    /// Reset の控えなら、そのモード。
    public var resetMode: HistoryOperations.ResetMode? {
        guard kind == .reset else { return nil }
        switch detail {
        case RecordedOperation.ResetDetail.soft: return .soft
        case RecordedOperation.ResetDetail.mixed: return .mixed
        case RecordedOperation.ResetDetail.hard: return .hard
        case RecordedOperation.ResetDetail.keep: return .keep
        default: return nil
        }
    }
}

/// 参照の位置の写し（手元のブランチ、Stash の先頭、HEAD）。
struct RefSnapshot: Equatable, Sendable {
    /// 参照の完全な名前 → 完全なハッシュ。`refs/heads/` の下と `refs/stash`。
    var refs: [String: String] = [:]
    /// HEAD が指すブランチの完全な名前。切り離されていれば nil。
    var headRef: String?
    /// HEAD のコミット。まだコミットの無いブランチでは nil。
    var headCommit: String?

    /// 控えに書く HEAD の場所。ブランチの短い名前か、切り離された HEAD のハッシュ。
    var headDescription: String {
        if let headRef { return String(headRef.dropFirst("refs/heads/".count)) }
        return headCommit ?? ""
    }
}

extension HistoryOperations {
    static let refSnapshotArguments = [
        "for-each-ref", "--format=%(refname)%00%(objectname)%00%(HEAD)%00", "refs/heads", "refs/stash",
    ]

    /// `refSnapshotArguments` の出力を読む。1 件は「名前 NUL ハッシュ NUL 印 NUL」で、2 件目からは先頭に改行が付く。
    static func parseRefSnapshot(_ data: Data) throws -> (refs: [String: String], current: String?) {
        var fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        guard let last = fields.popLast(), last.isEmpty || last == "\n", fields.count % 3 == 0 else {
            throw LogParseError(record: String(decoding: data.prefix(200), as: UTF8.self))
        }
        var refs: [String: String] = [:]
        var current: String?
        var index = 0
        while index < fields.count {
            var name = fields[index]
            if index > 0, name.hasPrefix("\n") { name.removeFirst() }
            guard name.hasPrefix("refs/"), !fields[index + 1].isEmpty else {
                throw LogParseError(record: fields[index..<(index + 3)].joined(separator: " "))
            }
            refs[name] = fields[index + 1]
            if fields[index + 2] == "*" { current = name }
            index += 3
        }
        return (refs, current)
    }

    /// 手元のブランチ・Stash の先頭・HEAD の、いまの位置。ふつうは git を 1 回動かすだけで済む
    /// （HEAD が切り離されているか、まだコミットの無いブランチにいるときだけ、もう 1〜2 回）。
    func refSnapshot() async throws -> RefSnapshot {
        let listed = try await runner.run(Self.refSnapshotArguments, in: root, readOnly: true)
        let parsed = try Self.parseRefSnapshot(listed.stdout)
        var snapshot = RefSnapshot(refs: parsed.refs)
        if let current = parsed.current {
            snapshot.headRef = current
            snapshot.headCommit = parsed.refs[current]
            return snapshot
        }
        do {
            // まだコミットの無いブランチは一覧に出ないので、HEAD がどこを指しているかを別に読む。
            let symbolic = try await runner.run(["symbolic-ref", "-q", "HEAD"], in: root, readOnly: true)
            let name = String(decoding: symbolic.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
            snapshot.headRef = name.hasPrefix("refs/heads/") ? name : nil
            snapshot.headCommit = parsed.refs[name]
            if snapshot.headRef != nil { return snapshot }
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `-q` つきの symbolic-ref は、HEAD がブランチを指していないときだけ終了コード 1 を返す。
        }
        snapshot.headCommit = try await verifiedHash("HEAD")
        return snapshot
    }
}

/// 操作の前後で参照の位置を読み、控えを作る（Issue #89）。順番待ち（`RepositoryQueue.write`）の中で使うこと。
///
/// 控えを取るのに失敗しても、もとの操作は止めない。失敗は `onProblem` で知らせ（呼び出し側がログに残す）、
/// 取り消せない控えとして書く（Undo の窓が「控えが無いので取り消せません」と出せるように）。
public struct OperationRecorder: Sendable {
    public let history: HistoryOperations
    public let journal: OperationJournal
    /// 控えを取れなかったときに呼ぶ。引数は開発者向けの説明。
    let onProblem: @Sendable (String) -> Void

    public init(
        root: String, runner: GitRunner, journal: OperationJournal, onProblem: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.history = HistoryOperations(root: root, runner: runner)
        self.journal = journal
        self.onProblem = onProblem
    }

    private var root: String { history.root }
    private var runner: GitRunner { history.runner }

    /// 操作の前に控えたもの。
    private struct Captured {
        let id: String
        var before: RefSnapshot
        var snapshot: String?
        var indexTree: String?
        var stash: (commit: String, message: String)?
        var branch: (ref: String, hash: String)?
        var branchConfig: [String: String] = [:]
        var problem: OperationRecord.Problem?
        /// 控えのコミットを結んだ参照。
        var boundRefs: [String] = []
    }

    /// 途中で止まりうる操作（Merge・Rebase）を実行し、最後まで終わったときだけ控えを書く。
    @discardableResult
    public func record(
        _ operation: RecordedOperation, _ body: @Sendable () async throws -> HistoryResult
    ) async throws -> HistoryResult {
        try await record(operation, isComplete: { $0 == .completed }, body)
    }

    /// 操作を実行し、終わったら控えを書く。操作が失敗したら控えを残さない。
    /// - Parameter isComplete: 結果を見て、操作が最後まで終わったかを答える。false なら控えを残さない。
    @discardableResult
    public func record<T: Sendable>(
        _ operation: RecordedOperation, isComplete: @Sendable (T) -> Bool = { _ in true },
        _ body: @Sendable () async throws -> T
    ) async throws -> T {
        var captured: Captured?
        if !operation.kind.changesRemote {
            captured = await capture(operation)
        }
        let result: T
        do {
            result = try await body()
        } catch {
            await discard(captured)
            throw error
        }
        guard isComplete(result) else {
            await discard(captured)
            return result
        }
        do {
            try await finish(operation, captured)
        } catch {
            onProblem("cannot save the record of \(operation.kind.rawValue): \(Self.describe(error))")
        }
        return result
    }

    // MARK: - 操作の前

    /// 操作の前の状態を控える。読めなかったものがあれば、理由を知らせて、取り消せない控えにする。
    private func capture(_ operation: RecordedOperation) async -> Captured {
        var captured = Captured(id: OperationRecord.makeID(), before: RefSnapshot())
        do {
            captured.before = try await history.refSnapshot()
            // 途中の操作（競合の解決など）を終わらせるコミットや Reset は、前の位置に戻しても元どおりにならない。
            // 目印のファイルを見るだけで、git は動かさない（操作を遅くしないため）。
            if [.commit, .amend, .reset].contains(operation.kind), RepositoryState.detect(root: root) != .normal {
                captured.problem = .wasInProgress
            }
            try await captureExtras(operation.capture, into: &captured)
        } catch {
            onProblem("cannot capture the state before \(operation.kind.rawValue): \(Self.describe(error))")
            captured.problem = .captureFailed
        }
        return captured
    }

    private func captureExtras(_ capture: RecordedOperation.Capture, into captured: inout Captured) async throws {
        var objects: [(slot: String, hash: String)] = []
        switch capture {
        case .refsOnly:
            return
        case .indexTree:
            let written = try await runner.run(["write-tree"], in: root)
            let tree = Self.trimmed(written.stdout)
            guard !tree.isEmpty else { throw LogParseError(record: "write-tree") }
            captured.indexTree = tree
            objects.append(("index", tree))
        case .worktree:
            // 変更が無ければ、何も返さない。未追跡のファイルは含めない（Reset は未追跡のファイルを消さない）。
            let created = try await runner.run(["stash", "create"], in: root)
            let commit = Self.trimmed(created.stdout)
            if !commit.isEmpty {
                captured.snapshot = commit
                objects.append(("snapshot", commit))
            }
        case .stash(let index):
            guard index >= 0 else { throw LogParseError(record: "stash@{\(index)}") }
            let selector = "stash@{\(index)}"
            let shown = try await runner.run(["log", "-g", "-1", "--format=%H%x00%gs%x00", selector, "--"], in: root, readOnly: true)
            let fields = shown.stdout.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count >= 2, !fields[0].isEmpty else { throw LogParseError(record: selector) }
            captured.stash = (fields[0], fields[1])
            objects.append(("stash", fields[0]))
        case .branch(let name):
            let ref = "refs/heads/" + name
            // 名前を引数で渡すと、macOS の git が文字を NFC に直す。一覧の文字のまま比べられるよう、一覧から探す。
            let found = captured.before.refs.first { $0.key == ref }
                ?? captured.before.refs.first { $0.key.precomposedStringWithCanonicalMapping == ref.precomposedStringWithCanonicalMapping }
            guard let found else { throw BranchCleanupError.recordNotFound(branch: name) }
            captured.branch = (found.key, found.value)
            let short = String(found.key.dropFirst("refs/heads/".count))
            for key in ["remote", "merge"] {
                let setting = "branch.\(short).\(key)"
                if let value = try await history.configValue(setting) { captured.branchConfig[setting] = value }
            }
            objects.append(("0", found.value))
        }
        // mirror のリモートがあるリポジトリでは、控えのコミットを参照に結ばない（Push で送られてしまうため）。
        guard try await UndoRefs.mirrorRemotes(runner: runner, root: root).isEmpty else { return }
        for object in objects {
            let name = UndoRefs.name(recordID: captured.id, slot: object.slot)
            try await runner.run(["update-ref", name, object.hash, ""], in: root)
            captured.boundRefs.append(name)
        }
    }

    /// 操作が失敗した・終わらなかったので、控えのために結んだ参照を消す。
    private func discard(_ captured: Captured?) async {
        guard let captured, !captured.boundRefs.isEmpty else { return }
        do {
            try await history.removeUndoRefs(recordID: captured.id)
        } catch {
            onProblem("cannot remove the refs of an unused record: \(Self.describe(error))")
        }
    }

    // MARK: - 操作のあと

    private func finish(_ operation: RecordedOperation, _ captured: Captured?) async throws {
        // 日時は秒までにする（保存した JSON と同じ値になるように）。
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        guard let captured else {
            // 取り消せない操作（Push など）。「直前の操作」を示すためだけに書く。
            let record = OperationRecord(
                id: OperationRecord.makeID(), kind: operation.kind, detail: operation.detail, date: now, headBefore: ""
            )
            try await save(record)
            return
        }
        var record = OperationRecord(
            id: captured.id, kind: operation.kind, detail: operation.detail, date: now,
            headBefore: captured.before.headDescription, snapshot: captured.snapshot, branchConfig: captured.branchConfig,
            headCommitBefore: captured.before.headCommit, indexTree: captured.indexTree, problem: captured.problem
        )
        let after: RefSnapshot
        do {
            after = try await history.refSnapshot()
        } catch {
            onProblem("cannot read the state after \(operation.kind.rawValue): \(Self.describe(error))")
            record.problem = record.problem ?? .captureFailed
            try await save(record)
            return
        }
        record.headAfter = after.headDescription
        record.headCommitAfter = after.headCommit
        if captured.problem != .captureFailed {
            record.changes = Self.changes(from: captured.before, to: after, branch: captured.branch?.ref)
            if let stash = captured.stash {
                record.stash = OperationRecord.DroppedStash(
                    commit: stash.commit, message: stash.message, topAfter: after.refs["refs/stash"]
                )
            }
        }
        // 何も動かさなかった操作（「すでに最新」の Merge など）は控えない。前の控えが「直前の操作」のままでよい。
        let changedSomething = !record.changes.isEmpty || record.headCommitBefore != record.headCommitAfter
            || record.headBefore != record.headAfter || record.stash != nil || operation.kind == .reset
        guard changedSomething || record.problem != nil else {
            await discard(captured)
            return
        }
        try await save(record)
    }

    /// 参照ごとの前とあと。名前の順。消したブランチ（`branch`）は先頭にして、控えの参照の番号（0）と合わせる。
    static func changes(from before: RefSnapshot, to after: RefSnapshot, branch: String?) -> [OperationRecord.RefChange] {
        var changes: [OperationRecord.RefChange] = []
        for name in Set(before.refs.keys).union(after.refs.keys).sorted() where name != "refs/stash" {
            guard before.refs[name] != after.refs[name] else { continue }
            changes.append(OperationRecord.RefChange(ref: name, before: before.refs[name], after: after.refs[name]))
        }
        if let branch, let index = changes.firstIndex(where: { $0.ref == branch }), index != 0 {
            changes.insert(changes.remove(at: index), at: 0)
        }
        return changes
    }

    /// 控えを書く。件数の上限で捨てた控えと、もう「直前」ではなくなった控えの参照を消す。
    private func save(_ record: OperationRecord) async throws {
        let previous = try journal.records(for: root).first { $0.id != record.id }
        let dropped = try journal.save(record, for: root)
        for old in dropped { try await history.removeUndoRefs(recordID: old.id) }
        // 取り消せるのは直前の 1 件だけなので、前の控えのために結んだコミットは、もう要らない。
        // ブランチの削除の控えは、Clean Up Branches の窓の「元に戻す」が使うので残す。
        if let previous, previous.kind != .branchDelete {
            try await history.removeUndoRefs(recordID: previous.id)
        }
    }

    private static func trimmed(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func describe(_ error: Error) -> String {
        if let git = error as? GitError {
            return "git \(git.arguments.joined(separator: " ")) exited with \(git.exitCode): \(git.stderr)"
        }
        if let journal = error as? OperationJournalError { return journal.message }
        return String(describing: error)
    }
}
