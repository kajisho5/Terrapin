import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 調査・受け渡しの画面（Blame・Bisect・Export・パッチの作成と適用）を開く処理。
extension AppDelegate {
    /// 選んだファイルの Blame を開く。複数選んでいるときは最初のファイル。
    func showBlame(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        guard let path = relativePaths(request.selectedPaths, in: context.root).first else {
            Log.host.error("blame needs a selected file")
            return
        }
        showBlame(root: context.root, runner: context.runner, path: path, revision: nil)
    }

    /// ファイルの Blame を開く。
    /// - Parameters:
    ///   - path: リポジトリの最上位からの相対パス。
    ///   - revision: 調べるコミット。nil は作業ツリーのファイル。指定すれば作業ツリーに無いファイルでも開ける。
    func showBlame(root: String, runner: GitRunner, path: String, revision: String?) {
        let name = (root as NSString).lastPathComponent
        let model = BlameWindowModel(root: root, runner: runner, path: path, revision: revision)
        let key = revision.map { "blame:\(root):\(path)@\($0)" } ?? "blame:\(root):\(path)"
        let title = revision.map { "Blame \(String($0.prefix(8))) — \(name)/\(path)" } ?? "Blame — \(name)/\(path)"
        dialogs.show(
            key: key, title: title,
            size: NSSize(width: 900, height: 620), minSize: NSSize(width: 640, height: 400)
        ) { _ in
            BlameWindowView(model: model, onShowCommit: { [weak self] hash in
                self?.showCommitDiff(root: root, runner: runner, commit: hash)
            }, onShowLineHistory: { [weak self] path, revision, range in
                // 選んだ行の範囲の履歴を、既存の履歴の画面で開く。
                self?.showLog(
                    for: ActionRequest(name: MenuAction.log.rawValue, targetPath: root, selectedPaths: []), ref: revision,
                    pathFilter: LogPathFilter(path: path, isFolder: false, lineRange: range)
                )
            })
        }
        Log.host.notice("blame window opened")
    }

    func showBisect(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = BisectWindowModel(root: root, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "bisect:\(root)", title: "Bisect — \(name)",
            size: NSSize(width: 640, height: 520), minSize: NSSize(width: 480, height: 380)
        ) { _ in
            BisectWindowView(model: model, onShowCommit: { [weak self] hash in
                self?.showCommitDiff(root: context.root, runner: context.runner, commit: hash)
            })
        }
        Log.host.notice("bisect window opened")
    }

    func showExport(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = ExportWindowModel(root: root, runner: context.runner)
        dialogs.show(
            key: "export:\(root)", title: "Export — \(name)",
            size: NSSize(width: 560, height: 520), minSize: NSSize(width: 480, height: 440)
        ) { close in
            ExportWindowView(model: model, onClose: close)
        }
        Log.host.notice("export window opened")
    }

    /// - Parameter fromCommit: 「このコミットから HEAD まで」の起点として最初から入れておくコミット（履歴画面から開くとき）。
    ///   nil なら画面の既定（直近の N 件）のまま。
    func showCreatePatch(for request: ActionRequest, fromCommit: String? = nil) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = CreatePatchWindowModel(root: root, runner: context.runner)
        if let fromCommit {
            model.kind = .fromCommit
            model.commitText = fromCommit
        }
        dialogs.show(
            key: "create-patch:\(root)", title: "Create Patch — \(name)",
            size: NSSize(width: 600, height: 520), minSize: NSSize(width: 480, height: 400)
        ) { close in
            CreatePatchWindowView(model: model, onClose: close)
        }
        Log.host.notice("create-patch window opened")
    }

    func showApplyPatch(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = ApplyPatchWindowModel(root: root, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "apply-patch:\(root)", title: "Apply Patch — \(name)",
            size: NSSize(width: 640, height: 560), minSize: NSSize(width: 520, height: 440)
        ) { close in
            ApplyPatchWindowView(model: model, onClose: close)
        }
        Log.host.notice("apply-patch window opened")
    }
}
