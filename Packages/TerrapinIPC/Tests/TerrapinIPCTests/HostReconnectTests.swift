import XCTest
@testable import TerrapinIPC

final class HostReconnectPolicyTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testFirstInterruptionWaitsInitialDelay() {
        var policy = HostReconnectPolicy(initialDelay: 2, maxDelay: 300, stableAfter: 60)
        XCTAssertEqual(policy.interrupted(at: start), 2)
        XCTAssertTrue(policy.shouldResync(at: start.addingTimeInterval(2)))
    }

    func testRepeatedCrashesBackOffUpToMaximum() throws {
        var policy = HostReconnectPolicy(initialDelay: 2, maxDelay: 30, stableAfter: 60)
        var now = start
        var delays: [TimeInterval] = []
        for _ in 0..<7 {
            let delay = try XCTUnwrap(policy.interrupted(at: now))
            delays.append(delay)
            // 伝え直した 1 秒後にまた落ちる Host。
            now = now.addingTimeInterval(delay + 1)
        }
        XCTAssertEqual(delays, [2, 4, 8, 16, 30, 30, 30])
    }

    func testStableConnectionResetsDelay() {
        var policy = HostReconnectPolicy(initialDelay: 2, maxDelay: 300, stableAfter: 60)
        XCTAssertEqual(policy.interrupted(at: start), 2)
        XCTAssertEqual(policy.interrupted(at: start.addingTimeInterval(5)), 4)
        // 前回の伝え直しから 60 秒以上たってからの途切れは、別の出来事として最初の待ち時間に戻す。
        XCTAssertEqual(policy.interrupted(at: start.addingTimeInterval(5 + 4 + 61)), 2)
    }

    func testQuitNoticeBeforeInterruptionSkipsResync() {
        var policy = HostReconnectPolicy(quitGrace: 10)
        policy.hostWillQuit(at: start)
        XCTAssertNil(policy.interrupted(at: start.addingTimeInterval(0.1)))
        // 知らせは 1 回分だけ。次に落ちたときは伝え直す。
        XCTAssertNotNil(policy.interrupted(at: start.addingTimeInterval(100)))
    }

    func testQuitNoticeAfterInterruptionCancelsPendingResync() {
        var policy = HostReconnectPolicy(initialDelay: 2, quitGrace: 10)
        XCTAssertEqual(policy.interrupted(at: start), 2)
        policy.hostWillQuit(at: start.addingTimeInterval(0.2))
        XCTAssertFalse(policy.shouldResync(at: start.addingTimeInterval(2)))
    }

    func testStaleQuitNoticeIsIgnored() {
        var policy = HostReconnectPolicy(initialDelay: 2, quitGrace: 10)
        policy.hostWillQuit(at: start)
        // 終了の知らせから長くたって落ちたのは、利用者が終了させたのではない。
        XCTAssertEqual(policy.interrupted(at: start.addingTimeInterval(3600)), 2)
        XCTAssertTrue(policy.shouldResync(at: start.addingTimeInterval(3602)))
    }

    func testMaxDelayIsNeverBelowInitialDelay() {
        let policy = HostReconnectPolicy(initialDelay: 5, maxDelay: 1)
        XCTAssertEqual(policy.maxDelay, 5)
    }
}

final class HostResyncTests: XCTestCase {
    func testKeepsItemsInsideObservedDirectories() {
        let known = [
            "/Users/sample/garden/README.md",
            "/Users/sample/garden/Sources/Plant.swift",
            "/Users/sample/garden",
            "/Users/sample/orchard/Tree.swift",
            "/Users/sample/garden-tools/Rake.swift",
        ]
        let result = HostResync.itemsToRequery(known: known, observedDirectories: ["/Users/sample/garden"])
        XCTAssertEqual(Set(result), [
            "/Users/sample/garden/README.md",
            "/Users/sample/garden/Sources/Plant.swift",
            "/Users/sample/garden",
        ])
    }

    func testNothingObservedMeansNothingToRequery() {
        XCTAssertEqual(HostResync.itemsToRequery(known: ["/Users/sample/garden/README.md"], observedDirectories: []), [])
    }

    func testJapaneseAndSpacesInPaths() {
        let known = ["/Users/sample/作業 フォルダ/庭/設計メモ.md", "/Users/sample/作業 フォルダ/別/メモ.md"]
        let result = HostResync.itemsToRequery(known: known, observedDirectories: ["/Users/sample/作業 フォルダ/庭"])
        XCTAssertEqual(result, ["/Users/sample/作業 フォルダ/庭/設計メモ.md"])
    }

    func testRootPathIsNotMatchedByAccident() {
        XCTAssertEqual(HostResync.itemsToRequery(known: ["/README.md"], observedDirectories: ["/Users"]), [])
    }
}
