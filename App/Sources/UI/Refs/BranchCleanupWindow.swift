import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Clean Up Branches の窓の状態（Issue #86）。取り込み済みの手元のブランチを並べ、選んだものを消し、消したあとは戻せる。
@Observable
final class BranchCleanupModel {
    enum Phase: Equatable {
        /// 候補を並べている。
        case listing
        /// 消している最中。
        case deleting
        /// 消し終えて、結果を見せている。
        case done
    }

    /// 消したブランチ 1 つ（結果の行）。
    struct DeletedRow: Identifiable, Equatable {
        let name: String
        /// 削除する前の先端（完全なハッシュ）。
        let hash: String
        let recordID: String
        var isRestored = false

        var id: String { name }
    }

    /// 取り込み先（完全な名前）。読み込むまでは nil。
    private(set) var base: String?
    private(set) var includeGone = true
    private(set) var listing: BranchCleanupListing?
    /// チェックの入っているブランチ（短い名前）。
    private(set) var checked: Set<String> = []
    /// 選んでいる行（短い名前）。要確認のブランチなら、下に説明を出す。
    var selected: String?
    private(set) var phase = Phase.listing
    private(set) var isLoading = true
    private(set) var isRestoring = false
    private(set) var errorText: String?
    /// 消さずに飛ばしたブランチの知らせ。
    private(set) var noticeText: String?
    private(set) var deletedRows: [DeletedRow] = []
    /// 削除のときにあった mirror のリモート。空でなければ、消したブランチのコミットをリポジトリの中に残していない。
    private(set) var mirrorRemotesAtDeletion: [String] = []

    let root: String
    private let history: HistoryOperations
    private let queue: RepositoryQueue
    private let journal: OperationJournal
    private var generation = 0
    /// いちど一覧に出たブランチ。読み直しで新しく出た取り込み済みのものにだけ、初めのチェックを入れるために覚えておく。
    private var known: Set<String> = []

    init(root: String, runner: GitRunner, queue: RepositoryQueue, journal: OperationJournal) {
        self.root = root
        self.history = HistoryOperations(root: root, runner: runner)
        self.queue = queue
        self.journal = journal
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var deletable: [BranchCleanupCandidate] { listing?.deletable ?? [] }
    var skipped: [BranchCleanupCandidate] { listing?.skipped ?? [] }
    var baseOptions: [BranchCleanupBase] { listing?.baseOptions ?? [] }
    /// mirror のリモート。1 つでもあれば、控えたコミットをリポジトリの中に残さない（Push で送られてしまうため）。
    var mirrorRemotes: [String] { listing?.mirrorRemotes ?? [] }
    /// 取り込み先の短い名前（`origin/main`）。
    var baseName: String { base.map { BranchCleanupBase(ref: $0).name } ?? "" }
    /// チェックの入っているブランチ（一覧の順）。
    var checkedCandidates: [BranchCleanupCandidate] { deletable.filter { checked.contains($0.name) } }
    var canDelete: Bool { phase == .listing && !isLoading && !checkedCandidates.isEmpty }
    var allChecked: Bool { !deletable.isEmpty && deletable.allSatisfy { checked.contains($0.name) } }
    var canRestoreAll: Bool { !isRestoring && deletedRows.contains { !$0.isRestored } }
    /// 控えの保存先（ホームを `~` にした表示）。
    var journalLocation: String { (journal.directory as NSString).abbreviatingWithTildeInPath + "/" }

    /// 選んでいる行が要確認のブランチなら、そのブランチ。
    var selectedNeedingReview: BranchCleanupCandidate? {
        deletable.first { $0.name == selected && $0.verdict == .upstreamGone }
    }

    // MARK: - 条件

    func chooseBase(_ ref: String) {
        guard ref != base, !ref.isEmpty else { return }
        base = ref
        // 取り込み先が変わると判定が全部変わるので、チェックも初めからにする。
        known = []
        checked = []
        Task { await reload() }
    }

    func setIncludeGone(_ value: Bool) {
        guard value != includeGone else { return }
        includeGone = value
        Task { await reload() }
    }

    func setChecked(_ name: String, _ value: Bool) {
        if value { checked.insert(name) } else { checked.remove(name) }
    }

    func setAllChecked(_ value: Bool) {
        checked = value ? Set(deletable.map(\.name)) : []
    }

    // MARK: - 読み込み

    /// 候補を読み直す。読むだけで、通信しない。
    @MainActor
    func reload() async {
        generation += 1
        let current = generation
        isLoading = true
        errorText = nil
        let history = self.history
        let base = self.base
        let includeGone = self.includeGone
        do {
            let result = try await queue.read(root: root) {
                try await history.branchCleanupListing(base: base, includeGone: includeGone)
            }
            // 読み込み中に条件が変わっていたら、古い結果で上書きしない。
            guard current == generation else { return }
            apply(result)
        } catch {
            guard current == generation else { return }
            listing = nil
            checked = []
            errorText = Self.describe(error)
        }
        isLoading = false
    }

    private func apply(_ result: BranchCleanupListing) {
        listing = result
        if base == nil { base = result.base?.ref }
        let names = Set(result.deletable.map(\.name))
        // 初めのチェックは、確実に取り込み済みのもの（取り込み先から辿れるもの）だけ。
        let fresh = result.deletable.filter { $0.verdict == .merged && !known.contains($0.name) }.map(\.name)
        checked = checked.intersection(names).union(fresh)
        known.formUnion(names)
        if let selected, !names.contains(selected) { self.selected = nil }
    }

    // MARK: - 削除

    /// チェックの入っているブランチを消す。呼ぶ前に確認を出すこと。
    @MainActor
    func deleteChecked() async {
        guard canDelete, let base else { return }
        let targets = checkedCandidates
        phase = .deleting
        errorText = nil
        noticeText = nil
        let history = self.history
        let journal = self.journal
        let root = self.root
        do {
            let outcome = try await queue.write(root: root) {
                await history.deleteBranches(targets, base: BranchCleanupBase(ref: base), journal: journal)
            }
            deletedRows = outcome.deleted.map { DeletedRow(name: $0.name, hash: $0.hash, recordID: $0.recordID) }
            mirrorRemotesAtDeletion = outcome.mirrorRemotes
            noticeText = Self.skippedText(outcome.skipped, base: baseName)
            if let failure = outcome.failure {
                var text = tr("「\(failure.name)」を削除できませんでした。ここで止めました。") + "\n" + Self.describe(failure.error)
                if !outcome.notAttempted.isEmpty {
                    text += "\n" + tr("まだ削除していないブランチ: \(outcome.notAttempted.joined(separator: ", "))")
                }
                errorText = text
            }
        } catch {
            errorText = Self.describe(error)
        }
        if deletedRows.isEmpty {
            // 1 個も消していない。候補の一覧に戻して、理由を見せる。
            phase = .listing
            let kept = (errorText, noticeText)
            await reload()
            (errorText, noticeText) = kept
        } else {
            phase = .done
        }
    }

    private static func skippedText(_ skipped: [BranchCleanupDeletion.Skipped], base: String) -> String? {
        guard !skipped.isEmpty else { return nil }
        return skipped.map { item in
            switch item.reason {
            case .moved: return tr("「\(item.name)」は、一覧を作ったあとに動きました。削除していません。")
            case .noLongerMerged: return tr("「\(item.name)」は、\(base) から辿れなくなりました。削除していません。")
            }
        }.joined(separator: "\n")
    }

    // MARK: - 元に戻す

    @MainActor
    func restore(_ name: String) async {
        guard !isRestoring else { return }
        isRestoring = true
        errorText = nil
        await restoreOne(name)
        isRestoring = false
    }

    /// まだ戻していないものを、消した順に戻す。失敗したら、そこで止める。
    @MainActor
    func restoreAll() async {
        guard canRestoreAll else { return }
        isRestoring = true
        errorText = nil
        for row in deletedRows where !row.isRestored {
            guard await restoreOne(row.name) else { break }
        }
        isRestoring = false
    }

    @MainActor
    @discardableResult
    private func restoreOne(_ name: String) async -> Bool {
        guard let index = deletedRows.firstIndex(where: { $0.name == name }), !deletedRows[index].isRestored else { return true }
        let row = deletedRows[index]
        let history = self.history
        let journal = self.journal
        do {
            try await queue.write(root: root) {
                try await history.restoreDeletedBranch(row.name, recordID: row.recordID, journal: journal)
            }
            deletedRows[index].isRestored = true
            return true
        } catch {
            errorText = tr("「\(name)」を元に戻せませんでした。") + "\n" + Self.describe(error)
            return false
        }
    }

    /// 「一覧をコピー」の中身。1 行に、名前と削除する前の先端。
    var copyText: String {
        deletedRows.map { $0.name + "\t" + $0.hash }.joined(separator: "\n") + "\n"
    }

    var doneSummary: String {
        tr("\(count: deletedRows.count) 個のブランチを削除しました。リモート側のブランチは変えていません。")
    }

    static func describe(_ error: Error) -> String {
        if let cleanup = error as? BranchCleanupError { return cleanup.message }
        if let journal = error as? OperationJournalError { return journal.message }
        return HistoryText.describe(error)
    }
}

extension OperationJournal {
    /// アプリが使う控えの保存先。画面操作のテストでは、利用者の控えに触らないよう一時フォルダにする。
    static var forApp: OperationJournal {
        let arguments = CommandLine.arguments
        guard arguments.contains("--ui-test") else { return OperationJournal(directory: defaultDirectory) }
        var folder = "default"
        if let index = arguments.firstIndex(of: "--target"), arguments.indices.contains(index + 1) {
            folder = arguments[index + 1].replacingOccurrences(of: "/", with: "_")
        }
        let directory = (NSTemporaryDirectory() as NSString).appendingPathComponent("terrapin-ui-test-state/" + folder + "/undo")
        return OperationJournal(directory: directory)
    }
}

/// 一覧に出す文。
enum BranchCleanupText {
    /// mirror のリモートがあるときの知らせ。控えたコミットを残さないので、あとで戻せないことがある。
    static func mirrorNotice(_ remotes: [String]) -> String {
        tr("このリポジトリには mirror のリモート（\(remotes.joined(separator: ", "))）があるため、控えたコミットをリポジトリの中に残しません。git の掃除（約 2 週間あと）が済むと、元に戻せないことがあります。")
    }

    /// 消せるブランチの理由。
    static func reason(_ candidate: BranchCleanupCandidate, base: String) -> String {
        switch candidate.verdict {
        case .merged:
            return candidate.upstreamIsGone ? tr("取り込み済み・上流は削除済み") : tr("\(base) に取り込み済み")
        case .upstreamGone:
            return tr("上流は削除済み。\(base) からは辿れません")
        case .skipped(let reason):
            return skipReason(reason, base: base)
        }
    }

    static func skipReason(_ reason: BranchCleanupCandidate.SkipReason, base: String) -> String {
        switch reason {
        case .current: return tr("現在のブランチ")
        case .checkedOutElsewhere: return tr("別の作業ツリーで使用中")
        case .isBase: return tr("取り込み先に選んだブランチ")
        case .tracksBase: return tr("\(base) を上流にしているブランチ")
        case .notMerged(let ahead): return tr("取り込まれていないコミットが \(count: ahead) 個")
        }
    }

    /// 「3 日前」の形。言語はアプリが選んだもの。
    static func relative(_ date: Date, now: Date = Date()) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        // 時計のずれで先の日時になっていても「〜後」とは出さない。
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }
}

struct BranchCleanupView: View {
    @Bindable var model: BranchCleanupModel
    let onClose: () -> Void
    /// 「Log で見る」。引数は参照の完全な名前。
    let onShowLog: (String) -> Void
    /// 「取り込み先との差分」。比べる元（取り込み先）と比べる先（ブランチ）の完全な名前。
    let onCompare: (_ base: String, _ target: String) -> Void

    private enum Column {
        static let check: CGFloat = 24
        static let name: CGFloat = 186
        static let tip: CGFloat = 72
        static let date: CGFloat = 96
    }

    var body: some View {
        VStack(spacing: 0) {
            HistoryHeader(
                title: "Clean Up Branches — \(model.repositoryName)",
                subtitle: tr("上流に取り込まれた手元のブランチを、選んで削除します。リモート側のブランチは消しません。")
            )
            Divider()
            if model.phase == .done {
                doneContent
            } else {
                conditions
                Divider()
                candidates
                messages
                Divider()
                footer
            }
        }
        .task { await model.reload() }
    }

    // MARK: - 条件

    private var conditions: some View {
        HStack(spacing: 10) {
            Text("取り込み先")
                .font(.system(size: 12))
            Picker("取り込み先", selection: Binding(get: { model.base ?? "" }, set: { model.chooseBase($0) })) {
                if model.base == nil { Text("（未選択）").tag("") }
                ForEach(model.baseOptions, id: \.ref) { option in
                    Text(option.name).font(Theme.monospaced).tag(option.ref)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 220)
            .disabled(model.phase != .listing)
            .accessibilityIdentifier("branch-cleanup-base")
            Toggle(
                "上流が消えたブランチも候補にする",
                isOn: Binding(get: { model.includeGone }, set: { model.setIncludeGone($0) })
            )
            .help("上流が消えたかどうかは、最後に Fetch した時点の情報です。最新にするには、Fetch の画面で「prune」を付けて取得してください。")
            .disabled(model.phase != .listing)
            .accessibilityIdentifier("branch-cleanup-include-gone")
            Spacer(minLength: 8)
            if model.isLoading || model.phase == .deleting { ProgressView().controlSize(.small) }
            Button {
                Task { await model.reload() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("読み直す")
            .accessibilityLabel("読み直す")
            .disabled(model.phase != .listing)
            .accessibilityIdentifier("branch-cleanup-reload")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - 候補

    @ViewBuilder
    private var candidates: some View {
        if model.listing == nil {
            if model.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if model.base == nil {
            Text("取り込み先を決められませんでした。上の「取り込み先」で選んでください。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("branch-cleanup-no-base")
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    sectionTitle(tr("消せるブランチ（\(model.deletable.count) 個）"))
                        .accessibilityIdentifier("branch-cleanup-deletable-title")
                    if model.deletable.isEmpty {
                        Text("消せるブランチはありません。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .accessibilityIdentifier("branch-cleanup-empty")
                    } else {
                        columnHeader
                        Divider()
                        ForEach(model.deletable, id: \.name) { candidate in
                            deletableRow(candidate)
                            Divider()
                            if model.selectedNeedingReview?.name == candidate.name {
                                reviewBox(candidate)
                                Divider()
                            }
                        }
                    }
                    if !model.skipped.isEmpty {
                        sectionTitle(tr("候補から外したもの（\(model.skipped.count) 個）"))
                            .padding(.top, 6)
                            .accessibilityIdentifier("branch-cleanup-skipped-title")
                        ForEach(model.skipped, id: \.name) { candidate in
                            skippedRow(candidate)
                            Divider()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 4)
    }

    private var columnHeader: some View {
        HStack(spacing: 10) {
            Toggle("すべて選ぶ", isOn: Binding(get: { model.allChecked }, set: { model.setAllChecked($0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .frame(width: Column.check, alignment: .leading)
                .disabled(model.phase != .listing)
                .accessibilityIdentifier("branch-cleanup-check-all")
            Text("名前").frame(width: Column.name, alignment: .leading)
            Text("先端").frame(width: Column.tip, alignment: .leading)
            Text("理由").frame(maxWidth: .infinity, alignment: .leading)
            Text("最後のコミット").frame(width: Column.date, alignment: .trailing)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }

    private func deletableRow(_ candidate: BranchCleanupCandidate) -> some View {
        let needsReview = candidate.verdict == .upstreamGone
        let isSelected = model.selected == candidate.name
        return HStack(spacing: 10) {
            Toggle(
                candidate.name,
                isOn: Binding(get: { model.checked.contains(candidate.name) }, set: { model.setChecked(candidate.name, $0) })
            )
            .toggleStyle(.checkbox)
            .labelsHidden()
            .frame(width: Column.check, alignment: .leading)
            .disabled(model.phase != .listing)
            .accessibilityIdentifier(BranchCleanupIdentifier.make("branch-cleanup-check-", candidate.name))
            Text(candidate.name)
                .font(Theme.monospaced)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(candidate.name)
                .frame(width: Column.name, alignment: .leading)
            Text(String(candidate.hash.prefix(7)))
                .font(Theme.monospaced)
                .foregroundStyle(Color.accentColor)
                .help(candidate.hash)
                .frame(width: Column.tip, alignment: .leading)
            HStack(spacing: 6) {
                Circle()
                    .fill(needsReview ? Color.orange : Color.green)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(BranchCleanupText.reason(candidate, base: model.baseName))
                    .font(.system(size: 12))
                    .foregroundStyle(needsReview ? Color.orange : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier(BranchCleanupIdentifier.make("branch-cleanup-reason-", candidate.name))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(BranchCleanupText.relative(candidate.lastCommitDate))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: Column.date, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(isSelected ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { model.selected = candidate.name }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(BranchCleanupIdentifier.make("branch-cleanup-row-", candidate.name))
    }

    /// 要確認のブランチを選んだときの説明と、確かめるための入口。
    private func reviewBox(_ candidate: BranchCleanupCandidate) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(tr("\(candidate.name) は、まとめて 1 個のコミットにして取り込まれた（squash）可能性があります。中身を確かめてから選んでください。"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("branch-cleanup-review-text")
            Button("Log で見る") { onShowLog(candidate.ref) }
                .accessibilityIdentifier("branch-cleanup-review-log")
            Button(tr("\(model.baseName) との差分")) {
                if let base = model.base { onCompare(base, candidate.ref) }
            }
            .accessibilityIdentifier("branch-cleanup-review-diff")
        }
        .controlSize(.small)
        .padding(.leading, 14 + Column.check + 10)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
        .background(Theme.panel)
    }

    private func skippedRow(_ candidate: BranchCleanupCandidate) -> some View {
        var reasonText = ""
        var path: String?
        if case .skipped(let reason) = candidate.verdict {
            reasonText = BranchCleanupText.skipReason(reason, base: model.baseName)
            if case .checkedOutElsewhere(let location) = reason { path = location }
        }
        return HStack(spacing: 10) {
            Toggle(candidate.name, isOn: .constant(false))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .frame(width: Column.check, alignment: .leading)
                .disabled(true)
                .accessibilityIdentifier(BranchCleanupIdentifier.make("branch-cleanup-skipped-check-", candidate.name))
            Text(candidate.name)
                .font(Theme.monospaced)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(candidate.name)
                .frame(width: Column.name, alignment: .leading)
            Group {
                if candidate.verdict == .skipped(.current) {
                    RefLabel(ref: CommitRef(kind: .head, name: "HEAD"))
                } else {
                    Color.clear.frame(height: 1)
                }
            }
            .frame(width: Column.tip, alignment: .leading)
            Text(reasonText)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(path ?? reasonText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(BranchCleanupIdentifier.make("branch-cleanup-skipped-", candidate.name))
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
    }

    // MARK: - 知らせ

    @ViewBuilder
    private var messages: some View {
        if model.noticeText != nil || model.errorText != nil {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if let noticeText = model.noticeText {
                    HistoryProblemText(text: noticeText)
                        .accessibilityIdentifier("branch-cleanup-notice")
                }
                if let errorText = model.errorText {
                    HistoryErrorBox(text: errorText)
                        .accessibilityIdentifier("branch-cleanup-error")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    // MARK: - 下の帯

    private var footer: some View {
        HStack(spacing: 10) {
            Group {
                if model.mirrorRemotes.isEmpty {
                    Text("削除するのは手元のブランチだけです。先端のハッシュを控えるので、あとで元に戻せます。")
                } else {
                    Text("削除するのは手元のブランチだけです。mirror のリモートがあるため、控えたコミットをリポジトリの中に残しません。約 2 週間たつと、元に戻せないことがあります。")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("branch-cleanup-footnote")
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("branch-cleanup-close")
            Button(tr("選んだ \(count: model.checkedCandidates.count) 個を削除…")) { confirmDelete() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canDelete)
                .accessibilityIdentifier("branch-cleanup-delete")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    /// 消す前の確認。消すブランチの名前を全部出す。取り込み先から辿れないものが入っていれば、2 段目の確認も出す。
    private func confirmDelete() {
        let targets = model.checkedCandidates
        guard !targets.isEmpty else { return }
        let names = targets.map(\.name).joined(separator: "\n")
        let mirrors = model.mirrorRemotes
        // mirror のリモートがあるときは「戻せます」と言い切らず、戻せなくなる場合を知らせる。
        let restoreNote = mirrors.isEmpty
            ? tr("手元のブランチだけを削除します。リモート側のブランチは残ります。削除したあと、この窓の「元に戻す」で戻せます。")
            : tr("手元のブランチだけを削除します。リモート側のブランチは残ります。") + "\n" + BranchCleanupText.mirrorNotice(mirrors)
        guard RefPrompts.confirm(
            title: tr("\(count: targets.count) 個のブランチを削除しますか？"),
            message: names + "\n\n" + restoreNote,
            actionTitle: tr("削除")
        ) else { return }
        let unmerged = targets.filter { $0.verdict == .upstreamGone }
        if !unmerged.isEmpty {
            guard RefPrompts.confirm(
                title: tr("\(count: unmerged.count) 個はマージされていません。強制的に削除しますか？"),
                message: unmerged.map(\.name).joined(separator: "\n") + "\n\n" + (
                    mirrors.isEmpty
                        ? tr("取り込み先から辿れないブランチです。まとめて 1 個のコミットにして取り込まれた可能性がありますが、確かめてはいません。先端のハッシュは控えるので、この窓の「元に戻す」で戻せます。")
                        : tr("取り込み先から辿れないブランチです。まとめて 1 個のコミットにして取り込まれた可能性がありますが、確かめてはいません。")
                            + "\n" + BranchCleanupText.mirrorNotice(mirrors)
                ),
                actionTitle: tr("強制的に削除")
            ) else { return }
        }
        Task { await model.deleteChecked() }
    }

    // MARK: - 消したあと

    private var doneContent: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    sectionTitle(tr("削除したブランチ（\(model.deletedRows.count) 個）"))
                        .accessibilityIdentifier("branch-cleanup-result-title")
                    HStack(spacing: 10) {
                        Text("名前").frame(width: Column.name + Column.check, alignment: .leading)
                        Text("削除する前の先端").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    Divider()
                    ForEach(model.deletedRows) { row in
                        deletedRow(row)
                        Divider()
                    }
                    doneSummary
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            messages
            Divider()
            doneFooter
        }
    }

    private func deletedRow(_ row: BranchCleanupModel.DeletedRow) -> some View {
        HStack(spacing: 10) {
            Text(row.name)
                .font(Theme.monospaced)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(row.name)
                .frame(width: Column.name + Column.check, alignment: .leading)
            Text(row.hash)
                .font(Theme.monospaced)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(BranchCleanupIdentifier.make("branch-cleanup-result-", row.name))
            if row.isRestored {
                Text("元に戻しました")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(BranchCleanupIdentifier.make("branch-cleanup-restored-", row.name))
            } else {
                // Revert の画面の「元に戻す」（Revert）とは英語が違うので、鍵を分ける。
                Button(tr("元に戻す", context: "ブランチ")) { Task { await model.restore(row.name) } }
                    .controlSize(.small)
                    .disabled(model.isRestoring)
                    .accessibilityIdentifier(BranchCleanupIdentifier.make("branch-cleanup-restore-", row.name))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
    }

    private var doneSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(model.doneSummary)
                    .font(.system(size: 12))
                    .accessibilityIdentifier("branch-cleanup-done")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("先端のハッシュは Terrapin が控えています。「元に戻す」は、同じ名前のブランチを同じコミットに作り直し、上流の設定も戻します。")
                Text(tr("控えの保存先: \(model.journalLocation)"))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("branch-cleanup-journal-location")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 15)
            if !model.mirrorRemotesAtDeletion.isEmpty {
                HistoryProblemText(text: BranchCleanupText.mirrorNotice(model.mirrorRemotesAtDeletion))
                    .padding(.leading, 15)
                    .accessibilityIdentifier("branch-cleanup-mirror-notice")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var doneFooter: some View {
        HStack(spacing: 10) {
            Button {
                Task { await model.restoreAll() }
            } label: {
                Label("すべて元に戻す", systemImage: "arrow.uturn.backward")
            }
            .disabled(!model.canRestoreAll)
            .accessibilityIdentifier("branch-cleanup-restore-all")
            Button("一覧をコピー") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.copyText, forType: .string)
            }
            .accessibilityIdentifier("branch-cleanup-copy")
            Spacer(minLength: 8)
            if model.isRestoring { ProgressView().controlSize(.small) }
            Button("閉じる") { onClose() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("branch-cleanup-close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}
