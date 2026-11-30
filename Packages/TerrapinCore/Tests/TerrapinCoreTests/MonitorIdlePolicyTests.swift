import XCTest
@testable import TerrapinCore

/// 見られていないリポジトリの監視を止めるかの判定（`MonitorIdlePolicy`）。
final class MonitorIdlePolicyTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let limit = MonitorIdlePolicy.idleLimit

    private func decide(observers: Int = 0, watching: Bool = true, loading: Bool = false, idle: TimeInterval) -> MonitorIdlePolicy.Decision {
        MonitorIdlePolicy.decide(
            observers: observers, isWatching: watching, isLoading: loading, lastSeen: now.addingTimeInterval(-idle), now: now
        )
    }

    func testLimitIsFiveMinutes() {
        XCTAssertEqual(limit, 300)
    }

    func testObservedRepositoryKeepsWatchingHoweverLong() {
        XCTAssertEqual(decide(observers: 1, idle: limit * 10), .keepWatching)
        XCTAssertEqual(decide(observers: 3, idle: 0), .keepWatching)
    }

    func testUnobservedStopsOnlyAfterTheLimit() {
        XCTAssertEqual(decide(idle: limit), .stop)
        XCTAssertEqual(decide(idle: limit + 1), .stop)
        XCTAssertEqual(decide(idle: limit - 60), .checkAgain(after: 60), "残りの時間だけ待って確かめ直す")
        XCTAssertEqual(decide(idle: 0), .checkAgain(after: limit))
    }

    func testRecentQueryPostponesStopping() {
        // Finder で閉じてから 10 分たっていても、1 分前にバッジの問い合わせがあれば（lastSeen が新しくなる）止めない。
        XCTAssertEqual(decide(idle: 60), .checkAgain(after: limit - 60))
    }

    func testNotStoppedWhileLoading() {
        XCTAssertEqual(decide(loading: true, idle: limit * 2), .checkAgain(after: limit))
    }

    func testAlreadyStoppedDoesNothing() {
        XCTAssertEqual(decide(watching: false, idle: limit * 2), .notWatching)
        XCTAssertEqual(decide(observers: 1, watching: false, idle: 0), .notWatching)
    }

    func testFutureLastSeenDoesNotWaitLongerThanTheLimit() {
        XCTAssertEqual(decide(idle: -600), .checkAgain(after: limit))
    }
}
