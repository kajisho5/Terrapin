import Foundation
import TerrapinIPC

/// 動作確認用の起動オプション。結果を標準出力と終了コードで返す。
enum CommandLineTools {
    static func registerAgent() -> Int32 {
        switch AgentRegistrar.registerIfNeeded() {
        case .success(let status):
            print("agent status: \(AgentRegistrar.text(status))")
            return status == .enabled ? 0 : 2
        case .failure(let error):
            print("agent register failed: \(error)")
            return 1
        }
    }

    static func ping() -> Int32 {
        guard let name = IPCConfig.machServiceName() else {
            print("ping failed: XPCMachServiceName is missing in Info.plist")
            return 1
        }
        let client = HostClient(serviceName: name)
        let done = DispatchSemaphore(value: 0)
        let box = ResultBox()
        let proxy = client.proxy { error in
            box.set(.failure(error))
            done.signal()
        }
        proxy?.ping { reply in
            box.set(.success(reply))
            done.signal()
        }
        guard done.wait(timeout: .now() + 10) == .success else {
            print("ping failed: no answer from \(name) in 10 seconds")
            return 3
        }
        switch box.get() {
        case .success(let reply)?:
            print("ping -> \(reply) (\(name))")
            return reply == IPCConfig.pongReply ? 0 : 4
        case .failure(let error)?:
            print("ping failed: \(error)")
            return 5
        case nil:
            print("ping failed: no result")
            return 6
        }
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Result<String, Error>?

        func set(_ new: Result<String, Error>) {
            lock.lock()
            if value == nil { value = new }
            lock.unlock()
        }

        func get() -> Result<String, Error>? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }
}
