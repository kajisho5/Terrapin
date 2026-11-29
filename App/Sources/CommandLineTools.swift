import Foundation
import TerrapinCore
import TerrapinIPC

/// 動作確認用の起動オプション。結果を標準出力と終了コードで返す。
enum CommandLineTools {
    /// git / ssh から askpass として起動されたか（`askpass-*.sh` が `--askpass "<質問文>"` を付けて起動する）。
    /// 最初の引数だけを見る（質問文に `--askpass` という文字が含まれていても取り違えない）。
    static func isAskPass(_ arguments: [String]) -> Bool {
        arguments.count >= 2 && arguments[1] == AskPassScript.argument
    }

    /// askpass として質問に答え、終了コードを返す（0 は答えた、1 はキャンセル）。NSApplication を起動する前に呼ぶ。
    static func askPass(arguments: [String]) -> Int32 {
        AskPassCommand.run(arguments: arguments)
    }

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

    static let unregisterFlag = "--unregister-agent"
    static let reregisterFlag = "--reregister-agent"
    static let agentIdentityFlag = "--agent-identity"
    /// `--reregister-agent` と一緒に渡すと、登録し直した後に新しい常駐の設定画面を開く（設定画面のボタン用）。
    static let showSettingsFlag = "--show-settings"

    /// 登録を解除する（アンインストール用）。動いている常駐も終了する。
    static func unregisterAgent() -> Int32 {
        switch AgentRegistrar.unregister() {
        case .success(let status):
            print("agent unregistered: status \(AgentRegistrar.text(status))")
            Log.host.notice("agent unregistered from command line: \(AgentRegistrar.text(status), privacy: .public)")
            return 0
        case .failure(let error):
            print("agent unregister failed: \(error)")
            Log.host.error("agent unregister failed: \(String(describing: error), privacy: .public)")
            return 1
        }
    }

    /// 登録を解除してから登録し直し、新しい常駐がこのアプリと同じ場所・バージョンかを確かめる。
    static func reregisterAgent(showSettingsAfterwards: Bool) -> Int32 {
        let box = Box<Result<String, Error>>()
        AgentRegistrar.reregister { result in
            box.set(result.map { AgentRegistrar.text($0) })
        }
        // 解除の完了通知がどのスレッドに届くかは文書に書かれていない。メインに届いても止まらないよう、
        // セマフォでメインを塞がずに、メインの RunLoop を回しながら待つ。
        let deadline = Date().addingTimeInterval(30)
        while box.get() == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        guard let result = box.get() else {
            print("agent re-register failed: no result in 30 seconds")
            Log.host.error("agent re-register failed: no result in 30 seconds")
            return 3
        }
        switch result {
        case .success(let status):
            print("agent re-registered: status \(status)")
            Log.host.notice("agent re-registered: status \(status, privacy: .public)")
        case .failure(let error):
            print("agent re-register failed: \(error)")
            Log.host.error("agent re-register failed: \(String(describing: error), privacy: .public)")
            return 1
        }
        // 接続すると launchd が新しい登録の常駐を起動する。
        let identityStatus = agentIdentity()
        if showSettingsAfterwards, let name = IPCConfig.machServiceName() {
            let client = HostClient(serviceName: name)
            let sent = DispatchSemaphore(value: 0)
            let proxy = client.proxy { error in
                Log.host.error("show settings after re-register failed: \(String(describing: error), privacy: .public)")
                sent.signal()
            }
            proxy?.showSettings()
            // 同じ接続では送った順に届くので、ping の答えが来れば設定画面の依頼も届いている。
            proxy?.ping { _ in sent.signal() }
            if sent.wait(timeout: .now() + 10) != .success {
                Log.host.error("show settings after re-register: no answer in 10 seconds")
            }
        }
        return identityStatus
    }

    /// 動いている常駐の場所とバージョンを表示し、このアプリと比べた判定を出す。同じなら 0。
    static func agentIdentity() -> Int32 {
        guard let name = IPCConfig.machServiceName() else {
            print("agent identity failed: XPCMachServiceName is missing in Info.plist")
            return 1
        }
        guard ping() == 0 else { return 3 }
        let client = HostClient(serviceName: name)
        let done = DispatchSemaphore(value: 0)
        let box = Box<AgentRegistrar.Check>()
        AgentRegistrar.checkRunningAgent(client: client) { check in
            box.set(check)
            done.signal()
        }
        guard done.wait(timeout: .now() + 10) == .success, let check = box.get() else {
            print("agent identity failed: no result in 10 seconds")
            return 3
        }
        switch check {
        case .decided(let decision, let agent):
            if let agent {
                print("agent identity: version \(agent.versionText) bundle \(agent.bundlePath) executable \(agent.executablePath)")
            } else {
                print("agent identity: no answer (agent predates this query)")
            }
            print("agent decision: \(AgentRegistrar.describe(decision))")
            Log.host.notice("agent decision from command line: \(AgentRegistrar.describe(decision), privacy: .public)")
            return decision == .keep(.same) ? 0 : 7
        case .undecidable(let reason):
            print("agent identity failed: \(reason)")
            return 8
        }
    }

    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value?

        func set(_ new: Value) {
            lock.lock()
            if value == nil { value = new }
            lock.unlock()
        }

        func get() -> Value? {
            lock.lock()
            defer { lock.unlock() }
            return value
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
