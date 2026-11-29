import Foundation
import TerrapinIPC

/// 拡張からの呼び出しを受ける本体。呼び出しは通信用のスレッドに届くので、画面や保存先に触る処理はメインへ移す。
final class HostService: NSObject, HostServiceProtocol {
    private let store: WatchedFolderStore
    private let onShowSettings: () -> Void
    private let onAction: (ActionRequest) -> Void

    init(store: WatchedFolderStore, onShowSettings: @escaping () -> Void, onAction: @escaping (ActionRequest) -> Void) {
        self.store = store
        self.onShowSettings = onShowSettings
        self.onAction = onAction
    }

    func ping(reply: @escaping (String) -> Void) {
        Log.host.notice("ping received")
        reply(IPCConfig.pongReply)
    }

    func requestDummyBadge(for path: String, reply: @escaping (String) -> Void) {
        // Phase 0 は疎通確認のため、すべて「変更なし」を返す。
        reply(BadgeState.clean.badgeIdentifier)
    }

    func triggerAction(name: String, targetPath: String, selectedPaths: [String]) {
        let request = ActionRequest(name: name, targetPath: targetPath, selectedPaths: selectedPaths)
        DispatchQueue.main.async { self.onAction(request) }
    }

    func requestWatchedFolders(reply: @escaping ([String]) -> Void) {
        DispatchQueue.main.async {
            let folders = self.store.folders
            Log.host.notice("watched folders requested: \(folders.count, privacy: .public)")
            reply(folders)
        }
    }

    func showSettings() {
        DispatchQueue.main.async { self.onShowSettings() }
    }
}

/// Mach Service の待ち受け。launchd に登録された名前でのみ動く。
final class XPCServer: NSObject, NSXPCListenerDelegate {
    private let listener: NSXPCListener
    private let service: HostService

    init(serviceName: String, service: HostService) {
        self.listener = NSXPCListener(machServiceName: serviceName)
        self.service = service
        super.init()
    }

    func start() {
        listener.delegate = self
        listener.resume()
        if CodeSignature.peerRequirement == nil {
            Log.host.warning("XPC listener started without peer verification (ad-hoc signed build)")
        } else {
            Log.host.notice("XPC listener started")
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        if let requirement = CodeSignature.peerRequirement {
            connection.setCodeSigningRequirement(requirement)
        }
        connection.exportedInterface = NSXPCInterface(with: HostServiceProtocol.self)
        connection.exportedObject = service
        let pid = connection.processIdentifier
        connection.invalidationHandler = { Log.host.notice("XPC connection closed (pid \(pid, privacy: .public))") }
        connection.interruptionHandler = { Log.host.notice("XPC connection interrupted (pid \(pid, privacy: .public))") }
        connection.resume()
        Log.host.notice("XPC connection accepted (pid \(pid, privacy: .public))")
        return true
    }
}
