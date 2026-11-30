import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// ファイル単位の画面（移動・情報）を開く処理と、リモートのページを開く処理。
extension AppDelegate {
    // MARK: - 移動

    /// 選んだファイル・フォルダ（複数可）を、同じリポジトリの別のフォルダへ移す画面を開く。
    func showMove(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let paths = relativePaths(request.selectedPaths, in: root).filter { !$0.isEmpty }
        guard !paths.isEmpty else {
            Log.host.error("move needs at least one selected item")
            return
        }
        let items = paths.map { path -> MoveWindowModel.Item in
            var isDirectory: ObjCBool = false
            let absolute = (root as NSString).appendingPathComponent(path)
            let exists = FileManager.default.fileExists(atPath: absolute, isDirectory: &isDirectory)
            return MoveWindowModel.Item(id: path, isDirectory: exists && isDirectory.boolValue)
        }
        let model = MoveWindowModel(root: root, items: items, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "move:\(root):\(paths.joined(separator: "|"))", title: tr("移動 — \(name)"),
            size: NSSize(width: 760, height: 520), minSize: NSSize(width: 560, height: 380)
        ) { close in
            MoveWindowView(model: model, onClose: close)
        }
        Log.host.notice("move window opened")
    }

    // MARK: - 情報

    /// 選んだファイル・フォルダ 1 つ（選択が無ければショートカットメニューを開いたフォルダ）の情報の画面を開く。
    func showInfo(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let runner = context.runner
        let name = (root as NSString).lastPathComponent
        guard let path = selectionOrTarget(request, in: root).first, !path.isEmpty else {
            Log.host.error("info needs a selected item inside the repository")
            return
        }
        let model = InfoWindowModel(root: root, path: path, runner: runner, queue: writeQueue)
        dialogs.show(
            key: "info:\(root):\(path)", title: tr("情報 — \(name)/\(path)"),
            size: NSSize(width: 620, height: 640), minSize: NSSize(width: 480, height: 420)
        ) { close in
            InfoWindowView(
                model: model,
                onShowLog: { [weak self] isFolder in
                    self?.showLog(for: request, pathFilter: LogPathFilter(path: path, isFolder: isFolder))
                },
                onShowBlame: { [weak self] in
                    self?.showBlame(root: root, runner: runner, path: path, revision: nil)
                },
                onClose: close
            )
        }
        Log.host.notice("info window opened")
    }

    // MARK: - リモートのページ

    /// 選んだファイル・フォルダ 1 つ（選択が無ければショートカットメニューを開いたフォルダ）の、リモート（origin）の
    /// Web のページを既定のブラウザで開く。`copy` が true なら、開かずに URL をクリップボードに入れる。
    ///
    /// Terrapin は通信しない。URL（https だけ。TerrapinCore の `RemoteWebRepository` が組み立て、資格情報を除いたもの）を
    /// ブラウザかクリップボードに渡すだけ。対象のリポジトリは、選んだもの自身から決める（サブモジュールの中を選んだときは、そのサブモジュール）。
    func performRemotePage(for request: ActionRequest, copy: Bool) {
        guard let runner = gitRunner else {
            Log.host.error("git is not ready; action ignored: \(request.name, privacy: .public)")
            return
        }
        guard request.selectedPaths.count <= 1 else {
            Log.host.error("remote page needs a single item")
            return
        }
        let item = request.selectedPaths.first ?? request.targetPath
        guard let root = RepositoryLocator.findRoot(for: item) else {
            Log.host.error("not inside a repository; action ignored: \(request.name, privacy: .public)")
            return
        }
        guard let path = item == root ? "" : relativePaths([item], in: root).first else {
            Log.host.error("remote page target is outside the repository")
            return
        }
        Task { @MainActor in
            do {
                let url = try await RemoteWebRepository.pageURL(root: root, path: path, runner: runner)
                if copy {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(url.absoluteString, forType: .string)
                    Log.host.notice("remote link copied")
                } else if NSWorkspace.shared.open(url) {
                    Log.host.notice("remote page opened")
                } else {
                    DailyAlert.notify(title: tr("リモートのページを開けません"), message: tr("URL を開けませんでした: \(url.absoluteString)"))
                }
            } catch let error as RemotePageError {
                DailyAlert.notify(title: copy ? tr("リモートのリンクを作れません") : tr("リモートのページを開けません"), message: error.message)
            } catch {
                DailyAlert.showError(title: copy ? tr("リモートのリンクを作れません") : tr("リモートのページを開けません"), error: error)
            }
        }
    }
}
