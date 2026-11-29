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

    func showRebase(root: String, runner: GitRunner) {
        let name = (root as NSString).lastPathComponent
        let model = RebaseWindowModel(root: root, runner: runner, queue: writeQueue)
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

    /// - Parameter onCreateBranch: 「ここからブランチを作成...」が選ばれたとき（引数はハッシュ）。nil ならログに残すだけ。
    func showReflog(for request: ActionRequest, onCreateBranch: ((String) -> Void)? = nil) {
        guard let context = repositoryContext(for: request) else { return }
        showReflog(root: context.root, runner: context.runner, onCreateBranch: onCreateBranch)
    }

    func showReflog(root: String, runner: GitRunner, onCreateBranch: ((String) -> Void)? = nil) {
        let name = (root as NSString).lastPathComponent
        let model = ReflogWindowModel(root: root, runner: runner)
        let createBranch: (String) -> Void = onCreateBranch ?? { hash in
            let short = HistoryDisplay.shortHash(hash)
            Log.host.notice("create branch requested from reflog: \(short, privacy: .public)")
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
                onCreateBranch: createBranch
            )
        }
        Log.host.notice("reflog window opened")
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
            key: key, title: "進行中の操作 — \(name)",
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

    // MARK: - 履歴画面の右クリック

    /// 履歴画面（`LogWindowModel.onAction`）から呼ぶ。
    /// - Parameter onCreateBranch: 「このコミットからブランチを作成...」が選ばれたとき（引数はハッシュ）。nil ならログに残すだけ。
    func handleLogAction(
        _ action: LogAction, commit: Commit, root: String, runner: GitRunner, onCreateBranch: ((String) -> Void)? = nil
    ) {
        switch action {
        case .checkout:
            checkoutDetached(commit: commit, root: root, runner: runner)
        case .revert:
            showRevertCommit(root: root, runner: runner, commits: [commit.hash])
        case .reset:
            showReset(root: root, runner: runner, commit: commit)
        case .cherryPick:
            showCherryPick(root: root, runner: runner, commits: [commit.hash])
        case .createBranch:
            if let onCreateBranch {
                onCreateBranch(commit.hash)
            } else {
                Log.host.notice("create branch requested from log: \(commit.shortHash, privacy: .public)")
            }
        }
    }

    /// 確認のうえ、コミットを直接取り出す（HEAD が detached になる）。
    private func checkoutDetached(commit: Commit, root: String, runner: GitRunner) {
        let confirmed = HistoryAlerts.confirm(
            message: "コミット \(commit.shortHash) を Checkout しますか？",
            informative: "「\(commit.subject)」\n\nブランチではなくコミットを直接取り出すため、HEAD が detached（どのブランチにも属さない状態）になります。"
                + "この状態で作ったコミットは、ブランチを作らないと後から見つけにくくなります。",
            confirmTitle: "Checkout"
        )
        guard confirmed else { return }
        let queue = writeQueue
        let hash = commit.hash
        Task { @MainActor in
            do {
                // ハッシュは 16 進の文字だけなので、オプションと取り違えられることはない。
                _ = try await queue.write(root: root) {
                    try await runner.run(["checkout", "--detach", hash], in: root)
                }
                Log.host.notice("detached checkout done")
            } catch {
                Log.host.error("detached checkout failed")
                HistoryAlerts.showError(title: "Checkout できませんでした", text: CommitWindowModel.describe(error))
            }
        }
    }
}
