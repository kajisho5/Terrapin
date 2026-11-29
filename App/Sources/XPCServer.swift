import Foundation
import TerrapinIPC

/// 拡張からの呼び出しを受ける本体。呼び出しは通信用のスレッドに届くので、画面や保存先に触る処理はメインへ移す。
final class HostService: NSObject, HostServiceProtocol {
    private let store: WatchedFolderStore
    private let repositories: RepositoryStore
    private let onShowSettings: () -> Void
    private let onAction: (ActionRequest) -> Void

    init(store: WatchedFolderStore, repositories: RepositoryStore, onShowSettings: @escaping () -> Void, onAction: @escaping (ActionRequest) -> Void) {
        self.store = store
        self.repositories = repositories
        self.onShowSettings = onShowSettings
        self.onAction = onAction
    }

    func ping(reply: @escaping (String) -> Void) {
        Log.host.notice("ping received")
        reply(IPCConfig.pongReply)
    }

    func beginObserving(directoryPath: String) {
        Task { await repositories.beginObserving(directory: directoryPath) }
    }

    func endObserving(directoryPath: String) {
        Task { await repositories.endObserving(directory: directoryPath) }
    }

    func requestStatuses(paths: [String], reply: @escaping ([String: String]) -> Void) {
        Task {
            let result = await repositories.statuses(for: paths)
            reply(result)
        }
    }

    func queryMenuContext(directoryPath: String, reply: @escaping (Data) -> Void) {
        Task {
            let context = await repositories.menuContext(for: directoryPath)
            do {
                reply(try JSONEncoder().encode(context))
            } catch {
                Log.host.error("menu context encoding failed: \(String(describing: error), privacy: .public)")
                reply(Data())
            }
        }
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

    func queryAgentIdentity(reply: @escaping (Data) -> Void) {
        guard let identity = AgentIdentity.current() else {
            Log.host.error("agent identity requested but the executable path is unknown")
            reply(Data())
            return
        }
        do {
            reply(try JSONEncoder().encode(identity))
            Log.host.notice("agent identity requested: version \(identity.versionText, privacy: .public)")
        } catch {
            Log.host.error("agent identity encoding failed: \(String(describing: error), privacy: .public)")
            reply(Data())
        }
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
