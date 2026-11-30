import Foundation

/// どこからも見られていないリポジトリの、ファイル監視（FSEvents）を止めるかどうかの決め方。
///
/// 「見られている」は、Finder がそのリポジトリの中のフォルダを開いている（拡張の `beginObservingDirectory` から
/// `endObservingDirectory` までの数が 1 以上）こと。閉じたあとも、バッジやショートカットメニューの問い合わせが来れば
/// その時刻から数え直す。常駐（`RepositoryStore`）は、止めたリポジトリを次に問い合わせられたときに読み直し、監視を再開する。
public enum MonitorIdlePolicy {
    /// 見られなくなってから監視を止めるまでの時間（秒）。
    ///
    /// すぐ止めると、Finder でフォルダを行き来するたび（親へ戻って、また入る）に、状態の読み直し（大きなリポジトリでは
    /// `git status` と追跡ファイルの一覧で数百ミリ秒〜数秒）と監視の作り直しが起きて遅くなる。
    /// 一方で、閉じたまま何時間も監視を続けると、そのリポジトリでのビルドなどの変更のたびに読み直しが走り、
    /// 状態も持ち続ける。行き来の間はふつう数分に収まるので、5 分にする。
    public static let idleLimit: TimeInterval = 5 * 60

    public enum Decision: Equatable, Sendable {
        /// 見られている。止めない（見られなくなったときに数え始める）。
        case keepWatching
        /// まだ時間がたっていない、または読み込みの最中。この秒数たったら確かめ直す。
        case checkAgain(after: TimeInterval)
        /// 止める。
        case stop
        /// もう監視していない。何もしない。
        case notWatching
    }

    /// - Parameters:
    ///   - observers: Finder が開いている、そのリポジトリの中のフォルダの数。
    ///   - isWatching: 監視中か。
    ///   - isLoading: 状態を読み込んでいる最中か（終わると監視を始め直すことがあるので、その間は止めない）。
    ///   - lastSeen: 最後に見られた時刻（Finder が閉じた時刻、または最後の問い合わせの時刻）。
    ///   - now: 今の時刻。
    public static func decide(
        observers: Int, isWatching: Bool, isLoading: Bool, lastSeen: Date, now: Date, idleLimit: TimeInterval = idleLimit
    ) -> Decision {
        guard isWatching else { return .notWatching }
        if observers > 0 { return .keepWatching }
        if isLoading { return .checkAgain(after: idleLimit) }
        let idle = now.timeIntervalSince(lastSeen)
        if idle >= idleLimit { return .stop }
        // 時計が戻ったときなど、最後の時刻が未来でも待ちすぎないように上限を付ける。
        return .checkAgain(after: min(idleLimit, idleLimit - idle))
    }
}
