import Foundation

/// 直前の操作を取り消すと何が起きるか（Issue #89）。控えと、いまのリポジトリの状態から作る。読むだけで、何も変えない。
public struct UndoPlan: Equatable, Sendable {
    /// 取り消せない理由。
    public enum Blocker: Equatable, Sendable {
        /// このリポジトリには、Terrapin で行った操作の控えが無い。
        case noRecord
        /// 直前の操作は、もう取り消してある。
        case alreadyUndone
        /// 相手のリポジトリを変えた操作（Push、リモートの削除）。
        case changesRemote(OperationRecord.Kind)
        /// 操作の前の状態を控えられなかった。
        case captureFailed
        /// 途中の操作（競合の解決など）を終わらせる操作だった。
        case wasInProgress
        /// いま、途中の操作がある。
        case inProgress(RepositoryState)
        /// HEAD が、操作のあとと別の場所にある（別のブランチに切り替えた、など）。
        case headMoved(expected: String, actual: String)
        /// 参照が、操作のあとの位置から動いている。`ref` は完全な名前。
        case moved(ref: String, expected: String?, actual: String?)
        /// 戻すのに要るコミットが、リポジトリに無い（git の掃除で消えた）。
        case objectMissing(String)
        /// 消したブランチと同じ名前のブランチが、もうある。
        case branchExists(String)
        /// 動かすブランチが、別の作業ツリーで使われている。
        case checkedOutElsewhere(ref: String, path: String)
        /// 破棄した Stash が、もう一覧にある。
        case stashAlreadyListed
    }

    /// 取り消しが作業フォルダと索引に何をするか。
    public enum Effect: Equatable, Sendable {
        /// 作業フォルダも索引も変えない（ブランチの削除、Stash の破棄）。
        case none
        /// 先端だけを戻す。変更は索引に残る（Commit、Amend、Reset の Soft）。
        case keepsIndex
        /// 先端を戻し、索引を操作の前の内容にする。作業フォルダは変えない（Reset の Mixed）。
        case restoresIndex
        /// 先端を戻し、戻す先と違うファイルだけを書き換える。いまの変更は残す（Reset の Keep）。
        case keepsLocalChanges(target: String)
        /// 作業フォルダと索引を、戻す先の内容に合わせる（Reset の Hard、Merge、Rebase）。
        case resetsWorktree(target: String)
    }

    /// 戻る参照 1 つ。
    public struct RefRow: Equatable, Sendable {
        /// 完全な名前（`refs/heads/main`）。切り離された HEAD は `HEAD`、Stash の一覧は `refs/stash`。
        public let ref: String
        /// HEAD が指しているか。
        public let isHead: Bool
        /// いまの位置。無ければ nil（消したブランチ）。
        public let current: String?
        /// 戻る先。nil は「無かった」（最初のコミットの取り消し）。
        public let target: String?
        /// 戻る先のコミットの件名。
        public let targetSubject: String?
        /// 取り消すと、この参照に戻るコミットの数。
        public let returning: Int
        /// 取り消すと、この参照から外れるコミットの数（コミットそのものは Reflog に残る）。
        public let leaving: Int

        public init(
            ref: String, isHead: Bool, current: String?, target: String?, targetSubject: String? = nil,
            returning: Int = 0, leaving: Int = 0
        ) {
            self.ref = ref
            self.isHead = isHead
            self.current = current
            self.target = target
            self.targetSubject = targetSubject
            self.returning = returning
            self.leaving = leaving
        }

        /// 画面に出す短い名前（`main`、`HEAD`、`stash`）。
        public var shortName: String {
            if ref.hasPrefix("refs/heads/") { return String(ref.dropFirst("refs/heads/".count)) }
            return ref == "refs/stash" ? "stash" : ref
        }
    }

    /// 直前の操作の控え。無ければ nil。
    public let record: OperationRecord?
    public let blocker: Blocker?
    /// 操作が HEAD を動かした先のコミットの件名（「何をしたか」の 1 行に使う）。
    public let afterSubject: String?
    public let rows: [RefRow]
    public let effect: Effect
    /// 操作の前に控えてあり、取り消すと戻るファイル（Reset の Hard は変更していたファイル、Mixed と Keep は索引に載せていたファイル）。
    public let savedFiles: [String]
    /// 取り消しの邪魔になる、いまのコミットしていない変更。空でなければ、先に Stash に退避しないと取り消せない。
    public let dirtyFiles: [String]
    /// 退避に未追跡のファイルも含めるか（戻すファイルと同じ場所に、未追跡のファイルがある）。
    public let stashIncludesUntracked: Bool
    /// 取り消すコミットが、もう上流にある（送信済み）。
    public let isPushed: Bool
    /// mirror のリモート。
    public let mirrorRemotes: [String]
    /// リポジトリに残っている控えの参照（`refs/terrapin/undo/` の下）の数。
    public let undoRefCount: Int

    public init(
        record: OperationRecord?, blocker: Blocker?, afterSubject: String? = nil, rows: [RefRow] = [], effect: Effect = .none,
        savedFiles: [String] = [], dirtyFiles: [String] = [], stashIncludesUntracked: Bool = false, isPushed: Bool = false,
        mirrorRemotes: [String] = [], undoRefCount: Int = 0
    ) {
        self.record = record
        self.blocker = blocker
        self.afterSubject = afterSubject
        self.rows = rows
        self.effect = effect
        self.savedFiles = savedFiles
        self.dirtyFiles = dirtyFiles
        self.stashIncludesUntracked = stashIncludesUntracked
        self.isPushed = isPushed
        self.mirrorRemotes = mirrorRemotes
        self.undoRefCount = undoRefCount
    }

    public var canUndo: Bool { record != nil && blocker == nil }
    /// 先に Stash に退避しないと取り消せないか。
    public var needsStash: Bool { !dirtyFiles.isEmpty }
    /// mirror のリモートがあり、控えの参照が残っている（このままでは Terrapin の Push が止まる）。
    public var hasLeftoverUndoRefs: Bool { !mirrorRemotes.isEmpty && undoRefCount > 0 }
}

public enum UndoError: Error, Equatable, Sendable {
    /// 取り消せない。
    case blocked(UndoPlan.Blocker)
    /// 窓に出したあとで、直前の操作が替わった。
    case planChanged
    /// いまの変更を先に退避しないと取り消せないのに、退避が選ばれていない。
    case stashRequired
    /// 退避しようとしたが、Stash が増えなかった。
    case stashFailed
    /// 先端は戻したが、操作の前に控えた変更を戻せなかった。`snapshot` は控えのコミット。
    case savedChangesNotRestored(snapshot: String, underlying: GitError)

    public var message: String {
        switch self {
        case .blocked(let blocker): return UndoText.reason(blocker)
        case .planChanged: return tr("窓を開いたあとに、直前の操作が替わりました。いまの内容を確かめてから、やり直してください。")
        case .stashRequired: return tr("いまの変更を先に Stash に退避しないと、取り消せません。")
        case .stashFailed: return tr("いまの変更を Stash に退避できなかったので、取り消していません。")
        case .savedChangesNotRestored(let snapshot, let underlying):
            return tr("ブランチの先端は戻しましたが、操作の前に控えた変更を戻せませんでした。控えは残してあります。ターミナルで git stash apply \(snapshot) を実行すると戻せます。")
                + "\n" + underlying.stderr
        }
    }
}

/// 取り消した結果。
public struct UndoOutcome: Equatable, Sendable {
    public let record: OperationRecord
    /// 取り消す前に、いまの変更を Stash に退避したか。
    public let stashedChanges: Bool

    public init(record: OperationRecord, stashedChanges: Bool) {
        self.record = record
        self.stashedChanges = stashedChanges
    }
}

/// 取り消せない理由の文。
public enum UndoText {
    public static func reason(_ blocker: UndoPlan.Blocker) -> String {
        switch blocker {
        case .noRecord:
            return tr("このリポジトリには、Terrapin で行った操作の控えがありません。取り消せるのは、Terrapin の画面で行った直前の操作だけです。")
        case .alreadyUndone:
            return tr("直前の操作は、もう取り消してあります。取り消しの取り消し（やり直し）はできません。")
        case .changesRemote(.push):
            return tr("直前の操作は Push です。相手のリポジトリを変えたあとなので、取り消せません。手元だけを戻しても、元どおりにはなりません。")
        case .changesRemote:
            return tr("直前の操作は、リモートのブランチやタグの削除です。相手のリポジトリを変えたあとなので、取り消せません。")
        case .captureFailed:
            return tr("この操作は、行う前の状態を控えられなかったので、取り消せません（控えが無いので取り消せません）。")
        case .wasInProgress:
            return tr("この操作は、途中だった操作（Merge や Rebase の競合の解決など）の続きでした。行う前の位置に戻しても元どおりにならないので、取り消せません。")
        case .inProgress:
            return tr("途中の操作（Merge・Rebase・Cherry-pick など）があります。先に、続行するか中止（Abort）してください。")
        case .headMoved(let expected, let actual):
            return tr("この操作のあとに、別の場所へ切り替えています（操作のあと: \(expected)、いま: \(actual)）。同じ場所に戻ってから、やり直してください。")
        case .moved(let ref, _, _):
            return tr("この操作のあとに別の変更がありました（\(ref) が動いています）。Terrapin の外でのコミットや、別の操作のあとでは取り消せません。")
        case .objectMissing(let hash):
            return tr("戻すのに要るコミット \(hash) が、リポジトリに見つかりません。git の掃除で消えた可能性があります。")
        case .branchExists(let name):
            return tr("「\(name)」という名前のブランチが、もうあります。元に戻すには、先にそのブランチの名前を変えてください。")
        case .checkedOutElsewhere(let ref, let path):
            return tr("\(ref) は、別の作業ツリー（\(path)）で使われているので、動かせません。")
        case .stashAlreadyListed:
            return tr("破棄した Stash は、もう一覧にあります。")
        }
    }
}

extension HistoryOperations {
    // MARK: - 計画

    /// 直前の操作を取り消す計画を作る。読むだけで、通信しない。
    public func undoPlan(journal: OperationJournal) async throws -> UndoPlan {
        let mirrors = try await UndoRefs.mirrorRemotes(runner: runner, root: root)
        let undoRefs = try await UndoRefs.existing(runner: runner, root: root).count
        func blocked(_ record: OperationRecord?, _ blocker: UndoPlan.Blocker, rows: [UndoPlan.RefRow] = []) -> UndoPlan {
            UndoPlan(record: record, blocker: blocker, rows: rows, mirrorRemotes: mirrors, undoRefCount: undoRefs)
        }
        guard let record = try journal.records(for: root).first else { return blocked(nil, .noRecord) }
        if record.kind.changesRemote { return blocked(record, .changesRemote(record.kind)) }
        if record.undoneAt != nil { return blocked(record, .alreadyUndone) }
        if let problem = record.problem {
            return blocked(record, problem == .wasInProgress ? .wasInProgress : .captureFailed)
        }
        let now = try await refSnapshot()
        let state = try await state()

        switch record.kind {
        case .branchDelete:
            return try await branchDeletePlan(record, now: now, mirrors: mirrors, undoRefs: undoRefs)
        case .stashDrop:
            return try await stashDropPlan(record, now: now, mirrors: mirrors, undoRefs: undoRefs)
        case .commit, .amend, .reset, .merge, .rebase:
            break
        case .push, .remoteDelete:
            return blocked(record, .changesRemote(record.kind))
        }

        // ここから下は、HEAD を動かした操作。
        guard let headAfter = record.headAfter, let headCommitAfter = record.headCommitAfter else {
            return blocked(record, .captureFailed)
        }
        // 操作の前後で、同じブランチにいたこと（切り離された HEAD なら、前後とも切り離されていたこと）。
        let stayedDetached = record.headBefore == record.headCommitBefore && headAfter == headCommitAfter
        guard record.headBefore == headAfter || stayedDetached else { return blocked(record, .captureFailed) }
        let effect = Self.undoEffect(record)
        var rows: [UndoPlan.RefRow] = []
        let headRefName = now.headRef ?? "HEAD"
        // 現在のブランチ（か、切り離された HEAD）の行を先頭にする。
        rows.append(UndoPlan.RefRow(ref: headRefName, isHead: true, current: now.headCommit, target: record.headCommitBefore))
        for change in record.changes where change.ref != headRefName {
            rows.append(UndoPlan.RefRow(ref: change.ref, isHead: false, current: now.refs[change.ref], target: change.before))
        }
        if state != .normal { return blocked(record, .inProgress(state), rows: rows) }
        guard now.headDescription == headAfter else {
            return blocked(record, .headMoved(expected: headAfter, actual: now.headDescription), rows: rows)
        }
        guard now.headCommit == headCommitAfter else {
            return blocked(record, .moved(ref: headRefName, expected: headCommitAfter, actual: now.headCommit), rows: rows)
        }
        for change in record.changes where now.refs[change.ref] != change.after {
            return blocked(record, .moved(ref: change.ref, expected: change.after, actual: now.refs[change.ref]), rows: rows)
        }
        // 戻す先は、最初のコミットの取り消し（Commit）のときだけ「無かった」でよい。
        if record.headCommitBefore == nil, record.kind != .commit || now.headRef == nil {
            return blocked(record, .captureFailed, rows: rows)
        }
        if (effect == .restoresIndex || record.resetMode == .keep), record.indexTree == nil {
            return blocked(record, .captureFailed, rows: rows)
        }
        // 戻すのに要るもの（戻す先のコミット、控えた変更、索引のツリー）が、リポジトリに残っているか。
        var needed = (record.changes.compactMap(\.before) + [record.headCommitBefore, record.snapshot].compactMap { $0 })
            .map { (hash: $0, type: "commit") }
        if let tree = record.indexTree { needed.append((hash: tree, type: "tree")) }
        for object in needed {
            guard try await objectExists(object.hash + "^{" + object.type + "}") else {
                return blocked(record, .objectMissing(object.hash), rows: rows)
            }
        }
        // ほかのブランチ（Rebase の --update-refs が動かしたもの）は、別の作業ツリーで使われていたら動かさない。
        let others = rows.filter { !$0.isHead }
        if !others.isEmpty {
            let worktrees = try await worktreePaths()
            for row in others {
                if let path = worktrees[row.ref] { return blocked(record, .checkedOutElsewhere(ref: row.ref, path: path), rows: rows) }
            }
        }

        var detailed: [UndoPlan.RefRow] = []
        for row in rows { detailed.append(try await describe(row)) }
        let afterSubject = try await subject(of: headCommitAfter)

        var savedFiles: [String] = []
        if let before = record.headCommitBefore {
            if let snapshot = record.snapshot {
                // 作業フォルダの変更と、索引にだけ載せていた変更の両方。
                savedFiles = try await changedPaths(before, snapshot).union(try await changedPaths(before, snapshot + "^2")).sorted()
            } else if let tree = record.indexTree {
                savedFiles = try await changedPaths(before, tree).sorted()
            }
        }

        var dirty: [String] = []
        var includesUntracked = false
        switch effect {
        case .none, .keepsIndex, .restoresIndex:
            break
        case .resetsWorktree(let target):
            let local = try await localChanges()
            let touched = try await changedPaths("HEAD", target).union(savedFiles)
            let collisions = local.untracked.filter { touched.contains($0) }
            includesUntracked = !collisions.isEmpty
            dirty = (local.tracked + collisions).sorted()
        case .keepsLocalChanges(let target):
            // 戻す先と違うファイルに変更が無ければ、いまの変更を残したまま戻せる。
            let overlap = Set(try await keepOverlap(target: target).map(\.precomposedStringWithCanonicalMapping))
            if !overlap.isEmpty {
                let local = try await localChanges()
                let collisions = local.untracked.filter { overlap.contains($0) }
                includesUntracked = !collisions.isEmpty
                dirty = (local.tracked + collisions).sorted()
            }
        }

        var isPushed = false
        if [.commit, .amend, .merge].contains(record.kind), let headRef = now.headRef {
            // 上流の名前は、完全な名前で読む（`<完全な名前>@{upstream}` は解決できない）。
            let named = try await runner.run(["for-each-ref", "--format=%(upstream)", headRef], in: root, readOnly: true)
            let upstreamRef = String(decoding: named.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !upstreamRef.isEmpty, let upstream = try await verifiedHash(upstreamRef) {
                isPushed = try await isAncestor(headCommitAfter, of: upstream)
            }
        }
        return UndoPlan(
            record: record, blocker: nil, afterSubject: afterSubject, rows: detailed, effect: effect, savedFiles: savedFiles,
            dirtyFiles: dirty, stashIncludesUntracked: includesUntracked, isPushed: isPushed, mirrorRemotes: mirrors,
            undoRefCount: undoRefs
        )
    }

    static func undoEffect(_ record: OperationRecord) -> UndoPlan.Effect {
        let target = record.headCommitBefore ?? ""
        switch record.kind {
        case .commit, .amend: return .keepsIndex
        case .merge, .rebase: return .resetsWorktree(target: target)
        case .reset:
            switch record.resetMode {
            case .soft: return .keepsIndex
            case .mixed: return .restoresIndex
            case .keep: return .keepsLocalChanges(target: target)
            case .hard, .none: return .resetsWorktree(target: target)
            }
        case .branchDelete, .stashDrop, .push, .remoteDelete: return .none
        }
    }

    private func branchDeletePlan(_ record: OperationRecord, now: RefSnapshot, mirrors: [String], undoRefs: Int) async throws -> UndoPlan {
        var rows: [UndoPlan.RefRow] = []
        var blocker: UndoPlan.Blocker?
        let pending = record.changes.filter { $0.undoneAt == nil && $0.after == nil && $0.before != nil }
        if pending.isEmpty { blocker = .alreadyUndone }
        for change in pending {
            guard let before = change.before else { continue }
            var row = UndoPlan.RefRow(ref: change.ref, isHead: false, current: now.refs[change.ref], target: before)
            if try await objectExists(before + "^{commit}") {
                row = UndoPlan.RefRow(
                    ref: change.ref, isHead: false, current: now.refs[change.ref], target: before,
                    targetSubject: try await subject(of: before)
                )
            } else if blocker == nil {
                blocker = .objectMissing(before)
            }
            if blocker == nil, now.refs[change.ref] != nil { blocker = .branchExists(row.shortName) }
            rows.append(row)
        }
        return UndoPlan(record: record, blocker: blocker, rows: rows, effect: .none, mirrorRemotes: mirrors, undoRefCount: undoRefs)
    }

    private func stashDropPlan(_ record: OperationRecord, now: RefSnapshot, mirrors: [String], undoRefs: Int) async throws -> UndoPlan {
        guard let stash = record.stash else {
            return UndoPlan(record: record, blocker: .captureFailed, mirrorRemotes: mirrors, undoRefCount: undoRefs)
        }
        let row = UndoPlan.RefRow(ref: "refs/stash", isHead: false, current: now.refs["refs/stash"], target: stash.commit)
        var blocker: UndoPlan.Blocker?
        if now.refs["refs/stash"] != stash.topAfter {
            blocker = .moved(ref: "refs/stash", expected: stash.topAfter, actual: now.refs["refs/stash"])
        } else if try await !objectExists(stash.commit + "^{commit}") {
            blocker = .objectMissing(stash.commit)
        } else if try await stashCommits().contains(stash.commit) {
            blocker = .stashAlreadyListed
        }
        return UndoPlan(record: record, blocker: blocker, rows: [row], effect: .none, mirrorRemotes: mirrors, undoRefCount: undoRefs)
    }

    // MARK: - 計画のための読み取り

    private func objectExists(_ name: String) async throws -> Bool {
        do {
            try await runner.run(["cat-file", "-e", name], in: root, readOnly: true)
            return true
        } catch let error as GitError where error.kind != .launchFailed {
            // `cat-file -e` は、オブジェクトが無い（か、型が違う）ときに 0 以外で終わる。
            return false
        }
    }

    private func subject(of commit: String) async throws -> String {
        let shown = try await runner.run(["log", "-1", "--format=%s", commit, "--"], in: root, readOnly: true)
        return String(decoding: shown.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// 戻るコミットと外れるコミットの数、戻る先の件名を足す。
    private func describe(_ row: UndoPlan.RefRow) async throws -> UndoPlan.RefRow {
        guard let target = row.target else { return row }
        var returning = 0
        var leaving = 0
        if let current = row.current {
            let counted = try await runner.run(
                ["rev-list", "--count", "--left-right", target + "..." + current, "--"], in: root, readOnly: true
            )
            let numbers = String(decoding: counted.stdout, as: UTF8.self).split(whereSeparator: { $0 == "\t" || $0 == " " || $0.isNewline })
            guard numbers.count == 2, let left = Int(numbers[0]), let right = Int(numbers[1]) else {
                throw LogParseError(record: String(decoding: counted.stdout, as: UTF8.self))
            }
            returning = left
            leaving = right
        }
        return UndoPlan.RefRow(
            ref: row.ref, isHead: row.isHead, current: row.current, target: target, targetSubject: try await subject(of: target),
            returning: returning, leaving: leaving
        )
    }

    /// 2 つのコミット（かツリー）のあいだで中身の違うファイル。
    private func changedPaths(_ from: String, _ to: String) async throws -> Set<String> {
        let diff = try await runner.run(["diff", "--name-only", "-z", "--no-renames", from, to, "--"], in: root, readOnly: true)
        return Set(
            String(decoding: diff.stdout, as: UTF8.self).split(separator: "\0").map { String($0).precomposedStringWithCanonicalMapping }
        )
    }

    /// いまのコミットしていない変更。追跡しているファイルの変更と、未追跡のファイルに分ける。
    private func localChanges() async throws -> (tracked: [String], untracked: [String]) {
        let status = try await runner.run(
            ["status", "--porcelain=v2", "-z", "-uall", "--ignored=no", "--no-renames"], in: root, readOnly: true
        )
        var tracked: [String] = []
        var untracked: [String] = []
        for entry in try StatusParser.parse(status.stdout).entries {
            if entry.state == .untracked { untracked.append(entry.path) } else { tracked.append(entry.path) }
        }
        return (tracked, untracked)
    }

    /// ブランチの完全な名前 → それを使っている別の作業ツリーのパス。
    private func worktreePaths() async throws -> [String: String] {
        let listed = try await runner.run(
            ["for-each-ref", "--format=%(refname)%00%(HEAD)%00%(worktreepath)%00", "refs/heads"], in: root, readOnly: true
        )
        var fields = listed.stdout.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        guard let last = fields.popLast(), last.isEmpty || last == "\n", fields.count % 3 == 0 else {
            throw LogParseError(record: String(decoding: listed.stdout.prefix(200), as: UTF8.self))
        }
        var paths: [String: String] = [:]
        var index = 0
        while index < fields.count {
            var name = fields[index]
            if index > 0, name.hasPrefix("\n") { name.removeFirst() }
            // 現在のブランチ（この作業ツリーのもの）は除く。
            if fields[index + 1] != "*", !fields[index + 2].isEmpty { paths[name] = fields[index + 2] }
            index += 3
        }
        return paths
    }

    /// Stash の一覧にあるコミット（新しい順）。Stash が無ければ空。
    func stashCommits() async throws -> [String] {
        guard try await verifiedHash("refs/stash") != nil else { return [] }
        let listed = try await runner.run(["log", "-g", "--format=%H", "refs/stash", "--"], in: root, readOnly: true)
        return String(decoding: listed.stdout, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    }

    // MARK: - 実行

    /// Undo の前に退避するときの、Stash の説明。
    public static let undoStashMessage = "Terrapin: before Undo Last Operation"

    /// 直前の操作を取り消す。順番待ち（`RepositoryQueue.write`）の中で呼ぶこと。
    ///
    /// 呼ぶ前に、`undoPlan` の中身を利用者に見せて確かめること。ここでもう一度計画を作り直し、
    /// 窓に出したもの（`recordID`）と同じ操作で、いまも取り消せるときだけ進める。
    /// - Parameters:
    ///   - recordID: 窓に出した控えの名前。
    ///   - stashFirst: いまの変更が取り消しの邪魔になるとき、先に Stash に退避してよいか。
    /// - Throws: 取り消せないときは `UndoError`。git の失敗は `GitError`。
    @discardableResult
    public func undoLastOperation(recordID: String, stashFirst: Bool, journal: OperationJournal) async throws -> UndoOutcome {
        let plan = try await undoPlan(journal: journal)
        guard var record = plan.record, record.id == recordID else { throw UndoError.planChanged }
        if let blocker = plan.blocker { throw UndoError.blocked(blocker) }

        if record.kind == .branchDelete {
            for row in plan.rows {
                try await restoreDeletedBranch(row.shortName, recordID: record.id, journal: journal)
            }
            // 1 個ずつ戻すたびに控えを書き直しているので、読み直して返す。
            let saved = try journal.record(id: record.id, for: root) ?? record
            return UndoOutcome(record: saved, stashedChanges: false)
        }

        var stashed = false
        if plan.needsStash {
            guard stashFirst else { throw UndoError.stashRequired }
            let before = try await verifiedHash("refs/stash")
            var arguments = ["stash", "push", "-m", Self.undoStashMessage]
            if plan.stashIncludesUntracked { arguments.append("--include-untracked") }
            try await runner.run(arguments, in: root)
            guard try await verifiedHash("refs/stash") != before else { throw UndoError.stashFailed }
            stashed = true
        }

        switch record.kind {
        case .stashDrop:
            guard let stash = record.stash else { throw UndoError.blocked(.captureFailed) }
            try await runner.run(["stash", "store", "-m", stash.message, stash.commit], in: root)
        case .commit, .amend, .reset, .merge, .rebase:
            try await moveRefsBack(plan, record: record, stashed: stashed)
        case .branchDelete, .push, .remoteDelete:
            throw UndoError.blocked(.changesRemote(record.kind))
        }

        record.undoneAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        try journal.save(record, for: root)
        // 取り消したので、控えのために結んだコミットは要らない。
        try await removeUndoRefs(recordID: record.id)
        return UndoOutcome(record: record, stashedChanges: stashed)
    }

    private func moveRefsBack(_ plan: UndoPlan, record: OperationRecord, stashed: Bool) async throws {
        guard let head = plan.rows.first(where: \.isHead), let current = head.current else { throw UndoError.blocked(.captureFailed) }
        // 現在のブランチがいまも同じ位置にあることを、動かす直前に確かめる。
        // `update-ref --stdin` の `verify` は使わない: Mac の新しい git（2.56）では、確かめるだけの取り引きが
        // HEAD の reflog に中身が 0 の行を残した（Mac の確認で、取り消しのあとの HEAD@{1} が 0000… になった）。
        if head.ref != "HEAD", head.target != nil {
            let now = try await runner.run(["rev-parse", "--verify", "-q", head.ref + "^{commit}"], in: root, readOnly: true)
            let value = String(decoding: now.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard value == current else {
                throw UndoError.blocked(.moved(ref: head.ref, expected: current, actual: value.isEmpty ? nil : value))
            }
        }
        // ほかのブランチの付け替えは、1 回の取り引きにする（1 つでも位置が違えば、git が何も変えずに失敗する）。
        // 名前は標準入力で渡す。
        var transaction = ""
        for row in plan.rows where !row.isHead {
            guard let now = row.current, let target = row.target else { throw UndoError.blocked(.captureFailed) }
            transaction += "update \(row.ref) \(target) \(now)\n"
        }
        if !transaction.isEmpty {
            try await runner.run(["update-ref", "--stdin"], in: root, standardInput: Data(transaction.utf8))
        }

        guard let target = head.target else {
            // 最初のコミットの取り消し。ブランチを「まだコミットが無い」状態に戻す。変更は索引に残る。
            try await runner.run(["update-ref", "--stdin"], in: root, standardInput: Data("delete \(head.ref) \(current)\n".utf8))
            return
        }
        switch plan.effect {
        case .none:
            return
        case .keepsIndex:
            try await runner.run(["reset", "-q", "--soft", target, "--"], in: root)
        case .restoresIndex:
            guard let tree = record.indexTree else { throw UndoError.blocked(.captureFailed) }
            try await runner.run(["reset", "-q", "--soft", target, "--"], in: root)
            try await runner.run(["read-tree", tree], in: root)
        case .keepsLocalChanges:
            guard let tree = record.indexTree else { throw UndoError.blocked(.captureFailed) }
            // Reset（Keep）と同じく、時刻だけ変わったファイルで止まらないよう、先に索引の時刻の情報を読み直す。
            do {
                try await runner.run(["update-index", "-q", "--refresh"], in: root)
            } catch let error as GitError where error.kind != .launchFailed {}
            try await runner.run(["reset", "-q", "--keep", target, "--"], in: root)
            // いまの変更を退避したときは、索引に載せていた変更も退避の中にある。索引は戻す先のままにする。
            if !stashed { try await runner.run(["read-tree", tree], in: root) }
        case .resetsWorktree:
            try await runner.run(["reset", "-q", "--hard", target, "--"], in: root)
            if let snapshot = record.snapshot {
                do {
                    try await runner.run(["stash", "apply", "-q", "--index", snapshot], in: root)
                } catch let error as GitError where error.kind != .launchFailed {
                    throw UndoError.savedChangesNotRestored(snapshot: snapshot, underlying: error)
                }
            }
        }
    }
}
