import AppKit
import TerrapinCore

extension AppDelegate {
    // MARK: - 3 者比較のマージエディタ

    /// 競合したテキストファイルを 3 者比較で解決する画面を開く。
    /// - Parameters:
    ///   - path: リポジトリの最上位からの相対パス。
    ///   - onResolved: 保存して解決済みにしたあとに呼ぶ（競合の一覧を読み直すため）。
    func showMergeEditor(root: String, runner: GitRunner, path: String, onResolved: @escaping () -> Void) {
        let name = (path as NSString).lastPathComponent
        let model = MergeEditorModel(root: root, runner: runner, queue: writeQueue, path: path)
        dialogs.show(
            key: "merge-editor:\(root):\(path)", title: tr("競合の解決 — \(name)"),
            size: NSSize(width: 1180, height: 800), minSize: NSSize(width: 760, height: 520)
        ) { close in
            MergeEditorView(model: model, onClose: close, onResolved: onResolved)
        }
        Log.host.notice("merge editor opened")
    }
}
