import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Rebase 画面の状態。
@Observable
final class RebaseWindowModel {
    private(set) var choices: [String] = []
    private(set) var currentBranch: String?
    /// 適用される順（古い順）の行。
    private(set) var rows: [RebaseEditorRow] = []
    private(set) var originalOrder: [String] = []
    /// 一覧から除いたマージコミットの数。
    private(set) var mergeCount = 0
    /// 対象のうち、すでに Push 済み（上流ブランチから辿れる）のコミットの数。上流が無く分からなければ nil。
    private(set) var pushedCount: Int?
    /// 一覧を読み込んだときの載せ替え先。
    private(set) var loadedUpstream: String?
    private(set) var isLoading = false
    private(set) var isRunning = false
    private(set) var completedText: String?
    private(set) var errorText: String?
    private(set) var hasOngoingOperation = false
    /// pre-rebase フックが「止める」ほどではない失敗をしたときの知らせ（Rebase は実行した）。
    private(set) var hookNotice: String?
    var upstream = ""
    /// `fixup!` / `squash!` で始まるコミットを、対象のコミットの後ろへ並べ替えてまとめる（git の --autosquash と同じ規則）。
    private(set) var autosquash = false
    /// autosquash を入れる前の行（切ったときに戻す）。
    private var rowsBeforeAutosquash: [RebaseEditorRow]?
    /// 実行する前の「競合しそうか」。nil は未調査か調べ中。
    private(set) var conflictPreview: MergePreview?
    /// 載せ替える範囲を指しているほかのブランチも一緒に動かす（`git rebase --update-refs`）。
    /// 初めの値は利用者の設定 `rebase.updateRefs`。使えない git（2.38 より前）では false のまま変えられない。
    var updateRefs = false
    /// `--update-refs` を使えるか。nil は確かめる前。
    private(set) var updateRefsAvailability: UpdateRefsAvailability?
    /// 一緒に動かす対象になるブランチ（載せ替える範囲を指している、ほかの手元のブランチ）。
    private(set) var stackedBranches: [StackedBranch] = []
    /// マージを保つ（`git rebase --rebase-merges`）。変えるときは `setRebaseMerges` を通す。
    /// 初めの値は利用者の設定 `rebase.rebaseMerges`（設定を読む git 2.41 以降だけ）。対象にマージが無いときは効かない（`keepsMerges`）。
    private(set) var rebaseMerges = false
    /// マージを保つときの一覧（マージの行も含め、親が子より先の順）。対象にマージが無ければ空。
    private(set) var mergeRows: [RebaseMergeRow] = []

    enum UpdateRefsAvailability: Equatable {
        case available
        /// git が古い（`--update-refs` は 2.38 から）。
        case gitTooOld(GitVersion)
        /// git のバージョンを読めなかった。
        case unknownVersion
    }

    let root: String
    private let runner: GitRunner
    private let logService: LogService
    private let operations: HistoryOperations
    private let queue: RepositoryQueue
    /// Rebase を始める前に実行するクライアント側フック（設定の「フック」タブで登録した pre-rebase）。
    private let hooks: ClientHookGate
    private let previewService: MergePreviewService
    /// 現在のブランチの上流（例: origin/main）。
    private var trackingBranch: String?
    private var loadGeneration = 0
    /// 履歴画面から開いたときの初めの指示。対象を最初に読み込んだときに 1 回だけ行に当てる。
    private var preset: LogRebasePreset?

    /// - Parameter preset: 履歴画面のショートカットメニュー（Squash・Reword）から開くときの初めの指示。nil なら今までどおり。
    /// - Parameter hookStorePath: フックの登録の保存先（Commit・Push と同じ。画面テストでは専用の場所）。
    init(
        root: String, runner: GitRunner, queue: RepositoryQueue, preset: LogRebasePreset? = nil,
        hookStorePath: String = HooksModel.storePath
    ) {
        self.root = root
        self.runner = runner
        self.logService = LogService(runner: runner)
        self.operations = HistoryOperations(root: root, runner: runner)
        self.queue = queue
        self.previewService = MergePreviewService(root: root, runner: runner)
        // フックは git と同じ環境（ログインシェルから引き継いだ PATH など）で動かす。
        self.hooks = ClientHookGate(storePath: hookStorePath, environment: runner.baseEnvironment)
        self.preset = preset
        if let preset { upstream = preset.upstream }
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    private var trimmedUpstream: String {
        upstream.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 入力欄の載せ替え先が、一覧を読み込んだときと違う。
    var isUpstreamChanged: Bool {
        loadedUpstream != trimmedUpstream
    }

    var problems: [String] {
        guard loadedUpstream != nil, !isLoading else { return [] }
        return RebaseEditor.problems(rows).map(\.message)
    }

    var canRun: Bool {
        !isRunning && !isLoading && loadedUpstream != nil && !isUpstreamChanged && RebaseEditor.problems(rows).isEmpty
    }

    /// 変わったら「競合しそうか」を調べ直す（画面の `.task(id:)` から。前の調べは取り消される）。
    /// 載せ替え先と、Drop 以外の行の並び。一覧が読み込まれていない・載せ替え先を変えて読み直していない間は空。
    var conflictPreviewKey: [String] {
        // マージを保つときは、マージを順に当てる見込みを作れないので調べない。
        guard let target = loadedUpstream, !isLoading, !isRunning, !isUpstreamChanged, !keepsMerges else { return [] }
        let applied = rows.filter { $0.choice != .drop }.map(\.id)
        guard !applied.isEmpty else { return [] }
        return [target] + applied
    }

    /// 一覧の行を上から順に載せ替え先へ当てたら競合しそうかを、作業ツリーと索引に触れずに調べる（`git merge-tree`）。
    /// 最初に競合しそうなコミットまで。Squash・Fixup・Reword・Edit も、当てる変更は Pick と同じなので同じに扱う。
    /// 読むだけなので書き込みの順番待ちは通さない（`MergePreviewService` の説明）。
    @MainActor
    func refreshConflictPreview() async {
        conflictPreview = nil
        let key = conflictPreviewKey
        guard let target = key.first else { return }
        let result = await previewService.rebase(onto: target, commits: Array(key.dropFirst()))
        guard !Task.isCancelled else { return }
        ConflictPreviewLog.record(result, screen: "rebase")
        conflictPreview = result
    }

    var canUpdateRefs: Bool { updateRefsAvailability == .available }

    /// `--update-refs` を使えないときに、選択肢の横に出す理由。使えるとき・確かめる前は nil。
    var updateRefsUnavailableText: String? {
        switch updateRefsAvailability {
        case .available, nil:
            return nil
        case .gitTooOld(let version):
            let needed = GitFeature.rebaseUpdateRefs.minimumVersion
            let neededText = "\(needed.major).\(needed.minor)"
            return tr("git \(neededText) 以降で使えます（いまの git は \(version.description)）。")
        case .unknownVersion:
            return tr("git のバージョンを読めなかったため、使えません。")
        }
    }

    /// 実行するときに一緒に動かすブランチ（選択肢が入っているときだけ）。
    var branchesToMove: [StackedBranch] {
        canUpdateRefs && updateRefs ? stackedBranches : []
    }

    /// 選択肢の下に出す、一緒に動くブランチの説明。対象を読み込む前は nil。
    var stackedBranchesText: String? {
        guard canUpdateRefs, loadedUpstream != nil, !isLoading, !rows.isEmpty else { return nil }
        let names = stackedBranches.map(\.name).joined(separator: ", ")
        if updateRefs {
            return stackedBranches.isEmpty ? tr("一緒に動かすブランチはありません。") : tr("一緒に動かすブランチ: \(names)")
        }
        return stackedBranches.isEmpty ? nil : tr("載せ替える範囲を指しているブランチ（動かしません）: \(names)")
    }

    /// 並べ替えや Pick 以外の指定があり、対話式の指示で実行する。マージを保つときは使わない（git の指示の一覧のまま）。
    var usesPlan: Bool {
        !keepsMerges && !RebaseEditor.isUnchanged(rows, originalOrder: originalOrder)
    }

    /// マージを保って実行する（選んでいて、対象にマージがある）。
    var keepsMerges: Bool { rebaseMerges && mergeCount > 0 }

    /// 「マージを保つ」を切り替えられるか（対象を読み込んであり、マージがある）。
    var canChangeRebaseMerges: Bool {
        loadedUpstream != nil && !isLoading && !isRunning && mergeCount > 0
    }

    /// 入れると行の指定（並べ替え・扱い・autosquash）が元に戻るか（入れる前に確かめる）。
    var rebaseMergesResetsEdits: Bool {
        !rebaseMerges && !RebaseEditor.isUnchanged(rows, originalOrder: originalOrder)
    }

    /// マージを保つ・保たないを切り替える。入れたら行の指定を読み込んだときに戻す（マージを保つときは行を変えられない）。
    func setRebaseMerges(_ enabled: Bool) {
        guard enabled != rebaseMerges else { return }
        rebaseMerges = enabled
        if enabled { resetEdits() }
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        errorText = nil
        do {
            let branches = try await logService.branches(root: root)
            let tags = try await operations.tags()
            currentBranch = branches.current
            choices = HistoryDisplay.mergeSources(branches: branches, tagNames: tags.map(\.name))
            trackingBranch = branches.local.first(where: { $0.name == branches.current })?.upstream
        } catch {
            errorText = HistoryText.describe(error)
        }
        let version = await loadUpdateRefsAvailability()
        await loadRebaseMergesDefault(version: version)
        if trimmedUpstream.isEmpty, let trackingBranch {
            upstream = trackingBranch
        }
        if !trimmedUpstream.isEmpty {
            await loadCommits()
        }
    }

    /// `--update-refs` を使える git かを確かめ、使えるなら利用者の設定（`rebase.updateRefs`）を選択肢の初めの値にする。
    /// 画面を開いたときに 1 回だけ（確かめた後は、利用者が変えた選択を上書きしない）。
    /// - Returns: 読めた git のバージョン（2 回目以降と、読めなかったときは nil）。
    @MainActor
    @discardableResult
    private func loadUpdateRefsAvailability() async -> GitVersion? {
        guard updateRefsAvailability == nil else { return nil }
        let version: GitVersion
        do {
            version = try await GitConfigService(runner: runner).gitVersion(in: root)
        } catch {
            // バージョンが分からないまま --update-refs を付けると、古い git では Rebase そのものが失敗する。使えない扱いにして理由を出す。
            updateRefsAvailability = .unknownVersion
            Log.host.error("rebase --update-refs unavailable: \(String(describing: error), privacy: .public)")
            return nil
        }
        guard version.supports(.rebaseUpdateRefs) else {
            updateRefsAvailability = .gitTooOld(version)
            Log.host.notice("rebase --update-refs unavailable: git \(version.description, privacy: .public)")
            return version
        }
        updateRefsAvailability = .available
        do {
            updateRefs = try await operations.rebaseUpdateRefsConfigured()
        } catch {
            // 設定を読めないときは、切のまま始める。読めなかった理由は、ほかのエラーが出ていなければエラーの欄に出す。
            Log.host.error("rebase.updateRefs not read: \(String(describing: error), privacy: .public)")
            if errorText == nil { errorText = HistoryText.describe(error) }
        }
        return version
    }

    /// 利用者の設定 `rebase.rebaseMerges` を「マージを保つ」の初めの値にする（`--update-refs` と同じ作り）。
    /// 設定を読むのは git 2.41 から。それより前の git は設定に従わないので、切のまま始める（画面と git の動きをそろえる）。
    /// 実行するときは入・切のどちらも明示する（`--no-rebase-merges` はそれより前の git でも受け付ける）。
    @MainActor
    private func loadRebaseMergesDefault(version: GitVersion?) async {
        guard let version, version.supports(.rebaseMergesConfig) else { return }
        do {
            rebaseMerges = try await operations.rebaseMergesConfigured()
        } catch {
            // 設定を読めないときは、切のまま始める。読めなかった理由は、ほかのエラーが出ていなければエラーの欄に出す。
            Log.host.error("rebase.rebaseMerges not read: \(String(describing: error), privacy: .public)")
            if errorText == nil { errorText = HistoryText.describe(error) }
        }
    }

    /// 載せ替え先から、対象のコミット（`upstream..HEAD`）を読み込む。
    @MainActor
    func loadCommits() async {
        let target = trimmedUpstream
        guard !target.isEmpty else { return }
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        errorText = nil
        do {
            let commits = try await logService.commits(root: root, query: LogQuery(scope: .ref(target + "..HEAD")))
            let pushed = try await countPushed(commits)
            // 使えない git でも一覧は git の読み取りだけで作れるが、動かせないブランチを並べても意味が無いので読まない。
            var stacked: [StackedBranch] = []
            if canUpdateRefs { stacked = try await operations.stackedBranches(upstream: target) }
            // マージがあるときだけ、マージを保つときの一覧の並びを読む（表示だけに使う）。
            var merged: [RebaseMergeRow] = []
            if RebaseEditor.mergeCount(newestFirst: commits) > 0 {
                let order = try await operations.rebaseTopologicalOrder(upstream: target)
                merged = RebaseEditor.mergeRows(commits, order: order, head: order.last)
            }
            guard generation == loadGeneration else { return }
            stackedBranches = stacked
            mergeRows = merged
            rows = RebaseEditor.rows(newestFirst: commits)
            originalOrder = rows.map(\.id)
            rowsBeforeAutosquash = nil
            if autosquash {
                rowsBeforeAutosquash = rows
                rows = RebaseEditor.autosquashed(rows)
            }
            mergeCount = RebaseEditor.mergeCount(newestFirst: commits)
            pushedCount = pushed
            loadedUpstream = target
            applyPresetIfNeeded(upstream: target)
        } catch {
            guard generation == loadGeneration else { return }
            rows = []
            originalOrder = []
            stackedBranches = []
            mergeRows = []
            mergeCount = 0
            pushedCount = nil
            loadedUpstream = nil
            errorText = HistoryText.describe(error)
        }
        isLoading = false
    }

    /// 履歴画面からの初めの指示を、その載せ替え先で読み込んだ行に 1 回だけ当てる。
    /// 指示のコミットが行に無い（現在のブランチに含まれない）ときは、その旨をエラー欄に出す。
    @MainActor
    private func applyPresetIfNeeded(upstream target: String) {
        guard let preset, preset.upstream == target else { return }
        self.preset = nil
        let applied = preset.applied(to: rows)
        rows = applied.rows
        // 履歴画面で選んだ行の指定（Reword・Squash）を活かすため、設定でマージを保つ初めの値になっていても切る。
        if !RebaseEditor.isUnchanged(rows, originalOrder: originalOrder) { rebaseMerges = false }
        if !applied.missing.isEmpty {
            let hashes = applied.missing.map { HistoryDisplay.shortHash($0) }.joined(separator: ", ")
            errorText = tr("履歴画面で選んだコミット（\(hashes)）は、現在のブランチの載せ替えの対象にありません。現在のブランチを確かめてください。")
        }
    }

    /// 対象のうち、上流ブランチにすでにあるコミットの数。上流が無ければ nil。
    @MainActor
    private func countPushed(_ commits: [Commit]) async throws -> Int? {
        guard let trackingBranch else { return nil }
        let unpushed = try await logService.commits(root: root, query: LogQuery(scope: .ref(trackingBranch + "..HEAD")))
        let unpushedHashes = Set(unpushed.map(\.hash))
        return commits.filter { !unpushedHashes.contains($0.hash) }.count
    }

    // MARK: - 行の編集

    func setChoice(_ choice: RebaseChoice, for id: String) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].choice = choice
    }

    func message(for id: String) -> String {
        rows.first(where: { $0.id == id })?.message ?? ""
    }

    func setMessage(_ text: String, for id: String) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].message = text
    }

    func canMove(_ id: String, by offset: Int) -> Bool {
        RebaseEditor.canMove(rows, id: id, by: offset)
    }

    func move(_ id: String, by offset: Int) {
        rows = RebaseEditor.moved(rows, id: id, by: offset)
    }

    /// autosquash を入れる・切る。入れると、いまの行に git の --autosquash と同じ並べ替えをする。
    /// 切ると、入れる前の行（並びと扱い）に戻す。
    func setAutosquash(_ enabled: Bool) {
        guard enabled != autosquash else { return }
        autosquash = enabled
        if enabled {
            rowsBeforeAutosquash = rows
            rows = RebaseEditor.autosquashed(rows)
        } else if let before = rowsBeforeAutosquash {
            rows = before
            rowsBeforeAutosquash = nil
        }
    }

    /// autosquash で並びか扱いが変わった行の数。
    var autosquashedCount: Int {
        guard autosquash, let before = rowsBeforeAutosquash else { return 0 }
        let byID = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0.choice) })
        return rows.filter { byID[$0.id] != $0.choice }.count
    }

    /// 並びと扱いを読み込んだときに戻す。
    func resetEdits() {
        autosquash = false
        rowsBeforeAutosquash = nil
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        rows = originalOrder.compactMap { id in
            guard let row = byID[id] else { return nil }
            return RebaseEditorRow(id: row.id, shortHash: row.shortHash, subject: row.subject, originalMessage: row.originalMessage)
        }
    }

    // MARK: - 実行

    /// 実行前の確認に出す説明。
    var confirmationText: String {
        var lines: [String] = []
        let target = loadedUpstream ?? trimmedUpstream
        lines.append(tr("\(rows.count) 件のコミットを \(target) の上に載せ替えます。"))
        if usesPlan {
            lines.append(tr("指定: ") + RebaseEditor.summary(rows) + tr("（並べ替えを含む場合があります）"))
        }
        if keepsMerges {
            lines.append("")
            lines.append(tr("マージ \(count: mergeCount) 件を作り直します。そのマージで解決した競合は、もう一度解決が要ることがあります。"))
        }
        if !branchesToMove.isEmpty {
            let names = branchesToMove.map(\.name).joined(separator: ", ")
            lines.append("")
            lines.append(tr("次のブランチも一緒に動かします: \(names)"))
            lines.append(tr("これらのブランチも書き換わります。Push 済みなら、それぞれ強制 Push（Force with lease）が必要になります。"))
        }
        if let pushedCount {
            if pushedCount > 0 {
                lines.append("")
                lines.append(tr("このうち \(count: pushedCount) 件はすでに Push 済みです。書き換えた後に Push するには、強制 Push（Force with lease）が必要になります。他の人と共有しているブランチでは使わないでください。"))
            }
        } else {
            lines.append("")
            lines.append(tr("上流ブランチが設定されていないため、Push 済みかどうかを確かめられません。Push 済みのコミットを書き換えた場合、Push するには強制 Push（Force with lease）が必要になります。"))
        }
        return lines.joined(separator: "\n")
    }

    /// - Returns: 競合や Edit で止まり、進行中の操作の画面を開くべきなら true。
    @MainActor
    func run() async -> Bool {
        guard canRun, let target = loadedUpstream else { return false }
        isRunning = true
        errorText = nil
        completedText = nil
        hasOngoingOperation = false
        hookNotice = nil
        // pre-rebase フック（TortoiseGit と同じく、Rebase を始める前に 1 回）。載せ替え先と載せ替えるブランチは
        // メッセージのファイルに 1 行ずつ書いて渡す（ClientHookRebase）。「止める」フックが失敗したら、Rebase を始めない。
        do {
            let report = try await hooks.run(
                .preRebase, repositoryRoot: root, files: [],
                message: ClientHookRebase.message(upstream: target, branch: currentBranch)
            )
            hookNotice = report.failureSummary
        } catch {
            errorText = HistoryText.describe(error)
            isRunning = false
            return false
        }
        let operations = self.operations
        // 使える git では、入・切のどちらも明示する（利用者の設定 rebase.updateRefs ではなく、画面の選択どおりに動かす）。
        // 使えない git には何も付けない（2.38 より前はこの指定を知らず、付けると失敗する）。
        let updateRefs: Bool? = canUpdateRefs ? self.updateRefs : nil
        // マージを保つかも、入・切のどちらも明示する（利用者の設定 rebase.rebaseMerges ではなく、画面の選択どおりに動かす）。
        let keepMerges = keepsMerges
        var plan: RebasePlan? = usesPlan ? RebaseEditor.plan(rows, upstream: target) : nil
        plan?.updateRefs = updateRefs
        var needsConflictWindow = false
        do {
            // 直前の操作を取り消せるように、前後の位置を控える（Undo Last Operation）。控えの失敗では操作を止めない。
            let recorder = OperationRecorder.forApp(root: root, runner: runner)
            let result: HistoryResult
            if let plan {
                result = try await queue.write(root: root) {
                    try await recorder.record(.rebase(upstream: target)) { try await operations.rebase(plan: plan) }
                }
            } else {
                result = try await queue.write(root: root) {
                    try await recorder.record(.rebase(upstream: target)) {
                        try await operations.rebase(
                            upstream: target, options: .init(rebaseMerges: keepMerges, updateRefs: updateRefs)
                        )
                    }
                }
            }
            switch result {
            case .completed:
                completedText = tr("Rebase が完了しました。")
            case .conflicted, .paused:
                needsConflictWindow = true
            }
        } catch {
            errorText = HistoryText.describe(error)
            hasOngoingOperation = await HistoryOngoing.exists(operations)
        }
        isRunning = false
        if completedText != nil {
            // 載せ替えた後の一覧に読み直す（完了の表示は残す）。
            let done = completedText
            await loadCommits()
            completedText = done
        }
        return needsConflictWindow
    }
}

struct RebaseWindowView: View {
    @Bindable var model: RebaseWindowModel
    let onClose: () -> Void
    let onConflicts: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HistoryHeader(
                title: "Rebase — \(model.repositoryName)",
                subtitle: tr("現在のブランチ（\(model.currentBranch ?? "detached HEAD")）のコミットを、載せ替え先の上に順に適用し直します。")
            )
            Divider()
            RebaseUpstreamBar(model: model)
            Divider()
            RebaseAutosquashBar(model: model)
            Divider()
            RebaseUpdateRefsBar(model: model)
            Divider()
            RebaseMergesBar(model: model)
            Divider()
            RebaseRowList(model: model)
            Divider()
            RebaseMessages(model: model)
            footer
        }
        .task { await model.load() }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.hasOngoingOperation {
                Button("進行中の操作を開く") { onConflicts() }
            }
            Button("指定を元に戻す") { model.resetEdits() }
                .disabled(!model.usesPlan || model.isRunning || model.keepsMerges)
            Spacer()
            if model.isRunning {
                ProgressView().controlSize(.small)
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
            Button("Rebase") { confirmAndRun() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canRun)
                .accessibilityIdentifier("rebase-run")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func confirmAndRun() {
        let confirmed = HistoryAlerts.confirm(
            message: tr("Rebase を実行しますか？"), informative: model.confirmationText, confirmTitle: "Rebase"
        )
        guard confirmed else { return }
        Task {
            guard await model.run() else { return }
            onConflicts()
            onClose()
        }
    }
}

/// 載せ替え先の入力と、一覧の読み込み。
private struct RebaseUpstreamBar: View {
    @Bindable var model: RebaseWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HistorySectionTitle(text: tr("載せ替え先（upstream）"))
            HStack(spacing: 8) {
                RefChoiceField(text: $model.upstream, choices: model.choices, placeholder: tr("ブランチ・タグ・コミット"), identifier: "rebase-upstream") {
                    Task { await model.loadCommits() }
                }
                Button("対象を読み込む") {
                    Task { await model.loadCommits() }
                }
                .disabled(model.isLoading)
                .accessibilityIdentifier("rebase-load")
            }
            if model.isUpstreamChanged && model.loadedUpstream != nil {
                HistoryProblemText(text: tr("載せ替え先を変えました。「対象を読み込む」で一覧を読み直してください。"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// autosquash の切り替え。
private struct RebaseAutosquashBar: View {
    @Bindable var model: RebaseWindowModel

    var body: some View {
        HStack(spacing: 10) {
            Toggle(
                "autosquash（「fixup! 」「squash! 」で始まるコミットを、対象のコミットの後ろへ並べ替えてまとめる）",
                isOn: Binding(get: { model.autosquash }, set: { model.setAutosquash($0) })
            )
            .disabled(model.isRunning || model.isLoading || model.keepsMerges)
            .accessibilityIdentifier("rebase-autosquash")
            Spacer(minLength: 8)
            if model.autosquash {
                Text(model.autosquashedCount == 0 ? tr("まとめるコミットはありません") : tr("\(count: model.autosquashedCount) 件をまとめます"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("rebase-autosquash-count")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

/// 上に積んだブランチも一緒に動かす（`--update-refs`）の切り替えと、動くブランチの一覧。
private struct RebaseUpdateRefsBar: View {
    @Bindable var model: RebaseWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Toggle("この上に作ったブランチも動かす（--update-refs）", isOn: $model.updateRefs)
                    .disabled(!model.canUpdateRefs || model.isRunning || model.isLoading)
                    .help("載せ替えるコミットを指しているほかのブランチを、載せ替えた後のコミットへ一緒に動かします。")
                    .accessibilityIdentifier("rebase-update-refs")
                Spacer(minLength: 8)
                if let reason = model.updateRefsUnavailableText {
                    Text(reason)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("rebase-update-refs-unavailable")
                }
            }
            if let text = model.stackedBranchesText {
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .help(text)
                    .accessibilityIdentifier("rebase-update-refs-branches")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

/// マージを保つ（`--rebase-merges`）の切り替え。対象にマージが無いときは押せない。
private struct RebaseMergesBar: View {
    @Bindable var model: RebaseWindowModel

    var body: some View {
        HStack(spacing: 10) {
            Toggle(
                "マージを保つ（--rebase-merges。ブランチの分かれ目と合流を作り直す）",
                isOn: Binding(get: { model.keepsMerges }, set: { change(to: $0) })
            )
            .disabled(!model.canChangeRebaseMerges)
            .help(helpText)
            .accessibilityIdentifier("rebase-rebase-merges")
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var helpText: String {
        if model.loadedUpstream != nil, !model.isLoading, model.mergeCount == 0 {
            return tr("対象にマージコミットがありません。")
        }
        return tr("載せ替えるコミットの中のマージを作り直して、ブランチの分かれ目と合流の形を保ちます。")
    }

    private func change(to enabled: Bool) {
        // 行の指定を変えていたら、元に戻ることを確かめてから入れる。
        if enabled, model.rebaseMergesResetsEdits {
            let confirmed = HistoryAlerts.confirm(
                message: tr("行の指定は元に戻ります。"),
                informative: tr("マージを保つときは、並べ替えと扱いの変更はできません。上の順に作り直します。"),
                confirmTitle: tr("マージを保つ")
            )
            guard confirmed else { return }
        }
        model.setRebaseMerges(enabled)
    }
}

/// マージを保つときの一覧の 1 行。扱いは変えられないので、ポップアップと上下のボタンは出さない。
private struct RebaseMergeRowView: View {
    let row: RebaseMergeRow
    let position: Int

    var body: some View {
        HStack(spacing: 8) {
            Text("\(position)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
            Text(row.isMerge ? "Merge" : RebaseChoice.pick.title)
                .foregroundStyle(.secondary)
                .frame(width: 104, alignment: .leading)
            if row.isOnMergedBranch {
                Text("└")
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 12)
            }
            Text(row.shortHash)
                .font(Theme.monospaced)
                .foregroundStyle(.secondary)
            Text(row.subject)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

/// 対象のコミットの一覧（上から順に適用される）。
private struct RebaseRowList: View {
    @Bindable var model: RebaseWindowModel

    var body: some View {
        Group {
            if model.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.loadedUpstream == nil {
                placeholder(tr("載せ替え先を選ぶと、対象のコミットが適用される順（古い順）に表示されます。"))
            } else if model.rows.isEmpty {
                placeholder(tr("載せ替えるコミットはありません（現在のブランチは載せ替え先に含まれています）。"))
            } else if model.keepsMerges {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(model.mergeRows.enumerated()), id: \.element.id) { index, row in
                            RebaseMergeRowView(row: row, position: index + 1)
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier(row.isMerge ? "rebase-row-merge-\(row.id)" : "rebase-row-\(row.id)")
                            Divider()
                        }
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                            rowView(row, position: index + 1)
                            Divider()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func rowView(_ row: RebaseEditorRow, position: Int) -> some View {
        let id = row.id
        return RebaseRowView(
            row: row,
            position: position,
            canMoveUp: model.canMove(id, by: -1),
            canMoveDown: model.canMove(id, by: 1),
            onChoice: { model.setChoice($0, for: id) },
            onMove: { model.move(id, by: $0) },
            message: Binding(get: { model.message(for: id) }, set: { model.setMessage($0, for: id) })
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rebase-row-\(id)")
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RebaseRowView: View {
    let row: RebaseEditorRow
    let position: Int
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onChoice: (RebaseChoice) -> Void
    let onMove: (Int) -> Void
    let message: Binding<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("\(position)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, alignment: .trailing)
                Picker("扱い", selection: Binding(get: { row.choice }, set: onChoice)) {
                    ForEach(RebaseChoice.allCases, id: \.self) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 104)
                .help(row.choice.explanation)
                .accessibilityIdentifier("rebase-choice-\(row.id)")
                Text(row.shortHash)
                    .font(Theme.monospaced)
                    .foregroundStyle(.secondary)
                Text(row.subject)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(row.choice == .drop ? Color.secondary : Color.primary)
                Spacer(minLength: 8)
                Button {
                    onMove(-1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .help("上へ（先に適用する）")
                .disabled(!canMoveUp)
                .accessibilityIdentifier("rebase-move-up-\(row.id)")
                Button {
                    onMove(1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .help("下へ（後に適用する）")
                .disabled(!canMoveDown)
                .accessibilityIdentifier("rebase-move-down-\(row.id)")
            }
            if row.choice == .reword {
                HistoryTextEditor(text: message, placeholder: tr("新しいメッセージ"), height: 72)
                    .padding(.leading, 34)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

/// 一覧の下の注記・検証の結果・エラー。
private struct RebaseMessages: View {
    @Bindable var model: RebaseWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.keepsMerges {
                Text("マージを保つときは、並べ替えと扱いの変更はできません。上の順に作り直します。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(tr("マージ \(count: model.mergeCount) 件を作り直します。そのマージで解決した競合は、もう一度解決が要ることがあります。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rebase-rebase-merges-notice")
            } else {
                Text("上の行から順に適用されます。Squash / Fixup は 1 つ上の行のコミットにまとめます。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if model.mergeCount > 0 && !model.keepsMerges {
                Text(tr("マージコミット \(count: model.mergeCount) 件は一覧に含めていません（Rebase すると、マージせずに直線の履歴になります）。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if let pushed = model.pushedCount, pushed > 0, !model.rows.isEmpty {
                HistoryProblemText(text: tr("\(count: pushed) 件はすでに Push 済みです。書き換えると、Push に強制 Push（Force with lease）が必要になります。"))
            }
            ConflictPreviewLine(preview: model.conflictPreview, identifierPrefix: "rebase", sequential: true)
            ForEach(model.problems, id: \.self) { problem in
                HistoryProblemText(text: problem)
            }
            if let completed = model.completedText {
                HistoryDoneText(text: completed)
            }
            if let hookNotice = model.hookNotice {
                HistoryProblemText(text: hookNotice)
                    .accessibilityIdentifier("rebase-hook-notice")
            }
            if let errorText = model.errorText {
                HistoryErrorBox(text: errorText)
                    .accessibilityIdentifier("rebase-error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .task(id: model.conflictPreviewKey) { await model.refreshConflictPreview() }
    }
}
