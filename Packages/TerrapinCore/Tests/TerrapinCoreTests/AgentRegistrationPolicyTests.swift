import XCTest
import TerrapinIPC
@testable import TerrapinCore

final class AgentRegistrationPolicyTests: XCTestCase {
    private func identity(_ bundle: String, _ version: String?) -> AgentIdentity {
        AgentIdentity(
            bundlePath: bundle, executablePath: bundle + "/Contents/MacOS/Terrapin",
            bundleVersion: version, shortVersion: version.map { "0.\($0)" }
        )
    }

    private func decide(own: AgentIdentity, agent: AgentIdentity?, exists: Bool = true) -> AgentRegistrationDecision {
        AgentRegistrationPolicy.decide(own: own, agent: agent, agentBundleExists: exists)
    }

    func testSameLocationAndVersionKeeps() {
        let app = identity("/Applications/Terrapin.app", "12")
        XCTAssertEqual(decide(own: app, agent: app), .keep(.same))
    }

    func testOldAgentThatCannotAnswerIsReregistered() {
        XCTAssertEqual(decide(own: identity("/Applications/Terrapin.app", "12"), agent: nil), .reregister(.agentDidNotAnswer))
    }

    func testMovedAppIsReregistered() {
        let own = identity("/Applications/Tools/Terrapin.app", "12")
        let agent = identity("/Applications/Terrapin.app", "12")
        XCTAssertEqual(decide(own: own, agent: agent, exists: false), .reregister(.agentBundleMissing))
    }

    func testMissingAgentBundleWinsOverVersionOrder() {
        let own = identity("/Users/tester/Applications/Terrapin.app", "10")
        let agent = identity("/Applications/Terrapin.app", "12")
        XCTAssertEqual(decide(own: own, agent: agent, exists: false), .reregister(.agentBundleMissing))
    }

    func testReplacedInPlaceIsReregisteredEvenWhenOlderOnDisk() {
        let path = "/Applications/Terrapin.app"
        XCTAssertEqual(decide(own: identity(path, "13"), agent: identity(path, "12")), .reregister(.replacedInPlace))
        XCTAssertEqual(decide(own: identity(path, "11"), agent: identity(path, "12")), .reregister(.replacedInPlace))
    }

    func testNewerCopyElsewhereTakesOver() {
        let own = identity("/Users/tester/Applications/Terrapin.app", "13")
        let agent = identity("/Applications/Terrapin.app", "12")
        XCTAssertEqual(decide(own: own, agent: agent), .reregister(.ownIsNewer))
    }

    func testOlderCopyElsewhereDoesNotTakeOver() {
        let own = identity("/Users/tester/Downloads/Terrapin.app", "11")
        let agent = identity("/Applications/Terrapin.app", "12")
        XCTAssertEqual(decide(own: own, agent: agent), .keep(.agentIsNewer))
    }

    func testSameVersionElsewhereKeeps() {
        let own = identity("/Users/tester/Applications/Terrapin.app", "12")
        let agent = identity("/Applications/Terrapin.app", "12")
        XCTAssertEqual(decide(own: own, agent: agent), .keep(.sameVersionElsewhere))
    }

    func testUncomparableVersionsKeep() {
        let own = identity("/Users/tester/Applications/Terrapin.app", "12-beta")
        let agent = identity("/Applications/Terrapin.app", "12")
        XCTAssertEqual(decide(own: own, agent: agent), .keep(.versionsNotComparable))
        XCTAssertEqual(decide(own: identity("/a/Terrapin.app", nil), agent: agent), .keep(.versionsNotComparable))
    }

    func testTemporaryLocationNeverTakesOver() {
        let agent = identity("/Applications/Terrapin.app", "12")
        let dmg = identity("/Volumes/Terrapin/Terrapin.app", "13")
        let translocated = identity("/private/var/folders/xy/abc/T/AppTranslocation/0000-1111/d/Terrapin.app", "13")
        XCTAssertEqual(decide(own: dmg, agent: agent), .keep(.ownLocationIsTemporary))
        XCTAssertEqual(decide(own: translocated, agent: nil), .keep(.ownLocationIsTemporary))
        XCTAssertEqual(decide(own: dmg, agent: agent, exists: false), .keep(.ownLocationIsTemporary))
    }

    func testCompareVersions() {
        XCTAssertEqual(AgentRegistrationPolicy.compareVersions("1.10", "1.9"), .orderedDescending)
        XCTAssertEqual(AgentRegistrationPolicy.compareVersions("1.2", "1.2.0"), .orderedSame)
        XCTAssertEqual(AgentRegistrationPolicy.compareVersions("2", "10"), .orderedAscending)
        XCTAssertNil(AgentRegistrationPolicy.compareVersions("1.2a", "1.2"))
        XCTAssertNil(AgentRegistrationPolicy.compareVersions("", "1"))
        XCTAssertNil(AgentRegistrationPolicy.compareVersions("1..2", "1.2"))
    }

    func testIdentityRoundTripsThroughJSON() throws {
        let original = identity("/Applications/Terrapin.app", "12")
        let decoded = try JSONDecoder().decode(AgentIdentity.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(original.versionText, "0.12 (12)")
        XCTAssertEqual(identity("/a/Terrapin.app", nil).versionText, "不明")
    }
}
