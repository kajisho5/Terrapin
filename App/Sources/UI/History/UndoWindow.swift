import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Undo Last Operation の窓の状態（Issue #89）。Terrapin で行った直前の操作 1 件について、
/// 戻るもの・戻らないものを見せ、確かめてから取り消す。
@Observable
final class UndoWindowModel {
    /// 取り消したあとの知らせ。
    struct Done: Equatable {
        let text: String
        /// 取り消す前の変更を Stash に退避したか。
        let stashedChanges: Bool
    }

    private(set) var plan: UndoPlan?
    private(set) var isLoading = true
    private(set) var isRunning = false
    private(set) var errorText: String?
    private(set) var done: Done?
    /// 控えの参照を消したあとの知らせ。
    private(set) var refsRemovedText: String?
    /// いまの変更を、先に Stash に退避してから取り消すか（既定は退避する）。
    var stashFirst = true

    let root: String
    private let history: HistoryOperations
    private let runner: GitRunner
    private let queue: RepositoryQueue
    private let journal: OperationJournal

    init(root: String, runner: GitRunner, queue: RepositoryQueue, journal: OperationJournal) {
        self.root = root
        self.history = HistoryOperations(root: root, runner: runner)
        self.runner = runner
        self.queue = queue
        self.journal = journal
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    /// 「取り消す」を押せるか。退避が要るのにチェックを外しているあいだは押せない。
    var canUndo: Bool {
        guard let plan, plan.canUndo, !isLoading, !isRunning, done == nil else { return false }
        return !plan.needsStash || stashFirst
    }

    /// 計画を読み直す。読むだけで、通信しない。
    @MainActor
    func reload() async {
        isLoading = true
        errorText = nil
        let history = self.history
        let journal = self.journal
        do {
            plan = try await queue.read(root: root) { try await history.undoPlan(journal: journal) }
        } catch {
            plan = nil
            errorText = Self.describe(error)
        }
        isLoading = false
    }

    /// 窓に出している操作を取り消す。
    @MainActor
    func undo() async {
        guard canUndo, let plan, let record = plan.record else { return }
        isRunning = true
        errorText = nil
        let history = self.history
        let journal = self.journal
        let stashFirst = self.stashFirst
        do {
            let outcome = try await queue.write(root: root) {
                try await history.undoLastOperation(recordID: record.id, stashFirst: stashFirst, journal: journal)
            }
            done = Done(
                text: tr("\(UndoDisplay.title(record)) を取り消しました。"), stashedChanges: outcome.stashedChanges
            )
        } catch {
            errorText = Self.describe(error)
            // 取り消せなかった理由が、いまの状態で分かるように読み直す（エラーの表示は残す）。
            let kept = errorText
            await reload()
            errorText = kept
        }
        isRunning = false
    }

    /// 控えの参照（`refs/terrapin/undo/` の下）を全部消す。呼ぶ前に確認を出すこと。
    @MainActor
    func removeUndoRefs() async {
        guard !isRunning else { return }
        isRunning = true
        errorText = nil
        let runner = self.runner
        let root = self.root
        do {
            let count = try await queue.write(root: root) { try await UndoRefs.removeAll(runner: runner, root: root) }
            refsRemovedText = tr("控えの参照を \(count: count) 個消しました。")
            let kept = done
            await reload()
            done = kept
        } catch {
            errorText = Self.describe(error)
        }
        isRunning = false
    }

    static func describe(_ error: Error) -> String {
        if let undo = error as? UndoError { return undo.message }
        return BranchCleanupModel.describe(error)
    }
}

extension OperationRecorder {
    /// アプリが使う控えの取り方。控えを取れなかった理由は、ログに残す（操作は止めない）。
    static func forApp(root: String, runner: GitRunner) -> OperationRecorder {
        OperationRecorder(root: root, runner: runner, journal: .forApp) { message in
            Log.host.error("undo record: \(message, privacy: .public)")
        }
    }
}

/// 窓に出す文。
enum UndoDisplay {
    /// 操作の名前。画面の名前になっている操作は、画面と同じ英語のまま。
    static func title(_ record: OperationRecord) -> String {
        switch record.kind {
        case .commit: return "Commit"
        case .amend: return "Commit (Amend)"
        case .reset: return record.resetMode.map { "Reset (\(HistoryDisplay.resetTitle($0)))" } ?? "Reset"
        case .merge: return "Merge"
        case .rebase: return "Rebase"
        case .branchDelete: return record.changes.count > 1 || !record.detail.isEmpty ? "Clean Up Branches" : tr("ブランチの削除")
        case .stashDrop: return tr("Stash の破棄")
        case .push: return "Push"
        case .remoteDelete: return tr("リモート側の削除")
        }
    }

    /// 何をしたかの 1 行。
    static func summary(_ record: OperationRecord, afterSubject: String?) -> String {
        let place = record.headAfter == record.headCommitAfter ? "HEAD" : (record.headAfter ?? "")
        let short = HistoryDisplay.shortHash(record.headCommitAfter ?? "")
        let subject = afterSubject ?? ""
        switch record.kind {
        case .branchDelete:
            let names = record.changes.map { String($0.ref.dropFirst("refs/heads/".count)) }
            return names.count == 1
                ? tr("手元のブランチ \(names[0]) を削除した") : tr("手元のブランチを \(count: names.count) 個削除した")
        case .stashDrop:
            return record.stash.map { tr("Stash「\($0.message)」を破棄した") } ?? tr("Stash を 1 つ破棄した")
        case .push:
            return tr("手元のコミットやタグを、リモートへ送った")
        case .remoteDelete:
            return tr("リモートの \(record.detail) を削除した")
        case .commit, .amend, .reset, .merge, .rebase:
            break
        }
        guard record.problem != .captureFailed, record.headCommitAfter != nil, !place.isEmpty else {
            return tr("操作の中身は控えられませんでした")
        }
        switch record.kind {
        case .commit: return tr("\(place) に \(short)「\(subject)」をコミットした")
        case .amend: return tr("\(place) の直前のコミットを \(short)「\(subject)」に作り直した")
        case .reset: return tr("\(place) の先端を \(short)「\(subject)」へ動かした")
        case .merge: return tr("\(place) に \(record.detail) を取り込んだ（先端は \(short)）")
        case .rebase: return tr("\(place) を \(record.detail) の上に載せ替えた（先端は \(short)）")
        case .branchDelete, .stashDrop, .push, .remoteDelete: return ""
        }
    }

    /// 行った時刻。今日なら「今日 15:58」。
    static func dateText(_ date: Date, now: Date = Date()) -> String {
        let text = LogDisplay.listDate(date, now: now)
        return Calendar.current.isDate(date, inSameDayAs: now) ? tr("今日 \(text)") : text
    }

    /// 戻る参照の行の説明。
    static func rowNote(_ row: UndoPlan.RefRow, kind: OperationRecord.Kind) -> String {
        if kind == .branchDelete {
            return tr("「\(row.targetSubject ?? "")」を先端にして、同じ名前で作り直します。上流の設定も戻します。")
        }
        guard row.target != nil else { return tr("まだコミットの無い状態に戻ります。") }
        var parts: [String] = []
        if row.returning > 0 {
            parts.append(tr("「\(row.targetSubject ?? "")」まで、") + tr("\(count: row.returning) 個のコミットが戻ります。"))
        }
        if row.leaving > 0 {
            parts.append(tr("\(count: row.leaving) 個のコミットがブランチから外れます（Reflog には残ります）。"))
        }
        if parts.isEmpty { parts.append(tr("ブランチの先端は同じままです。")) }
        return parts.joined(separator: " ")
    }

    /// 作業フォルダと索引に何をするか。行を出さないときは nil。
    static func effectText(_ plan: UndoPlan) -> String? {
        switch plan.effect {
        case .none:
            return nil
        case .keepsIndex:
            return plan.record?.kind == .reset
                ? tr("作業フォルダと索引は変えません") : tr("作業フォルダは変えません。コミットした変更は索引に残ります")
        case .restoresIndex:
            return tr("作業フォルダは変えません。索引を操作の前の内容に戻します")
        case .keepsLocalChanges(let target):
            return tr("\(HistoryDisplay.shortHash(target)) と違うファイルだけを書き換えます。いまの変更は残します")
        case .resetsWorktree(let target):
            return tr("\(HistoryDisplay.shortHash(target)) の内容に合わせます")
        }
    }

    /// 操作の前に控えた変更をどう戻すか。行を出さないときは nil。
    static func savedText(_ plan: UndoPlan) -> String? {
        guard let record = plan.record else { return nil }
        switch plan.effect {
        case .resetsWorktree where record.kind == .reset:
            return plan.savedFiles.isEmpty
                ? tr("操作の前に、コミットしていない変更はありませんでした")
                : tr("操作の前に控えた \(count: plan.savedFiles.count) ファイルを戻します")
        case .restoresIndex, .keepsLocalChanges:
            return plan.savedFiles.isEmpty ? nil : tr("索引に載せていた \(count: plan.savedFiles.count) ファイルを、載せた状態に戻します")
        case .none, .keepsIndex, .resetsWorktree:
            return nil
        }
    }

    /// 戻らないもの。
    static func notRestoredText(_ kind: OperationRecord.Kind) -> String {
        switch kind {
        case .branchDelete: return tr("ブランチごとの Reflog（先端が動いた記録）は戻りません。リモートのブランチは変えません。")
        case .stashDrop: return tr("一覧の中の順番は戻りません（先頭に入ります）。作業フォルダは変えません。")
        case .commit, .amend, .reset, .merge, .rebase, .push, .remoteDelete:
            return tr("未追跡のファイルと、リモートのブランチは変えません。")
        }
    }

    /// 名前の並び。多いときは先頭の数個だけにして、残りの数を添える。
    static func fileList(_ paths: [String], limit: Int = 6) -> String {
        guard paths.count > limit else { return paths.joined(separator: "   ") }
        return paths.prefix(limit).joined(separator: "   ") + "   " + tr("ほか \(count: paths.count - limit) 個")
    }
}

struct UndoWindowView: View {
    @Bindable var model: UndoWindowModel
    let onClose: () -> Void
    /// 「Reflog を開く」。
    let onOpenReflog: () -> Void

    private enum Layout {
        /// 行の見出しの幅（絵と同じ）。
        static let label: CGFloat = 116
    }

    var body: some View {
        VStack(spacing: 0) {
            HistoryHeader(
                title: "Undo Last Operation — \(model.repositoryName)",
                subtitle: tr("Terrapin で行った直前の操作を、行う前の状態に戻します。")
            )
            Divider()
            ScrollView {
                content
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .task { await model.reload() }
    }

    // MARK: - 中身

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let plan = model.plan {
                if let record = plan.record {
                    sectionTitle(tr("取り消す操作"))
                    operationBox(record, plan: plan)
                }
                if let blocker = plan.blocker {
                    blockedBox(UndoText.reason(blocker))
                } else if let record = plan.record {
                    sectionTitle(tr("戻るもの")).padding(.top, 8)
                    restoredBox(plan, record: record)
                    sectionTitle(tr("戻らないもの")).padding(.top, 8)
                    notRestored(plan, record: record)
                    if plan.needsStash, model.done == nil {
                        dirtyBox(plan).padding(.top, 10)
                    }
                }
                if plan.hasLeftoverUndoRefs {
                    leftoverRefsBox(plan).padding(.top, 10)
                }
            } else if model.isLoading {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            }
            if let text = model.refsRemovedText {
                HistoryDoneText(text: text)
                    .padding(.top, 6)
                    .accessibilityIdentifier("undo-refs-removed")
            }
            if let done = model.done {
                VStack(alignment: .leading, spacing: 4) {
                    HistoryDoneText(text: done.text)
                        .accessibilityIdentifier("undo-done")
                    if done.stashedChanges {
                        Text("取り消す前の変更は、Stash の先頭（stash@{0}）に退避しました。Stash List / Pop の画面から戻せます。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("undo-stashed-notice")
                    }
                }
                .padding(.top, 8)
            }
            if let errorText = model.errorText {
                HistoryErrorBox(text: errorText)
                    .padding(.top, 8)
                    .accessibilityIdentifier("undo-error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
    }

    /// 枠で囲んだ箱（Reset の窓の「対象のコミット」と同じ形）。
    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.separator, lineWidth: 1))
    }

    private func operationBox(_ record: OperationRecord, plan: UndoPlan) -> some View {
        box {
            HStack(spacing: 10) {
                Image(systemName: "arrow.uturn.backward")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(UndoDisplay.title(record))
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("undo-operation")
                    Text(UndoDisplay.summary(record, afterSubject: plan.afterSubject))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("undo-operation-summary")
                }
                Spacer(minLength: 8)
                Text(UndoDisplay.dateText(record.date))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityIdentifier("undo-operation-date")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
        }
    }

    private func blockedBox(_ reason: String) -> some View {
        box {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(reason)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("undo-blocked-reason")
                    Text("手で戻すときは、Reflog で戻したい位置を探してください。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
        }
        .padding(.top, 10)
    }

    // MARK: - 戻るもの

    private func restoredBox(_ plan: UndoPlan, record: OperationRecord) -> some View {
        let effect = UndoDisplay.effectText(plan)
        let saved = UndoDisplay.savedText(plan)
        return box {
            VStack(spacing: 0) {
                ForEach(Array(plan.rows.enumerated()), id: \.element.ref) { index, row in
                    if index > 0 { Divider() }
                    labeledRow(rowLabel(row, kind: record.kind)) { refRow(row, kind: record.kind) }
                }
                if let effect {
                    Divider()
                    labeledRow(tr("作業フォルダと索引")) {
                        Text(effect)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("undo-worktree")
                    }
                }
                if let saved {
                    Divider()
                    labeledRow(tr("未コミットだった変更")) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(saved)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("undo-snapshot")
                            if !plan.savedFiles.isEmpty {
                                Text(UndoDisplay.fileList(plan.savedFiles))
                                    .font(Theme.monospaced)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                                    .accessibilityIdentifier("undo-snapshot-files")
                            }
                        }
                    }
                }
            }
        }
    }

    private func rowLabel(_ row: UndoPlan.RefRow, kind: OperationRecord.Kind) -> String {
        switch kind {
        case .branchDelete: return tr("消したブランチ")
        case .stashDrop: return "Stash"
        default: return tr("ブランチの先端")
        }
    }

    private func labeledRow<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: Layout.label, alignment: .leading)
                .padding(.top, 1)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func refRow(_ row: UndoPlan.RefRow, kind: OperationRecord.Kind) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                if row.isHead {
                    RefLabel(ref: CommitRef(kind: .head, name: "HEAD"))
                }
                if row.ref != "HEAD", kind != .stashDrop {
                    RefLabel(ref: CommitRef(kind: .localBranch, name: row.shortName, isCurrent: row.isHead), shrinks: true)
                }
                // Stash の行では、一覧の先頭の位置は出さない（戻るのは、破棄した 1 件だけ）。
                if let current = row.current, kind != .stashDrop {
                    Text(HistoryDisplay.shortHash(current))
                        .font(Theme.monospaced)
                        .foregroundStyle(.secondary)
                        .help(current)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("戻る先")
                }
                if let target = row.target {
                    Text(HistoryDisplay.shortHash(target))
                        .font(Theme.monospaced)
                        .foregroundStyle(Color.accentColor)
                        .help(target)
                        .textSelection(.enabled)
                } else {
                    Text("（コミットなし）")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            Text(kind == .stashDrop ? stashNote : UndoDisplay.rowNote(row, kind: kind))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(BranchCleanupIdentifier.make("undo-change-", row.ref))
    }

    private var stashNote: String {
        tr("「\(model.plan?.record?.stash?.message ?? "")」を、一覧の先頭（stash@{0}）に戻します。")
    }

    // MARK: - 戻らないもの

    private func notRestored(_ plan: UndoPlan, record: OperationRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(UndoDisplay.notRestoredText(record.kind))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("undo-not-restored")
            if plan.isPushed {
                HistoryProblemText(text: tr("送信済みのコミットです。取り消すと手元だけが戻ります。リモートのブランチには残ります。"))
                    .accessibilityIdentifier("undo-pushed-notice")
            }
            // mirror のリモートがあるあいだに控えたものは、参照に結んでいない（Push で送られてしまうため）。
            if !plan.mirrorRemotes.isEmpty, plan.undoRefCount == 0,
               record.snapshot != nil || record.indexTree != nil || record.stash != nil || record.kind == .branchDelete {
                HistoryProblemText(text: BranchCleanupText.mirrorNotice(plan.mirrorRemotes))
                    .accessibilityIdentifier("undo-mirror-notice")
            }
        }
        .padding(.leading, 2)
    }

    // MARK: - いまの変更

    private func dirtyBox(_ plan: UndoPlan) -> some View {
        box {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tr("いま、コミットしていない変更が \(count: plan.dirtyFiles.count) ファイルあります。"))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("undo-dirty-notice")
                        Text(UndoDisplay.fileList(plan.dirtyFiles))
                            .font(Theme.monospaced)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("undo-dirty-files")
                    }
                    Toggle("先に Stash に退避してから取り消す", isOn: $model.stashFirst)
                        .toggleStyle(.checkbox)
                        .disabled(model.isRunning)
                        .accessibilityIdentifier("undo-stash-first")
                    if plan.stashIncludesUntracked {
                        Text("戻すファイルと同じ場所に未追跡のファイルがあるので、未追跡のファイルも退避します。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.stashFirst {
                        HistoryProblemText(text: tr("退避しないと、いまの変更が失われるので、取り消せません。"))
                            .accessibilityIdentifier("undo-stash-required")
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
        }
    }

    // MARK: - 控えの参照の片づけ

    /// mirror のリモートがあり、控えの参照が残っているとき（このままでは Terrapin の Push が止まる）。
    private func leftoverRefsBox(_ plan: UndoPlan) -> some View {
        box {
            HStack(alignment: .center, spacing: 10) {
                Text(tr("mirror のリモート（\(plan.mirrorRemotes.joined(separator: ", "))）があり、Terrapin が控えのために結んだ参照（refs/terrapin/undo/ の下）が残っています。このままでは Push が止まります。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("undo-leftover-refs")
                Button("控えの参照を消す…") { confirmRemoveRefs(plan) }
                    .controlSize(.small)
                    .disabled(model.isRunning)
                    .accessibilityIdentifier("undo-remove-refs")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
        }
    }

    private func confirmRemoveRefs(_ plan: UndoPlan) {
        guard RefPrompts.confirm(
            title: tr("控えの参照を \(count: plan.undoRefCount) 個消しますか？"),
            message: tr("refs/terrapin/undo/ の下の参照を全部消します。消したあとは、git の掃除（約 2 週間あと）が済むと、消したブランチや直前の操作を元に戻せないことがあります。"),
            actionTitle: tr("消す")
        ) else { return }
        Task { await model.removeUndoRefs() }
    }

    // MARK: - 下の帯

    private var footer: some View {
        HStack(spacing: 8) {
            Button("Reflog を開く") { onOpenReflog() }
                .accessibilityIdentifier("undo-open-reflog")
            Spacer(minLength: 8)
            if model.isLoading || model.isRunning { ProgressView().controlSize(.small) }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("undo-close")
            // キーは割り当てない（持ち主の決定。うっかり押して取り消さないように、押すのはこのボタンだけにする）。
            Button("取り消す") { Task { await model.undo() } }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canUndo)
                .accessibilityIdentifier("undo-confirm")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}
