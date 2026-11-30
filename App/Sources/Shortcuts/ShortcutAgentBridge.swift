import Foundation
import TerrapinCore
import TerrapinIPC

// ショートカット App（App Intents）の操作が、常駐とやり取りする部分（docs/SHORTCUTS.md）。
// App Intents の型（`import AppIntents`）は TerrapinShortcuts.swift にあり、ここは呼ばれる中身だけを持つ。
// 用件の組み立て・状態の読み方・文は TerrapinCore の `ShortcutActions`（Linux でテストする）。
//
// システムは、アプリのプロセスの中でインテントの `perform()` を呼ぶ。そのプロセスが常駐（launchd が起動したもの）か、
// 直接起動されたものかは決められないので、どちらでも同じ道を通る: コマンドラインの `terrapin` と同じく、
// 常駐の Mach Service へ `queryMenuContext`（状態）と `triggerAction`（画面を開く）を送る。
// 答えが無いときに、ほかの道（git を直接呼ぶなど）で値を作らない。

enum ShortcutAgentBridge {
    /// 状態の問い合わせの答えを待つ時間。初めて聞かれたリポジトリは、常駐がその場で `git status` を読むので長めに待つ。
    private static let replyTimeout: TimeInterval = 30
    /// 画面を開く用件が届いたことの確認を待つ時間。止まっている常駐は、接続したときに launchd が起動する（起動に数秒かかる）。
    private static let deliveryTimeout: TimeInterval = 10
    /// 状態をまだ読めていない常駐に、聞き直す間隔と、あきらめるまでの時間。
    private static let retryInterval: TimeInterval = 0.5
    private static let retryDeadline: TimeInterval = 10

    private static let client = IPCConfig.machServiceName().map { HostClient(serviceName: $0) }

    /// リポジトリの状態を常駐に聞く。失敗の理由は `ShortcutError` で投げる。
    static func status(forPath path: String) async throws -> ShortcutStatus {
        ShortcutActivity.shared.begin()
        defer { ShortcutActivity.shared.end() }
        let normalized = try ShortcutActions.statusPath(for: path).get()
        let client = try reachableClient()
        let deadline = Date().addingTimeInterval(retryDeadline)
        while true {
            let context = try await menuContext(client: client, path: normalized)
            if ShortcutActions.shouldAskAgain(context) && Date() < deadline {
                try await Task.sleep(nanoseconds: UInt64(retryInterval * 1_000_000_000))
                continue
            }
            return try ShortcutActions.status(path: normalized, context: context).get()
        }
    }

    /// 画面を開く用件を常駐に渡す。開いた画面のボタンは人が押す。
    static func open(_ window: ShortcutWindow, path: String) async throws {
        ShortcutActivity.shared.begin()
        defer { ShortcutActivity.shared.end() }
        let request = try ShortcutActions.openRequest(window: window, path: path).get()
        let client = try reachableClient()
        let delivered: Bool = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let reply = SingleReply(continuation)
            guard let proxy = client.proxy(onError: { error in
                Log.host.error("shortcut: action not delivered: \(String(describing: error), privacy: .public)")
                reply.resume(false)
            }) else {
                reply.resume(false)
                return
            }
            proxy.triggerAction(name: request.name, targetPath: request.targetPath, selectedPaths: request.selectedPaths)
            // 同じ接続では送った順に届くので、後の ping の答えが来たら用件も届いている。
            proxy.ping { _ in reply.resume(true) }
            DispatchQueue.global().asyncAfter(deadline: .now() + deliveryTimeout) { reply.resume(false) }
        }
        guard delivered else { throw ShortcutError.agentUnreachable }
        Log.host.notice("shortcut: action delivered: \(request.name, privacy: .public)")
    }

    private static func reachableClient() throws -> HostClient {
        guard let client = Self.client else {
            Log.host.error("shortcut: XPCMachServiceName is missing in Info.plist")
            throw ShortcutError.agentUnreachable
        }
        return client
    }

    private static func menuContext(client: HostClient, path: String) async throws -> MenuContext {
        let result: Result<MenuContext, ShortcutError> = await withCheckedContinuation {
            (continuation: CheckedContinuation<Result<MenuContext, ShortcutError>, Never>) in
            let reply = SingleReply(continuation)
            guard let proxy = client.proxy(onError: { error in
                Log.host.error("shortcut: status not answered: \(String(describing: error), privacy: .public)")
                reply.resume(.failure(.agentUnreachable))
            }) else {
                reply.resume(.failure(.agentUnreachable))
                return
            }
            proxy.queryMenuContext(directoryPath: path) { data in
                guard !data.isEmpty else {
                    Log.host.error("shortcut: the agent returned an empty answer")
                    reply.resume(.failure(.stateUnavailable))
                    return
                }
                do {
                    reply.resume(.success(try JSONDecoder().decode(MenuContext.self, from: data)))
                } catch {
                    Log.host.error("shortcut: the answer could not be read: \(String(describing: error), privacy: .public)")
                    reply.resume(.failure(.stateUnavailable))
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + replyTimeout) { reply.resume(.failure(.agentUnreachable)) }
        }
        return try result.get()
    }
}

/// 別のスレッドから届く答え・エラー・時間切れのうち、最初の 1 つだけを待っている側に返す。
private final class SingleReply<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value) {
        lock.lock()
        let target = continuation
        continuation = nil
        lock.unlock()
        target?.resume(returning: value)
    }
}
