import Foundation

/// このプロセスで動いているショートカットの操作の数。
///
/// 直接起動されたアプリは、用件を常駐へ渡すとすぐ終了する（`AppDelegate.forwardAndQuit`）。システムがショートカットの実行のために
/// アプリを起動したときに、結果を返す前に終了しないよう、動いている操作が無くなるまで終了を待たせる。
public final class ShortcutActivity: @unchecked Sendable {
    public static let shared = ShortcutActivity()

    /// 最後の操作が終わってから、終了してよいと知らせるまでの時間（結果をシステムへ返し終えるのを待つ）。
    public static let lingerAfterLastAction: TimeInterval = 1

    private let lock = NSLock()
    private var running = 0
    private var started = false
    private var idleWaiters: [() -> Void] = []
    /// 少し後で処理を呼ぶ道具（テストでは、時間を待たずに手で進める）。
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void

    public init(
        schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        self.schedule = schedule
    }

    /// このプロセスで、ショートカットの操作が 1 度でも始まったか。
    public var hasStarted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return started
    }

    public func begin() {
        lock.lock()
        running += 1
        started = true
        lock.unlock()
    }

    public func end() {
        lock.lock()
        precondition(running > 0, "end() without begin()")
        running -= 1
        let waiters = running == 0 ? idleWaiters : []
        if running == 0 { idleWaiters = [] }
        lock.unlock()
        guard !waiters.isEmpty else { return }
        // 待っている間に次の操作が始まっていたら、もう一度待ち直す。
        schedule(Self.lingerAfterLastAction) {
            for waiter in waiters { self.whenIdle(waiter) }
        }
    }

    /// 動いている操作が無ければすぐに、あれば全部が終わって少し経った後に `action` を呼ぶ。
    public func whenIdle(_ action: @escaping () -> Void) {
        lock.lock()
        if running == 0 {
            lock.unlock()
            action()
        } else {
            idleWaiters.append(action)
            lock.unlock()
        }
    }
}
