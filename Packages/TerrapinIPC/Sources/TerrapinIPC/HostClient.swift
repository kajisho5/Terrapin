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

    public enum AgentIdentityQueryError: Error, Equatable {
        /// 時間内に答えが無かった（問い合わせを知らない古い Host など）。
        case timedOut
        /// 答えは来たが空だった（Host が自分の場所を分からなかった）。
        case emptyReply
        /// 呼び出し用のプロキシを作れなかった。
        case noProxy
    }

    /// 動いている Host の場所とバージョンを聞く。`completion` は 1 度だけ、任意のスレッドで呼ばれる。
    /// 届かなかったときは接続のエラー、時間内に答えが無ければ `.timedOut`、読めない答えならデコードのエラー。
    public func queryAgentIdentity(timeout: TimeInterval, completion: @escaping (Result<AgentIdentity, Error>) -> Void) {
        let once = Once(completion)
        guard let proxy = proxy(onError: { once.call(.failure($0)) }) else {
            once.call(.failure(AgentIdentityQueryError.noProxy))
            return
        }
        proxy.queryAgentIdentity { data in
            guard !data.isEmpty else {
                once.call(.failure(AgentIdentityQueryError.emptyReply))
                return
            }
            do {
                once.call(.success(try JSONDecoder().decode(AgentIdentity.self, from: data)))
            } catch {
                once.call(.failure(error))
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            once.call(.failure(AgentIdentityQueryError.timedOut))
        }
    }

    /// 答え・エラー・時間切れのうち、最初の 1 つだけを伝える。
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var completion: ((Result<AgentIdentity, Error>) -> Void)?

        init(_ completion: @escaping (Result<AgentIdentity, Error>) -> Void) {
            self.completion = completion
        }

        func call(_ result: Result<AgentIdentity, Error>) {
            lock.lock()
            let target = completion
            completion = nil
            lock.unlock()
            target?(result)
        }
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
