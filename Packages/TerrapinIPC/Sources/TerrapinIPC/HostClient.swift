#if canImport(ObjectiveC)
import Foundation

/// Host の Mach Service へつなぐ側。切れたら接続を捨て、次の呼び出しでつなぎ直す。
public final class HostClient: @unchecked Sendable {
    private let serviceName: String
    private let lock = NSLock()
    private var connection: NSXPCConnection?

    public init(serviceName: String) {
        self.serviceName = serviceName
    }

    /// 呼び出し用のプロキシを返す。相手に届かなかった場合は `onError` が呼ばれる。
    public func proxy(onError: @escaping (Error) -> Void) -> HostServiceProtocol? {
        let proxy = currentConnection().remoteObjectProxyWithErrorHandler { [weak self] error in
            self?.reset()
            onError(error)
        }
        return proxy as? HostServiceProtocol
    }

    public func reset() {
        lock.lock()
        let old = connection
        connection = nil
        lock.unlock()
        old?.invalidationHandler = nil
        old?.interruptionHandler = nil
        old?.invalidate()
    }

    private func currentConnection() -> NSXPCConnection {
        lock.lock()
        defer { lock.unlock() }
        if let connection { return connection }
        let new = NSXPCConnection(machServiceName: serviceName, options: [])
        new.remoteObjectInterface = NSXPCInterface(with: HostServiceProtocol.self)
        new.interruptionHandler = { [weak self, weak new] in self?.discard(new) }
        new.invalidationHandler = { [weak self, weak new] in self?.discard(new) }
        new.resume()
        connection = new
        return new
    }

    private func discard(_ target: NSXPCConnection?) {
        lock.lock()
        let matches = target != nil && connection === target
        lock.unlock()
        if matches { reset() }
    }
}
#endif
