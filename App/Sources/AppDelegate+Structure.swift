import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// サブモジュール・ワークツリー・Git LFS の画面を開く処理。
extension AppDelegate {
    func showSubmodules(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = SubmoduleWindowModel(root: root, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "submodules:\(root)", title: "Submodules — \(name)",
            size: NSSize(width: 900, height: 560), minSize: NSSize(width: 680, height: 360)
        ) { _ in
            SubmoduleWindowView(model: model)
        }
        Log.host.notice("submodules window opened")
    }

    func showWorktrees(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = WorktreeWindowModel(root: root, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "worktrees:\(root)", title: "Worktrees — \(name)",
            size: NSSize(width: 900, height: 560), minSize: NSSize(width: 680, height: 360)
        ) { _ in
            WorktreeWindowView(model: model)
        }
        Log.host.notice("worktrees window opened")
    }

    func showLFS(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = LFSWindowModel(root: root, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "lfs:\(root)", title: "Git LFS — \(name)",
            size: NSSize(width: 860, height: 560), minSize: NSSize(width: 640, height: 360)
        ) { _ in
            LFSWindowView(model: model)
        }
        Log.host.notice("lfs window opened")
    }
}
