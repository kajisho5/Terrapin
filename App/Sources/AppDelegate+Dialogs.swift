import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 操作ごとの画面を開く処理。
extension AppDelegate {
    func showCommit(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = CommitWindowModel(root: root, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "commit:\(root)", title: "Commit — \(name)",
            size: NSSize(width: 1060, height: 700), minSize: NSSize(width: 760, height: 480)
        ) { close in
            CommitWindowView(model: model, onClose: close, onPush: { [weak self] in
                self?.showOperation(.push, root: root, runner: context.runner)
            })
        }
        Log.host.notice("commit window opened")
    }

    /// コミット 1 件の差分画面を開く（Blame や Bisect から）。
    func showCommitDiff(root: String, runner: GitRunner, commit: String) {
        let name = (root as NSString).lastPathComponent
        let model = DiffWindowModel(root: root, commit: commit, runner: runner)
        dialogs.show(
            key: "commit-diff:\(root):\(commit)", title: "Diff \(String(commit.prefix(8))) — \(name)",
            size: NSSize(width: 900, height: 600), minSize: NSSize(width: 520, height: 320)
        ) { _ in
            DiffWindowView(model: model)
        }
        Log.host.notice("commit diff window opened")
    }

    /// 2 つのコミット（または参照）の差分画面を開く（リビジョングラフや参照ブラウザから）。
    /// - Parameters:
    ///   - base: 比べる元。
    ///   - target: 比べる先。`base` から `target` への変更として見せる。
    func showCompareDiff(root: String, runner: GitRunner, base: String, target: String) {
        let name = (root as NSString).lastPathComponent
        let model = DiffWindowModel(root: root, base: base, target: target, runner: runner)
        dialogs.show(
            key: "compare-diff:\(root):\(base)..\(target)",
            title: "Diff \(LogDisplay.shortRevision(base))..\(LogDisplay.shortRevision(target)) — \(name)",
            size: NSSize(width: 960, height: 620), minSize: NSSize(width: 560, height: 340)
        ) { _ in
            DiffWindowView(model: model)
        }
        Log.host.notice("compare diff window opened")
    }

    func showOperation(_ kind: OperationKind, for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        showOperation(kind, root: context.root, runner: context.runner)
    }

    func showOperation(_ kind: OperationKind, root: String, runner: GitRunner) {
        let name = (root as NSString).lastPathComponent
        let model = OperationWindowModel(kind: kind, root: root, runner: runner, queue: writeQueue)
        let key = "operation:\(kind.rawValue):\(root)"
        model.onFinished = { [weak self] completion in
            self?.completionNotifier.operationFinished(completion, windowKey: key)
        }
        dialogs.show(
            key: key, title: "\(kind.rawValue) — \(name)",
            size: NSSize(width: 640, height: 440), minSize: NSSize(width: 460, height: 300)
        ) { close in
            OperationWindowView(model: model, onClose: close)
        }
        Log.host.notice("operation window opened: \(kind.rawValue, privacy: .public)")
    }
}
