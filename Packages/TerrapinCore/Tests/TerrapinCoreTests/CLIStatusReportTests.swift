import Foundation
import TerrapinIPC
import XCTest
@testable import TerrapinCore

/// `terrapin status` の JSON の形（docs/CLI.md に書いた形を壊さない）と、作れないときの扱い。
final class CLIStatusReportTests: XCTestCase {
    private let root = "/Users/sample/Dev/sample-shop"

    private func context(
        branch: String? = "feature/payment", ahead: Int? = 2, behind: Int? = 1,
        operation: MenuOngoingOperation? = nil, conflicts: Bool = false,
        changes: MenuChangeCounts? = MenuChangeCounts(conflicted: 0, modified: 1, added: 1, untracked: 2)
    ) -> MenuContext {
        MenuContext(
            isInsideRepository: true, repositoryRoot: root, branch: branch, hasChanges: true,
            ahead: ahead, behind: behind, ongoingOperation: operation, hasConflicts: conflicts, changes: changes
        )
    }

    func testJSONShapeIsStable() throws {
        let report = try CLIStatusReport.make(path: root + "/Sources", context: context()).get()
        XCTAssertEqual(report.json(), """
        {
          "branch" : "feature/payment",
          "changes" : {
            "added" : 1,
            "conflicted" : 0,
            "modified" : 1,
            "total" : 4,
            "untracked" : 2
          },
          "hasChanges" : true,
          "hasConflicts" : false,
          "ongoingOperation" : null,
          "path" : "/Users/sample/Dev/sample-shop/Sources",
          "repositoryRoot" : "/Users/sample/Dev/sample-shop",
          "schemaVersion" : 1,
          "upstream" : {
            "ahead" : 2,
            "behind" : 1
          }
        }
        """)
    }

    /// 持ち主の違うフォルダ（safe.directory）は、「読めていない」と区別して理由を出す。
    func testOwnershipProblemIsReportedWithItsReason() {
        let refused = MenuContext(
            isInsideRepository: true, repositoryRoot: root, branch: nil, hasChanges: false, hasOwnershipProblem: true
        )
        guard case .failure(let error) = CLIStatusReport.make(path: root, context: refused) else {
            return XCTFail("読めていないのに状態を作った")
        }
        XCTAssertEqual(error, CLIStatusReport.ownershipProblem)
        XCTAssertEqual(error.exitCode, .failure)
        XCTAssertTrue(error.message.contains("safe.directory"), error.message)
        XCTAssertNotEqual(error, CLIStatusReport.stateUnavailable)
    }

    func testNullsAreKeptAsKeys() throws {
        let report = try CLIStatusReport.make(
            path: root, context: context(branch: nil, ahead: nil, behind: nil, operation: .cherryPick, conflicts: true)
        ).get()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(report.json().utf8)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), [
            "schemaVersion", "path", "repositoryRoot", "branch", "upstream", "changes", "hasChanges", "hasConflicts", "ongoingOperation",
        ])
        XCTAssertTrue(object["branch"] is NSNull)
        XCTAssertTrue(object["upstream"] is NSNull)
        XCTAssertEqual(object["ongoingOperation"] as? String, "cherry-pick")
        XCTAssertEqual(object["hasConflicts"] as? Bool, true)
        XCTAssertEqual(object["schemaVersion"] as? Int, 1)
    }

    func testOngoingOperationNamesMatchTheDocument() {
        // docs/CLI.md に並べた名前（MenuContext の JSON と同じ）。
        XCTAssertEqual(MenuOngoingOperation.allCases.map(\.rawValue), ["merge", "rebase", "cherry-pick", "revert", "bisect", "am"])
    }

    func testOnlyOneOfAheadBehindMeansNoUpstream() throws {
        let report = try CLIStatusReport.make(path: root, context: context(ahead: 1, behind: nil)).get()
        XCTAssertNil(report.upstream)
    }

    func testStateNotReadIsAFailureNotZeroes() {
        // 常駐がまだ状態を読めていないときは、0 件などの値を作らずに失敗にする。
        let result = CLIStatusReport.make(path: root, context: context(changes: nil))
        XCTAssertEqual(result, .failure(CLIStatusReport.stateUnavailable))
        XCTAssertEqual(CLIStatusReport.stateUnavailable.exitCode, .failure)
    }

    func testOldAgentWithoutChangesIsAFailure() throws {
        // この項目を知らない古い常駐の答え。
        let json = #"{"isInsideRepository":true,"repositoryRoot":"/Users/sample/Dev/sample-shop","branch":"main","hasChanges":true}"#
        let decoded = try JSONDecoder().decode(MenuContext.self, from: Data(json.utf8))
        XCTAssertNil(decoded.changes)
        XCTAssertEqual(CLIStatusReport.make(path: root, context: decoded), .failure(CLIStatusReport.stateUnavailable))
    }

    func testOutsideRepository() {
        let result = CLIStatusReport.make(path: "/Users/sample/Downloads", context: .outside)
        XCTAssertEqual(result, .failure(CLIError("not inside a Git repository: /Users/sample/Downloads", exitCode: .notInRepository)))
    }

    func testText() throws {
        let report = try CLIStatusReport.make(path: root, context: context(operation: .merge)).get()
        XCTAssertEqual(report.text(), """
        Repository: /Users/sample/Dev/sample-shop
        Branch: feature/payment
        Upstream: 2 ahead, 1 behind
        In progress: Merge
        Changes: 4 (conflicted 0, modified 1, added 1, untracked 2)
        """)
        let detached = try CLIStatusReport.make(
            path: root, context: context(branch: nil, ahead: 0, behind: 0, changes: .zero)
        ).get()
        XCTAssertEqual(detached.text(), """
        Repository: /Users/sample/Dev/sample-shop
        Branch: (detached HEAD)
        Upstream: up to date
        Changes: 0 (conflicted 0, modified 0, added 0, untracked 0)
        """)
        let noUpstream = try CLIStatusReport.make(path: root, context: context(ahead: nil, behind: nil)).get()
        XCTAssertTrue(noUpstream.text().contains("Upstream: none"))
    }

    // MARK: - 変更の数（常駐が持つ値の作り方）

    func testChangeCountsFromStatusEntries() {
        let entries = [
            StatusEntry(path: "CartView.swift", state: .modified, xy: ".M"),
            StatusEntry(path: "BadgeLabel.swift", state: .added, xy: "A."),
            StatusEntry(path: "scratch notes.txt", state: .untracked, xy: "??"),
            StatusEntry(path: "drafts", state: .untracked, isDirectory: true, xy: "??"),
            StatusEntry(path: "Merge.swift", state: .conflict, xy: "UU"),
            StatusEntry(path: "build", state: .ignored, isDirectory: true, xy: "!!"),
        ]
        let counts = StatusService.changeCounts(of: entries)
        XCTAssertEqual(counts, MenuChangeCounts(conflicted: 1, modified: 1, added: 1, untracked: 2))
        XCTAssertEqual(counts.total, 5)
    }

    func testMenuContextRoundTripsChanges() throws {
        let original = context()
        let decoded = try JSONDecoder().decode(MenuContext.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
    }
}
