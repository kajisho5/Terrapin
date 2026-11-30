import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 上級者向けの画面（Request Pull・Daemon・git svn）を開く処理。
///
/// アプリの終了時に Daemon を止めるには、`applicationWillTerminate(_:)` で次の 1 行を呼ぶ:
/// `GitDaemonRegistry.shared.stopAll()`
extension AppDelegate {
    func showRequestPull(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let model = RequestPullWindowModel(root: root, runner: context.runner)
        dialogs.show(
            key: "request-pull:\(root)", title: "Request Pull — \(name)",
            size: NSSize(width: 720, height: 620), minSize: NSSize(width: 560, height: 460)
        ) { close in
            RequestPullWindowView(model: model, onClose: close)
        }
        Log.host.notice("request-pull window opened")
    }

    func showDaemon(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let name = (root as NSString).lastPathComponent
        let key = "daemon:\(root)"
        // 同じリポジトリの Daemon の窓がすでに開いていれば、確認を出さずに前に出すだけ。
        if !AdvancedWindowHooks.isOpen(key) {
            guard ToolsActions.confirm(
                title: tr("「\(name)」を Daemon で公開しますか？"),
                message: tr("このフォルダを、同じネットワークの誰でも認証なしで読める形（git://）で公開するための画面を開きます。")
                    + tr("既定ではこのコンピュータの中（127.0.0.1）だけで待ち受け、「ネットワークに公開する」を選んだときだけ外から繋がります。")
                    + tr("窓を閉じるか、アプリを終了すると止まります。"),
                button: tr("開く")
            ) else { return }
        }
        let model = DaemonWindowModel(root: root, runner: context.runner)
        dialogs.show(
            key: key, title: "Daemon — \(name)",
            size: NSSize(width: 720, height: 600), minSize: NSSize(width: 560, height: 460)
        ) { close in
            DaemonWindowView(model: model, onClose: close)
        }
        // 窓を閉じたら必ず止める（画面の onDisappear に加えて、窓の閉じる通知でも止める）。
        AdvancedWindowHooks.onClose(key: key) {
            model.stopAndWait()
        }
        Log.host.notice("daemon window opened")
    }

    /// git svn の画面を開く。リポジトリの外から開いたときは、SVN からの Clone だけを使える状態で開く。
    func showSVN(for request: ActionRequest) {
        let root: String
        let runner: GitRunner
        let model: SVNWindowModel
        if RepositoryLocator.findRoot(for: request.targetPath) != nil {
            guard let context = repositoryContext(for: request) else { return }
            root = context.root
            runner = context.runner
            model = SVNWindowModel(
                root: root, cloneParent: (root as NSString).deletingLastPathComponent, runner: runner, queue: writeQueue
            )
        } else {
            guard let ready = gitRunner else {
                Log.host.error("git is not ready; action ignored: \(request.name, privacy: .public)")
                return
            }
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: request.targetPath, isDirectory: &isDirectory)
            root = exists && isDirectory.boolValue
                ? request.targetPath : (request.targetPath as NSString).deletingLastPathComponent
            runner = ready
            model = SVNWindowModel(root: nil, cloneParent: root, runner: runner, queue: writeQueue)
        }
        let name = (root as NSString).lastPathComponent
        dialogs.show(
            key: "svn:\(root)", title: "git svn — \(name)",
            size: NSSize(width: 760, height: 640), minSize: NSSize(width: 600, height: 480)
        ) { close in
            SVNWindowView(model: model, onClose: close)
        }
        Log.host.notice("svn window opened")
    }
}

/// 窓が閉じられたときの後始末を登録しておく。`DialogWindowManager` は窓の識別子に key を入れるので、それで見分ける。
enum AdvancedWindowHooks {
    private static var observers: [String: NSObjectProtocol] = [:]

    /// その key の窓が開いているか。
    static func isOpen(_ key: String) -> Bool {
        NSApp.windows.contains { $0.identifier?.rawValue == key && $0.isVisible }
    }

    /// その key の窓が閉じるときに 1 回だけ `action` を呼ぶ。すでに登録してあれば何もしない。
    static func onClose(key: String, action: @escaping () -> Void) {
        guard observers[key] == nil,
              let window = NSApp.windows.first(where: { $0.identifier?.rawValue == key }) else { return }
        observers[key] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            action()
            if let observer = observers.removeValue(forKey: key) {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }
}
