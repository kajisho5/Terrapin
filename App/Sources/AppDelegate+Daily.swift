import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 日常操作（Stash・Revert・Clone・Init・Add / .gitignore・Cleanup・削除と名前変更）の画面を開く処理。
extension AppDelegate {
    /// 選んだ項目（無ければショートカットメニューを開いたフォルダ）の、リポジトリの最上位からの相対パス。
    /// リポジトリの最上位そのものは空文字列。
    func selectionOrTarget(_ request: ActionRequest, in root: String) -> [String] {
        let selected = relativePaths(request.selectedPaths, in: root)
        if !selected.isEmpty { return selected }
        if request.targetPath == root { return [""] }
        return relativePaths([request.targetPath], in: root)
    }

    // MARK: - Stash

    func showStashSave(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        // Finder で選んだものがあれば、それだけを退避の対象に選べるようにする（ショートカットメニューを開いたフォルダは選択に含めない）。
        let selected = relativePaths(request.selectedPaths, in: root)
        let model = StashSaveModel(root: root, runner: context.runner, queue: writeQueue, selectedPaths: selected)
        let key = selected.isEmpty ? "stash-save:\(root)" : "stash-save:\(root):\(selected.joined(separator: "|"))"
        dialogs.show(
            key: key, title: "Stash Save — \(name)",
            size: NSSize(width: 520, height: selected.isEmpty ? 300 : 360), minSize: NSSize(width: 420, height: 260)
        ) { close in
            StashSaveView(model: model, onClose: close)
        }
        Log.host.notice("stash-save window opened")
    }

    func showStashList(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let runner = context.runner
        let model = StashListModel(root: root, runner: runner, queue: writeQueue)
        dialogs.show(
            key: "stash-list:\(root)", title: "Stash — \(name)",
            size: NSSize(width: 700, height: 440), minSize: NSSize(width: 520, height: 320)
        ) { close in
            StashListView(model: model, onClose: close, onOpenConflicts: { [weak self] in
                self?.showConflicts(root: root, runner: runner)
            })
        }
        Log.host.notice("stash-list window opened")
    }

    // MARK: - Revert

    func showRevert(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let paths = selectionOrTarget(request, in: root)
        let model = RevertWindowModel(root: root, selectedPaths: paths, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "revert:\(root):\(paths.joined(separator: "|"))", title: "Revert — \(name)",
            size: NSSize(width: 720, height: 520), minSize: NSSize(width: 520, height: 340)
        ) { close in
            RevertWindowView(model: model, onClose: close)
        }
        Log.host.notice("revert window opened")
    }

    // MARK: - Clone / Init

    /// リポジトリの外で呼ばれる。ショートカットメニューを開いたフォルダを保存先の親にし、クリップボードに URL があれば入れる。
    func showClone(for request: ActionRequest) {
        guard let runner = gitRunner else {
            Log.host.error("git is not ready; clone ignored")
            return
        }
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: request.targetPath, isDirectory: &isDirectory)
        let parent = (exists && !isDirectory.boolValue)
            ? (request.targetPath as NSString).deletingLastPathComponent
            : request.targetPath
        let address = CloneURL.candidate(fromClipboard: NSPasteboard.general.string(forType: .string)) ?? ""
        let model = CloneWindowModel(url: address, parentPath: parent, runner: runner)
        dialogs.show(
            key: "clone:\(parent)", title: "Clone",
            size: NSSize(width: 680, height: 560), minSize: NSSize(width: 520, height: 440)
        ) { close in
            CloneWindowView(model: model, onClose: close)
        }
        Log.host.notice("clone window opened")
    }

    /// 画面は出さず、確認のあとでフォルダを Git リポジトリにする。
    func performInit(for request: ActionRequest) {
        guard let runner = gitRunner else {
            Log.host.error("git is not ready; init ignored")
            return
        }
        let target = PathKey.normalize(path: request.targetPath)
        if let existing = RepositoryLocator.findRoot(for: target) {
            DailyAlert.notify(
                title: tr("すでに Git リポジトリの中です"),
                message: tr("\(existing)\n\nここには新しいリポジトリを作れません。")
            )
            return
        }
        let confirmed = DailyAlert.confirm(
            title: tr("このフォルダに Git リポジトリを作成しますか？"),
            message: target, actionTitle: tr("作成"), isDestructive: false
        )
        guard confirmed else { return }
        Task { @MainActor in
            do {
                try await RepositoryOperations.initRepository(at: target, runner: runner)
                DailyAlert.notify(title: tr("Git リポジトリを作成しました"), message: target)
            } catch {
                Log.host.error("init failed")
                DailyAlert.showError(title: tr("リポジトリを作成できませんでした"), error: error)
            }
        }
    }

    // MARK: - Add / Add to .gitignore

    /// 選んだファイルをそのままステージする（画面なし）。
    func performAdd(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let paths = relativePaths(request.selectedPaths, in: context.root)
        guard !paths.isEmpty else {
            Log.host.error("add needs at least one selected item")
            return
        }
        let operations = RepositoryOperations(runner: context.runner, root: context.root)
        let queue = writeQueue
        let root = context.root
        Task { @MainActor in
            do {
                // 無視設定に当たるものは git が断るので、先に分けて、ほかのものだけを追加する。
                // フォルダを選んだときは、その中の無視されたものは git が黙って飛ばす（配下のほかのものは追加される）。
                let ignored: [String] = try await queue.write(root: root) {
                    try await operations.addExceptIgnored(paths: paths)
                }
                guard !ignored.isEmpty else { return }
                let forced = DailyAlert.confirm(
                    title: tr("無視されているため追加しませんでした"),
                    message: tr("次のものは .gitignore などの無視設定に当たります。\n\n")
                        + ignored.map { "  " + $0 }.joined(separator: "\n")
                        + tr("\n\n無視設定を無視して強制的に追加（git add -f）しますか？"),
                    actionTitle: tr("強制的に追加"),
                    isDestructive: false
                )
                guard forced else { return }
                try await queue.write(root: root) { try await operations.add(paths: ignored, force: true) }
            } catch {
                Log.host.error("add failed")
                DailyAlert.showError(title: tr("Add に失敗しました"), error: error)
            }
        }
    }

    func showIgnore(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let paths = relativePaths(request.selectedPaths, in: root)
        guard !paths.isEmpty else {
            Log.host.error("ignore needs at least one selected item")
            return
        }
        let targets = paths.map { path -> IgnoreWindowModel.Target in
            var isDirectory: ObjCBool = false
            let absolute = (root as NSString).appendingPathComponent(path)
            let exists = FileManager.default.fileExists(atPath: absolute, isDirectory: &isDirectory)
            return IgnoreWindowModel.Target(path: path, isDirectory: exists && isDirectory.boolValue)
        }
        let model = IgnoreWindowModel(root: root, targets: targets, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "ignore:\(root):\(paths.joined(separator: "|"))", title: "Add to .gitignore — \(name)",
            size: NSSize(width: 620, height: 460), minSize: NSSize(width: 460, height: 320)
        ) { close in
            IgnoreWindowView(model: model, onClose: close)
        }
        Log.host.notice("ignore window opened")
    }

    // MARK: - Cleanup

    func showCleanup(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = CleanupWindowModel(root: root, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "cleanup:\(root)", title: "Cleanup — \(name)",
            size: NSSize(width: 720, height: 560), minSize: NSSize(width: 540, height: 420)
        ) { close in
            CleanupWindowView(model: model, onClose: close)
        }
        Log.host.notice("cleanup window opened")
    }

    // MARK: - 削除・名前変更

    func showRemove(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let paths = relativePaths(request.selectedPaths, in: root)
        guard !paths.isEmpty else {
            Log.host.error("remove needs at least one selected item")
            return
        }
        let items = paths.map { path -> RemoveWindowModel.Item in
            var isDirectory: ObjCBool = false
            let absolute = (root as NSString).appendingPathComponent(path)
            let exists = FileManager.default.fileExists(atPath: absolute, isDirectory: &isDirectory)
            return RemoveWindowModel.Item(id: path, isDirectory: exists && isDirectory.boolValue)
        }
        let model = RemoveWindowModel(root: root, items: items, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "remove:\(root):\(paths.joined(separator: "|"))", title: tr("Git から削除 — \(name)"),
            size: NSSize(width: 640, height: 480), minSize: NSSize(width: 480, height: 340)
        ) { close in
            RemoveWindowView(model: model, onClose: close)
        }
        Log.host.notice("remove window opened")
    }

    func showRename(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        guard let path = relativePaths(request.selectedPaths, in: root).first else {
            Log.host.error("rename needs a selected item")
            return
        }
        let model = RenameWindowModel(root: root, path: path, runner: context.runner, queue: writeQueue)
        dialogs.show(
            key: "rename:\(root):\(path)", title: tr("名前を変更 — \(name)"),
            size: NSSize(width: 520, height: 320), minSize: NSSize(width: 420, height: 280)
        ) { close in
            RenameWindowView(model: model, onClose: close)
        }
        Log.host.notice("rename window opened")
    }
}
