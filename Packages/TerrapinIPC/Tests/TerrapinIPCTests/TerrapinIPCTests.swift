import XCTest
@testable import TerrapinIPC

final class BadgeStateTests: XCTestCase {
    func testPriorityOrderMatchesDesign() {
        XCTAssertEqual(BadgeState.allCases.sorted(), [.conflict, .modified, .added, .untracked, .clean, .ignored, .none])
    }

    func testHigherPriorityWinsWithMin() {
        XCTAssertEqual(min(BadgeState.clean, BadgeState.modified), .modified)
        XCTAssertEqual(min(BadgeState.conflict, BadgeState.added), .conflict)
    }

    func testNoneHasNoImage() {
        XCTAssertNil(BadgeState.none.imageName)
        XCTAssertEqual(BadgeState.none.badgeIdentifier, "")
        XCTAssertEqual(BadgeState.clean.imageName, "badge-clean")
    }

    func testRawValueRoundTrip() {
        for state in BadgeState.allCases {
            XCTAssertEqual(BadgeState(rawValue: state.rawValue), state)
        }
    }
}

final class ActionRequestTests: XCTestCase {
    func testRoundTripWithJapaneseAndSpaces() throws {
        let request = ActionRequest(
            name: "poc",
            targetPath: "/Users/sample/作業 フォルダ/sample-shop",
            selectedPaths: ["/Users/sample/作業 フォルダ/sample-shop/設計メモ.md", "/tmp/a&b=c?.txt"]
        )
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "terrapin")
        XCTAssertEqual(ActionRequest(url: url), request)
    }

    func testEmptySelection() throws {
        let request = ActionRequest(name: "commit", targetPath: "/tmp/repo", selectedPaths: [])
        XCTAssertEqual(ActionRequest(url: try XCTUnwrap(request.url)), request)
    }

    func testRejectsOtherURLs() throws {
        XCTAssertNil(ActionRequest(url: try XCTUnwrap(URL(string: "https://example.com/action?name=a&target=/tmp"))))
        XCTAssertNil(ActionRequest(url: try XCTUnwrap(URL(string: "terrapin://other?name=a&target=/tmp"))))
        XCTAssertNil(ActionRequest(url: try XCTUnwrap(URL(string: "terrapin://action?target=/tmp"))))
        XCTAssertNil(ActionRequest(url: try XCTUnwrap(URL(string: "terrapin://action?name=a"))))
    }
}

final class PathKeyTests: XCTestCase {
    func testDecomposedJapaneseBecomesComposed() {
        let decomposed = "/tmp/terrapin-test/\u{30C8}\u{3099}キュメント"   // ト + 濁点
        let composed = "/tmp/terrapin-test/\u{30C9}キュメント"            // ド
        XCTAssertNotEqual(Array(decomposed.unicodeScalars), Array(composed.unicodeScalars))
        XCTAssertEqual(Array(PathKey.normalize(path: decomposed).unicodeScalars),
                       Array(PathKey.normalize(path: composed).unicodeScalars))
    }

    func testRemovesDotSegments() {
        XCTAssertEqual(PathKey.normalize(path: "/usr/bin/../lib/./x"), "/usr/lib/x")
    }
}

final class AskPassHelperStateTests: XCTestCase {
    func testRoundTrip() {
        for state in AskPassHelperState.allCases {
            XCTAssertEqual(AskPassHelperState(wireValue: state.rawValue), state)
            XCTAssertEqual(AskPassHelperState(configured: state.configured), state)
        }
        XCTAssertEqual(AskPassHelperState(wireValue: "something"), .unknown)
        XCTAssertNil(AskPassHelperState(wireValue: "").configured)
    }

    func testReplyStatusUnknownIsRefused() {
        for status in AskPassReplyStatus.allCases {
            XCTAssertEqual(AskPassReplyStatus(wireValue: status.rawValue), status)
        }
        XCTAssertEqual(AskPassReplyStatus(wireValue: "yes"), .refused)
    }
}
