import XCTest
@testable import TerrapinCore

/// 時間のかかった操作の通知の、出すかどうかの判断と文面。名前はすべて架空。
final class CompletionNoticeTests: XCTestCase {
    private func notifies(
        enabled: Bool = true, duration: TimeInterval = 45, front: Bool = false, outcome: CompletionNotice.Outcome = .succeeded
    ) -> Bool {
        CompletionNotice.shouldNotify(enabled: enabled, duration: duration, windowIsFrontmost: front, outcome: outcome)
    }

    func testNotifiesLongOperationInBackground() {
        XCTAssertTrue(notifies())
        XCTAssertTrue(notifies(outcome: .failed))
    }

    func testDoesNotNotifyWhenSettingIsOff() {
        XCTAssertFalse(notifies(enabled: false))
        XCTAssertFalse(notifies(enabled: false, outcome: .failed))
    }

    func testDoesNotNotifyShortOperation() {
        XCTAssertFalse(notifies(duration: 29.9))
        XCTAssertTrue(notifies(duration: 30))
        XCTAssertFalse(notifies(duration: 0))
    }

    func testDoesNotNotifyWhenWindowIsFrontmost() {
        XCTAssertFalse(notifies(front: true))
        XCTAssertFalse(notifies(front: true, outcome: .failed))
    }

    func testDoesNotNotifyCancelledOperation() {
        XCTAssertFalse(notifies(outcome: .cancelled))
    }

    func testMinimumDurationCanBeReplaced() {
        XCTAssertTrue(CompletionNotice.shouldNotify(
            enabled: true, duration: 0.2, windowIsFrontmost: false, outcome: .succeeded, minimumDuration: 0
        ))
        XCTAssertFalse(CompletionNotice.shouldNotify(
            enabled: true, duration: 45, windowIsFrontmost: false, outcome: .succeeded, minimumDuration: 60
        ))
        XCTAssertEqual(CompletionNotice.minimumDuration, 30)
    }

    func testMinimumDurationOverrideReadsOnlyUsableNumbers() {
        XCTAssertEqual(CompletionNotice.minimumDurationOverride("0"), 0)
        XCTAssertEqual(CompletionNotice.minimumDurationOverride("2.5"), 2.5)
        XCTAssertNil(CompletionNotice.minimumDurationOverride(nil))
        XCTAssertNil(CompletionNotice.minimumDurationOverride(""))
        XCTAssertNil(CompletionNotice.minimumDurationOverride("-1"))
        XCTAssertNil(CompletionNotice.minimumDurationOverride("soon"))
        XCTAssertNil(CompletionNotice.minimumDurationOverride("inf"))
    }

    func testAsksForPermissionOnlyWhenTurningOnForTheFirstTime() {
        XCTAssertTrue(CompletionNotice.shouldRequestAuthorization(enabling: true, authorization: .notDetermined))
        XCTAssertFalse(CompletionNotice.shouldRequestAuthorization(enabling: true, authorization: .denied))
        XCTAssertFalse(CompletionNotice.shouldRequestAuthorization(enabling: true, authorization: .authorized))
        XCTAssertFalse(CompletionNotice.shouldRequestAuthorization(enabling: false, authorization: .notDetermined))
    }

    func testDeniedNoteOnlyWhenOnAndDenied() {
        XCTAssertTrue(CompletionNotice.showsDeniedNote(enabled: true, authorization: .denied))
        XCTAssertFalse(CompletionNotice.showsDeniedNote(enabled: false, authorization: .denied))
        XCTAssertFalse(CompletionNotice.showsDeniedNote(enabled: true, authorization: .authorized))
        XCTAssertFalse(CompletionNotice.showsDeniedNote(enabled: true, authorization: .notDetermined))
    }

    func testContentShowsOperationAndFolderNameOnly() {
        let done = CompletionNotice.content(for: CompletionNotice.Completion(
            operation: "Push", repositoryPath: "/Users/sample/Dev/sample-shop", duration: 40, outcome: .succeeded
        ))
        XCTAssertEqual(done.title, "Push が終わりました")
        XCTAssertEqual(done.body, "sample-shop")
        let failed = CompletionNotice.content(for: CompletionNotice.Completion(
            operation: "Clone", repositoryPath: "/Users/sample/Dev/sample-shop", duration: 40, outcome: .failed
        ))
        XCTAssertEqual(failed.title, "Clone に失敗しました")
        XCTAssertEqual(failed.body, "sample-shop")
        for text in [done.title, done.body, failed.title, failed.body] {
            XCTAssertFalse(text.contains("/"), "場所や URL を出さない: \(text)")
        }
    }

    func testRepositoryNameDropsControlCharacters() {
        XCTAssertEqual(CompletionNotice.repositoryName(forPath: "/tmp/sample\nshop"), "sample shop")
        XCTAssertEqual(CompletionNotice.repositoryName(forPath: "/tmp/サンプル 店舗/"), "サンプル 店舗")
    }
}
