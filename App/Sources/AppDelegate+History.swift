import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 履歴を作り替える操作（Merge・Rebase・Cherry-pick・Revert Commit・Reset・Reflog・競合の解決）の画面を開く処理。
extension AppDelegate {
    // MARK: - Merge

    func showMerge(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        showMerge(root: context.root, runner: context.runner)
    }

    func showMerge(root: String, runner: GitRunner) {
        let name = (root as NSString).lastPathComponent
        let model = MergeWindowModel(root: root, runner: runner, queue: writeQueue)
        dialogs.show(
            key: "merge:\(root)", title: "Merge — \(name)",
            size: NSSize(width: 640, height: 520), minSize: NSSize(width: 520, height: 400)
        ) { close in
            MergeWindowView(model: model, onClose: close, onConflicts: { [weak self] in
                self?.showConflicts(root: root, runner: runner)
            })
        }
        Log.host.notice("merge window opened")
    }

    // MARK: - Rebase

    func showRebase(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        showRebase(root: context.root, runner: context.runner)
    }

    /// - Parameter preset: 履歴画面のショートカットメニュー（Squash・Reword）から開くときの、載せ替え先と行の扱いの初めの指示。
    ///   同じリポジトリの Rebase 画面がすでに開いていれば、その画面を前に出すだけで指示は使わない。
    func showRebase(root: String, runner: GitRunner, preset: LogRebasePreset? = nil) {
        let name = (root as NSString).lastPathComponent
        let model = RebaseWindowModel(root: root, runner: runner, queue: writeQueue, preset: preset)
        dialogs.show(
            key: "rebase:\(root)", title: "Rebase — \(name)",
            size: NSSize(width: 860, height: 620), minSize: NSSize(width: 620, height: 440)
        ) { close in
            RebaseWindowView(model: model, onClose: close, onConflicts: { [weak self] in
                self?.showConflicts(root: root, runner: runner)
            })
        }
        Log.host.notice("rebase window opened")
    }

    // MARK: - Reset

    func showReset(root: String, runner: GitRunner, commit: Commit) {
        showReset(root: root, runner: runner, hash: commit.hash, subject: commit.subject)
    }

    /// - Parameter subject: 件名。nil なら画面を開いてから読み込む。
    func showReset(root: String, runner: GitRunner, hash: String, subject: String?) {
        let name = (root as NSString).lastPathComponent
        let model = ResetWindowModel(root: root, runner: runner, queue: writeQueue, hash: hash, subject: subject)
        dialogs.show(
            key: "reset:\(root):\(hash)", title: "Reset — \(name)",
            size: NSSize(width: 580, height: 480), minSize: NSSize(width: 460, height: 380)
        ) { close in
            ResetWindowView(model: model, onClose: close)
        }
        Log.host.notice("reset window opened")
    }

    // MARK: - Cherry-pick / Revert Commit

    /// - Parameter commits: 取り込むコミットのハッシュ（この順に処理する）。
    func showCherryPick(root: String, runner: GitRunner, commits: [String]) {
        showPickRevert(.cherryPick, root: root, runner: runner, commits: commits)
        Log.host.notice("cherry-pick window opened")
    }

    /// - Parameter commits: 打ち消すコミットのハッシュ（この順に処理する）。
    func showRevertCommit(root: String, runner: GitRunner, commits: [String]) {
        showPickRevert(.revert, root: root, runner: runner, commits: commits)
        Log.host.notice("revert-commit window opened")
    }

    private func showPickRevert(_ kind: PickRevertKind, root: String, runner: GitRunner, commits: [String]) {
        let name = (root as NSString).lastPathComponent
        let model = PickRevertWindowModel(kind: kind, root: root, runner: runner, queue: writeQueue, hashes: commits)
        dialogs.show(
            key: "\(kind.rawValue):\(root):\(commits.joined(separator: ","))", title: "\(kind.rawValue) — \(name)",
            size: NSSize(width: 640, height: 460), minSize: NSSize(width: 480, height: 340)
        ) { close in
            PickRevertWindowView(model: model, onClose: close, onConflicts: { [weak self] in
                self?.showConflicts(root: root, runner: runner)
            })
        }
    }

    // MARK: - Reflog

    /// - Parameter onCreateBranch: 「ここからブランチを作成...」が選ばれたとき（引数はハッシュ）。nil なら名前を聞いてその場で作る。
    func showReflog(for request: ActionRequest, onCreateBranch: ((String) -> Void)? = nil) {
        guard let context = repositoryContext(for: request) else { return }
        showReflog(root: context.root, runner: context.runner, onCreateBranch: onCreateBranch)
    }

    func showReflog(root: String, runner: GitRunner, onCreateBranch: ((String) -> Void)? = nil) {
        let name = (root as NSString).lastPathComponent
        let model = ReflogWindowModel(root: root, runner: runner)
        let queue = writeQueue
        let createBranch: (String) -> Void = onCreateBranch ?? { hash in
            // 履歴画面の「このコミットからブランチを作成...」と同じく、名前を聞いて作る（作ったブランチには切り替えない）。
            Task { @MainActor in
                let found: [Commit]
                do {
                    found = try await LogService(runner: runner).commits(root: root, query: LogQuery(scope: .ref(hash), maxCount: 1))
                } catch {
                    HistoryAlerts.showError(title: tr("ブランチを作成できませんでした"), text: CommitWindowModel.describe(error))
                    return
                }
                guard let commit = found.first else {
                    HistoryAlerts.showError(
                        title: tr("ブランチを作成できませんでした"), text: tr("「\(hash)」に当たるコミットが見つかりません。")
                    )
                    return
                }
                await LogCommitActions.createBranch(at: commit, root: root, runner: runner, queue: queue, onCreated: {})
            }
        }
        dialogs.show(
            key: "reflog:\(root)", title: "Reflog — \(name)",
            size: NSSize(width: 820, height: 560), minSize: NSSize(width: 560, height: 320)
        ) { _ in
            ReflogWindowView(
                model: model,
                onReset: { [weak self] hash, _ in
                    self?.showReset(root: root, runner: runner, hash: hash, subject: nil)
                },
                onCreateBranch: createBranch,
                onSwitch: { [weak self] hash in
                    // 切り替えの確認と、未コミットの変更があったときの案内は Switch / Checkout 画面に任せる。
                    self?.showSwitch(root: root, runner: runner, commit: hash)
                },
                onSwitchBranch: { [weak self] branch in
                    self?.showSwitch(root: root, runner: runner, ref: SwitchRefChoice(kind: .localBranch, name: branch).switchItemID)
                }
            )
        }
        Log.host.notice("reflog window opened")
    }

    // MARK: - Undo

    /// Terrapin で行った直前の操作を、確かめてから取り消す画面（Undo Last Operation）。
    func showUndo(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let runner = context.runner
        let name = (root as NSString).lastPathComponent
        let model = UndoWindowModel(root: root, runner: runner, queue: writeQueue, journal: .forApp)
        dialogs.show(
            key: "undo:\(root)", title: "Undo Last Operation — \(name)",
            size: NSSize(width: 620, height: 572), minSize: NSSize(width: 520, height: 400)
        ) { close in
            UndoWindowView(model: model, onClose: close, onOpenReflog: { [weak self] in
                self?.showReflog(root: root, runner: runner)
            })
        }
        Log.host.notice("undo window opened")
    }

    // MARK: - 進行中の操作と競合

    func showConflicts(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        showConflicts(root: context.root, runner: context.runner)
    }

    func showConflicts(root: String, runner: GitRunner) {
        let name = (root as NSString).lastPathComponent
        let model = ConflictsWindowModel(root: root, runner: runner, queue: writeQueue)
        let key = "conflicts:\(root)"
        dialogs.show(
            key: key, title: tr("進行中の操作 — \(name)"),
            size: NSSize(width: 860, height: 520), minSize: NSSize(width: 620, height: 360)
        ) { close in
            ConflictsWindowView(
                model: model, onClose: close,
                onTitleChange: { [weak self] title in
                    self?.dialogs.setTitle(key: key, title: title)
                },
                onOpenMergeEditor: { [weak self] path in
                    // 解決したら、競合の一覧と状態を読み直す。
                    self?.showMergeEditor(root: root, runner: runner, path: path, onResolved: {
                        Task { await model.load() }
                    })
                }
            )
        }
        Log.host.notice("conflicts window opened")
    }

    // MARK: - 履歴画面のショートカットメニュー

    /// 履歴画面（`LogWindowModel.onAction`）から呼ぶ。
    /// - Parameters:
    ///   - onCreateBranch: 「このコミットからブランチを作成...」が選ばれたとき（引数はハッシュ）。nil なら名前を聞いてその場で作る。
    ///   - request: 開いたときの依頼。Switch・タグ・パッチ・Repo-browser の画面を開くのに使う。nil ならそれらはログに残すだけ。
    ///   - onChanged: この画面から直接リポジトリを書き換えたあとに呼ぶ（履歴の読み直し）。
    func handleLogAction(
        _ action: LogAction, commit: Commit, root: String, runner: GitRunner, onCreateBranch: ((String) -> Void)? = nil,
        request: ActionRequest? = nil, onChanged: (() -> Void)? = nil
    ) {
        switch action {
        case .checkout:
            // 切り替えの確認と、未コミットの変更があったときの案内は Switch / Checkout 画面に任せる。
            guard let request else { return logMissingRequest(action, commit) }
            showSwitch(for: request, commit: commit.hash)
        case .revert:
            showRevertCommit(root: root, runner: runner, commits: [commit.hash])
        case .reset:
            // Reset --hard などの確認は Reset 画面が行う。
            showReset(root: root, runner: runner, commit: commit)
        case .cherryPick:
            showCherryPick(root: root, runner: runner, commits: [commit.hash])
        case .createBranch:
            if let onCreateBranch {
                onCreateBranch(commit.hash)
            } else {
                let queue = writeQueue
                Task { @MainActor in
                    await LogCommitActions.createBranch(
                        at: commit, root: root, runner: runner, queue: queue, onCreated: { onChanged?() }
                    )
                }
            }
        case .createTag:
            guard let request else { return logMissingRequest(action, commit) }
            showCreateTag(for: request, target: commit.hash)
        case .compareWithWorkingTree:
            showWorkingTreeComparison(root: root, runner: runner, commit: commit)
        case .compareWithParent:
            guard let parent = commit.parents.first else { return }
            // マージコミットは 1 番目の親（取り込み先）と比べる。
            showCompareDiff(root: root, runner: runner, base: parent, target: commit.hash)
        case .browse:
            guard let request else { return logMissingRequest(action, commit) }
            showRepoBrowser(root: root, runner: runner, revision: commit.hash, request: request)
        case .exportPatch:
            guard let request else { return logMissingRequest(action, commit) }
            showCreatePatch(for: request, fromCommit: commit.hash)
        }
    }

    private func logMissingRequest(_ action: LogAction, _ commit: Commit) {
        Log.host.notice("log action needs the request: \(action.rawValue, privacy: .public) \(commit.shortHash, privacy: .public)")
    }
}
