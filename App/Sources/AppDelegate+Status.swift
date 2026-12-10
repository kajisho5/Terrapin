import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 状態の一覧画面（Check for modifications）を開く処理。
extension AppDelegate {
    func showStatus(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let runner = context.runner
        let name = (root as NSString).lastPathComponent
        let model = StatusWindowModel(root: root, runner: runner, queue: writeQueue)
        dialogs.show(
            key: "status:\(root)", title: "Check for Modifications — \(name)",
            size: NSSize(width: 900, height: 620), minSize: NSSize(width: 640, height: 400)
        ) { _ in
            StatusWindowView(
                model: model,
                onCommit: { [weak self] in self?.showCommit(for: request) },
                onDiff: { [weak self] path in self?.showWorkingTreeDiff(root: root, runner: runner, path: path) },
                onIgnore: { [weak self] path in
                    let absolute = (root as NSString).appendingPathComponent(path)
                    self?.showIgnore(for: ActionRequest(
                        name: MenuAction.ignore.rawValue, targetPath: root, selectedPaths: [absolute]
                    ))
                },
                onRemove: { [weak self] path in
                    let absolute = (root as NSString).appendingPathComponent(path)
                    // 「Git から削除」の窓が閉じたら（削除した・閉じるを押した・Esc のどれでも）、一覧を読み直す。
                    self?.showRemove(
                        for: ActionRequest(name: MenuAction.remove.rawValue, targetPath: root, selectedPaths: [absolute]),
                        onClosed: { [weak model] in
                            guard let model else { return }
                            Task { await model.load() }
                        }
                    )
                }
            )
        }
        Log.host.notice("status window opened")
    }

    /// 作業ツリーの 1 ファイルの差分画面を開く（HEAD との差）。
    private func showWorkingTreeDiff(root: String, runner: GitRunner, path: String) {
        let name = (root as NSString).lastPathComponent
        let model = DiffWindowModel(root: root, relativePaths: [path], runner: runner)
        dialogs.show(
            key: "diff:\(root):\(path)", title: "Diff — \(name)",
            size: NSSize(width: 900, height: 600), minSize: NSSize(width: 520, height: 320)
        ) { _ in
            DiffWindowView(model: model)
        }
        Log.host.notice("diff window opened from status window")
    }
}
