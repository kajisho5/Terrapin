import Foundation
import XCTest
@testable import TerrapinCore

/// ショートカットの操作が動いている間、アプリの終了を待たせる数え方。
final class ShortcutActivityTests: XCTestCase {
    /// 「少し後で呼ぶ」処理をためておき、テストから手で進める。
    private final class Scheduler {
        var pending: [(delay: TimeInterval, work: () -> Void)] = []

        func runAll() {
            let works = pending
            pending = []
            works.forEach { $0.work() }
        }
    }

    private func makeActivity(_ scheduler: Scheduler) -> ShortcutActivity {
        ShortcutActivity(schedule: { delay, work in scheduler.pending.append((delay, work)) })
    }

    func testIdleCallsImmediatelyAndHasNotStarted() {
        let activity = makeActivity(Scheduler())
        var called = 0
        activity.whenIdle { called += 1 }
        XCTAssertEqual(called, 1)
        XCTAssertFalse(activity.hasStarted)
    }

    func testWaitsUntilTheActionEndsAndThenALittleLonger() {
        let scheduler = Scheduler()
        let activity = makeActivity(scheduler)
        var called = 0
        activity.begin()
        XCTAssertTrue(activity.hasStarted)
        activity.whenIdle { called += 1 }
        XCTAssertEqual(called, 0)
        activity.end()
        // 終わった直後には呼ばない（結果を返し終えるのを待つ）。
        XCTAssertEqual(called, 0)
        XCTAssertEqual(scheduler.pending.map(\.delay), [ShortcutActivity.lingerAfterLastAction])
        scheduler.runAll()
        XCTAssertEqual(called, 1)
        // 1 度始まったことは、終わった後も覚えている。
        XCTAssertTrue(activity.hasStarted)
    }

    func testWaitsForEveryRunningAction() {
        let scheduler = Scheduler()
        let activity = makeActivity(scheduler)
        var called = 0
        activity.begin()
        activity.begin()
        activity.whenIdle { called += 1 }
        activity.end()
        XCTAssertTrue(scheduler.pending.isEmpty)
        activity.end()
        scheduler.runAll()
        XCTAssertEqual(called, 1)
    }

    /// 待っている間に次の操作が始まったら、それが終わるまで待ち直す。
    func testWaitsAgainWhenAnotherActionStartsMeanwhile() {
        let scheduler = Scheduler()
        let activity = makeActivity(scheduler)
        var called = 0
        activity.begin()
        activity.whenIdle { called += 1 }
        activity.end()
        activity.begin()
        scheduler.runAll()
        XCTAssertEqual(called, 0)
        activity.end()
        scheduler.runAll()
        XCTAssertEqual(called, 1)
    }
}
