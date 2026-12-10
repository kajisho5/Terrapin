import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// ブランチ・タグ・参照・リモートの画面を開く処理。
extension AppDelegate {
    /// - Parameter commit: 切り替え先として最初から入れておくコミット（履歴画面から開くとき）。nil なら何も入れない。
    /// - Parameter ref: 読み込みが終わったときに選ぶ一覧の項目（`local:<名前>` / `remote:<名前>`。Reflog や
    ///   Revision Graph の「ブランチ “…” へ Switch...」から開くとき）。nil なら何も選ばない。
    func showSwitch(for request: ActionRequest, commit: String? = nil, ref: String? = nil) {
        guard let context = repositoryContext(for: request) else { return }
        showSwitch(root: context.root, runner: context.runner, commit: commit, ref: ref)
    }

    /// 同じリポジトリの Switch / Checkout 画面がすでに開いていれば、その画面を前に出すだけで `commit` と `ref` は使わない。
    func showSwitch(root: String, runner: GitRunner, commit: String? = nil, ref: String? = nil) {
        let name = (root as NSString).lastPathComponent
        let model = SwitchWindowModel(root: root, runner: runner, queue: writeQueue)
        if let commit { model.setCommitText(commit) }
        if let ref { model.preselect(id: ref) }
        dialogs.show(
            key: "switch:\(root)", title: "Switch / Checkout — \(name)",
            size: NSSize(width: 600, height: 600), minSize: NSSize(width: 460, height: 420)
        ) { close in
            SwitchWindowView(model: model, onClose: close)
        }
        Log.host.notice("switch window opened")
    }

    func showCreateBranch(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = CreateBranchWindowModel(root: root, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "create-branch:\(root)", title: "Create Branch — \(name)",
            size: NSSize(width: 540, height: 400), minSize: NSSize(width: 460, height: 340)
        ) { close in
            CreateBranchWindowView(model: model, onClose: close)
        }
        Log.host.notice("create-branch window opened")
    }

    /// - Parameter target: タグを付ける対象（既定は HEAD）。
    func showCreateTag(for request: ActionRequest, target: String = "HEAD") {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = CreateTagWindowModel(root: root, runner: context.runner, queue: writeQueue, target: target)
        dialogs.show(
            key: "create-tag:\(root)", title: "Create Tag — \(name)",
            size: NSSize(width: 580, height: 480), minSize: NSSize(width: 480, height: 400)
        ) { close in
            CreateTagWindowView(model: model, onClose: close)
        }
        Log.host.notice("create-tag window opened")
    }

    /// - Parameter onShowLog: 行の「履歴を開く」で呼ぶ。引数は参照の完全な名前（refs/heads/main など）。
    ///   nil のあいだは、求められたことをログに残すだけ。
    func showRefBrowser(for request: ActionRequest, onShowLog: ((String) -> Void)? = nil) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let runner = context.runner
        let name = (root as NSString).lastPathComponent
        let model = RefBrowserModel(root: root, runner: runner, queue: writeQueue)
        let showLog: (String) -> Void = onShowLog ?? { ref in
            Log.host.notice("ref-browser log requested: \(ref, privacy: .public)")
        }
        dialogs.show(
            key: "ref-browser:\(root)", title: "Browse All Refs — \(name)",
            size: NSSize(width: 880, height: 560), minSize: NSSize(width: 640, height: 380)
        ) { _ in
            RefBrowserView(model: model, onShowLog: showLog, onCompare: { [weak self] base, target in
                self?.showCompareDiff(root: root, runner: runner, base: base, target: target)
            }, onPushTag: { [weak self] tag in
                self?.showPushTag(root: root, runner: runner, tag: tag)
            }, onCleanup: { [weak self] in
                self?.showBranchCleanup(for: request)
            })
        }
        Log.host.notice("ref-browser window opened")
    }

    /// 取り込み済みの手元のブランチを、選んでまとめて消す画面（Clean Up Branches）。
    func showBranchCleanup(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let runner = context.runner
        let name = (root as NSString).lastPathComponent
        let model = BranchCleanupModel(root: root, runner: runner, queue: writeQueue, journal: .forApp)
        dialogs.show(
            key: "branch-cleanup:\(root)", title: "Clean Up Branches — \(name)",
            size: NSSize(width: 760, height: 560), minSize: NSSize(width: 640, height: 400)
        ) { close in
            BranchCleanupView(model: model, onClose: close, onShowLog: { [weak self] ref in
                self?.showLog(for: request, ref: ref)
            }, onCompare: { [weak self] base, target in
                self?.showCompareDiff(root: root, runner: runner, base: base, target: target)
            })
        }
        Log.host.notice("branch-cleanup window opened")
    }

    /// 既存のタグを 1 つ送る Push 画面を開く（参照ブラウザのタグの「Push...」から）。
    func showPushTag(root: String, runner: GitRunner, tag: String) {
        let name = (root as NSString).lastPathComponent
        let model = OperationWindowModel(kind: .push, root: root, runner: runner, queue: writeQueue, pushTag: tag)
        dialogs.show(
            key: "operation:\(OperationKind.push.rawValue):\(root):tag:\(tag)", title: "\(OperationKind.push.rawValue) — \(name)",
            size: NSSize(width: 640, height: 440), minSize: NSSize(width: 460, height: 300)
        ) { close in
            OperationWindowView(model: model, onClose: close)
        }
        Log.host.notice("operation window opened: push tag")
    }

    func showRemotes(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = RemotesWindowModel(root: root, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "remotes:\(root)", title: "Remote — \(name)",
            size: NSSize(width: 680, height: 540), minSize: NSSize(width: 520, height: 420)
        ) { close in
            RemotesWindowView(model: model, onClose: close)
        }
        Log.host.notice("remotes window opened")
    }
}
