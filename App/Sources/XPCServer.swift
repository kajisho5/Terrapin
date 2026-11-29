import Foundation
import TerrapinCore
import TerrapinIPC

/// 拡張からの呼び出しを受ける本体。呼び出しは通信用のスレッドに届くので、画面や保存先に触る処理はメインへ移す。
final class HostService: NSObject, HostServiceProtocol {
    private let store: WatchedFolderStore
    private let repositories: RepositoryStore
    private let onShowSettings: () -> Void
    private let onAction: (ActionRequest) -> Void
    /// askpass の質問を画面に出す（メインスレッドで呼ぶ）。答えはキャンセルなら nil。
    private let onAskPass: (AskPassDialog, @escaping (String?) -> Void) -> Void

    init(
        store: WatchedFolderStore, repositories: RepositoryStore, onShowSettings: @escaping () -> Void,
        onAction: @escaping (ActionRequest) -> Void,
        onAskPass: @escaping (AskPassDialog, @escaping (String?) -> Void) -> Void
    ) {
        self.store = store
        self.repositories = repositories
        self.onShowSettings = onShowSettings
        self.onAction = onAction
        self.onAskPass = onAskPass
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
    func askPass(
        prompt: String, mode: String, credentialHelperState: String,
        reply: @escaping (_ status: String, _ answer: String) -> Void
    ) {
        // 答えは利用者のパスワードなどなので、自分と同じ実行ファイル（askpass として起動されたアプリ本体）にだけ返す。
        // Finder 拡張など、同じ署名でも別の実行ファイルからの呼び出しには窓を出さずに断る。
        guard let connection = NSXPCConnection.current() else {
            Log.host.error("askpass request refused: no current connection")
            reply(AskPassReplyStatus.refused.rawValue, "")
            return
        }
        let pid = connection.processIdentifier
        guard PeerExecutable.isSameAsSelf(pid: pid) else {
            Log.host.error("askpass request refused: caller is not this executable (pid \(pid, privacy: .public))")
            reply(AskPassReplyStatus.refused.rawValue, "")
            return
        }
        let dialog = AskPassDialog.make(
            prompt: prompt, mode: AskPassMode(rawValue: mode) ?? .input,
            credentialHelperConfigured: AskPassHelperState(wireValue: credentialHelperState).configured
        )
        // 質問文や答えはログに出さない。
        Log.host.notice("askpass request received (pid \(pid, privacy: .public))")
        DispatchQueue.main.async {
            self.onAskPass(dialog) { answer in
                if let answer {
                    reply(AskPassReplyStatus.answered.rawValue, answer)
                } else {
                    reply(AskPassReplyStatus.cancelled.rawValue, "")
                }
            }
        }
    }
}

/// 通信相手のプロセスの実行ファイルを確かめる。
enum PeerExecutable {
    /// `pid` のプロセスが、このプロセスと同じ実行ファイルか。どちらかのパスが分からなければ false。
    static func isSameAsSelf(pid: pid_t) -> Bool {
        guard let peer = path(of: pid), let own = Bundle.main.executableURL else { return false }
        return URL(fileURLWithPath: peer).resolvingSymlinksInPath().path == own.resolvingSymlinksInPath().path
    }

    private static func path(of pid: pid_t) -> String? {
        // libproc の上限（PROC_PIDPATHINFO_MAXSIZE = 4 * MAXPATHLEN）。
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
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
