import Foundation

/// Host（常駐）が落ちて起動し直したときに、拡張が「どのフォルダを見ているか」を伝え直すための決まり。
///
/// 起動し直した Host はどのリポジトリも覚えていない。Finder はバッジを手元に持っているので問い合わせ直さず、
/// 新しいフォルダを開くかショートカットメニューを開くまで監視が始まらない（その間バッジが古いまま）。
/// そこで拡張は、接続が途切れた（相手のプロセスが終わった）ことを知ったら、少し待ってから伝え直す。
///
/// 失敗し続ける相手（起動するたびに落ちる Host）に短い間隔で繰り返さないよう、
/// 前回の伝え直しから `stableAfter` 以内にまた途切れたら、待ち時間を倍にする（`maxDelay` まで）。
/// 利用者が Host を終了したとき（`hostWillQuit`）は、すぐ後の途切れでは伝え直さない
/// （伝え直すと launchd が Host を起動し直し、終了の操作が効かなくなるため）。
public struct HostReconnectPolicy: Equatable, Sendable {
    public let initialDelay: TimeInterval
    public let maxDelay: TimeInterval
    /// 前回の伝え直しからこれだけ途切れずに続けば、待ち時間を最初の値に戻す。
    public let stableAfter: TimeInterval
    /// 終了の知らせを有効とみなす時間。知らせのあと途切れが来なければ、古い知らせとして捨てる。
    public let quitGrace: TimeInterval

    public private(set) var currentDelay: TimeInterval
    private var lastResync: Date?
    private var quitNoticeAt: Date?

    public init(initialDelay: TimeInterval = 2, maxDelay: TimeInterval = 300, stableAfter: TimeInterval = 60, quitGrace: TimeInterval = 10) {
        self.initialDelay = initialDelay
        self.maxDelay = max(maxDelay, initialDelay)
        self.stableAfter = stableAfter
        self.quitGrace = quitGrace
        self.currentDelay = initialDelay
    }

    /// 接続が途切れた。伝え直すまでの待ち時間を返す。伝え直さないときは nil。
    public mutating func interrupted(at now: Date) -> TimeInterval? {
        if consumeQuitNotice(at: now) { return nil }
        if let lastResync, now.timeIntervalSince(lastResync) < stableAfter {
            currentDelay = min(currentDelay * 2, maxDelay)
        } else {
            currentDelay = initialDelay
        }
        lastResync = now.addingTimeInterval(currentDelay)
        return currentDelay
    }

    /// 待ち時間が過ぎて、いま伝え直してよいか。待っている間に終了の知らせが届いていたら false。
    public mutating func shouldResync(at now: Date) -> Bool {
        !consumeQuitNotice(at: now)
    }

    /// Host から「利用者の操作で終了する」と知らされた。
    public mutating func hostWillQuit(at now: Date) {
        quitNoticeAt = now
    }

    private mutating func consumeQuitNotice(at now: Date) -> Bool {
        guard let noticed = quitNoticeAt else { return false }
        quitNoticeAt = nil
        return now.timeIntervalSince(noticed) <= quitGrace
    }
}

/// 伝え直すときに問い合わせ直す項目を選ぶ。
public enum HostResync {
    /// Finder から尋ねられた項目のうち、いま開かれているフォルダ（またはその中）にあるもの。
    /// 閉じたフォルダの項目まで問い合わせると、1 回の伝え直しが重くなるので除く。
    public static func itemsToRequery(known: [String], observedDirectories: Set<String>) -> [String] {
        guard !observedDirectories.isEmpty else { return [] }
        return known.filter { path in
            var current = path
            while true {
                if observedDirectories.contains(current) { return true }
                guard let slash = current.lastIndex(of: "/"), slash != current.startIndex else { return false }
                current = String(current[..<slash])
            }
        }
    }
}

extension IPCConfig {
    /// 利用者の操作で Host が終了することを拡張へ知らせる通知名（落ちたときは届かない）。
    public static let hostWillQuit = Notification.Name("com.seventh-well.terrapin.hostWillQuit")
}
