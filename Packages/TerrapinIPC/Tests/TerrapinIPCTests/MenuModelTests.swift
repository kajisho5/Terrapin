import XCTest
@testable import TerrapinIPC

final class MenuModelTests: XCTestCase {
    private func actions(_ entries: [MenuEntry]) -> [MenuAction] {
        entries.flatMap { entry -> [MenuAction] in
            switch entry {
            case .action(let action, _): return [action]
            case .separator: return []
            case .submenu(_, let children): return actions(children)
            }
        }
    }

    private func topTitles(_ entries: [MenuEntry]) -> [String] {
        entries.map { entry in
            switch entry {
            case .action(_, let title): return title
            case .separator: return "-"
            case .submenu(let title, _): return title + " ▸"
            }
        }
    }

    private let clean = MenuContext(isInsideRepository: true, repositoryRoot: "/Users/sample/Dev/sample-shop", branch: "feature/cart-badge", hasChanges: false)
    private let dirty = MenuContext(isInsideRepository: true, repositoryRoot: "/Users/sample/Dev/sample-shop", branch: "main", hasChanges: true)

    func testUnknownContextOffersOnlySettings() {
        XCTAssertEqual(actions(MenuModel.entries(context: nil, selection: [])), [.settings])
    }

    func testOutsideRepository() {
        let entries = MenuModel.entries(context: .outside, selection: [.none])
        XCTAssertEqual(topTitles(entries), ["Git Clone...", "Git Create repository here (init)"])
    }

    func testInsideCleanRepository() {
        let entries = MenuModel.entries(context: clean, selection: [])
        XCTAssertEqual(topTitles(entries), ["Git Commit -> \"feature/cart-badge\"...", "Git Sync (Pull / Push)...", "Terrapin ▸"])
        let all = actions(entries)
        XCTAssertFalse(all.contains(.diff))
        XCTAssertFalse(all.contains(.revert))
        XCTAssertFalse(all.contains(.add))
        XCTAssertFalse(all.contains(.clone))
        XCTAssertEqual(all.last, .settings)
    }

    func testDiffOnlyWhenChangedFileIsSelected() {
        XCTAssertTrue(actions(MenuModel.entries(context: dirty, selection: [.clean, .modified])).contains(.diff))
        XCTAssertTrue(actions(MenuModel.entries(context: dirty, selection: [.conflict])).contains(.diff))
        XCTAssertFalse(actions(MenuModel.entries(context: dirty, selection: [.clean, .untracked])).contains(.diff))
        XCTAssertFalse(actions(MenuModel.entries(context: dirty, selection: [])).contains(.diff))
    }

    func testRevertOnlyWhenRepositoryHasChanges() {
        XCTAssertTrue(actions(MenuModel.entries(context: dirty, selection: [])).contains(.revert))
        XCTAssertFalse(actions(MenuModel.entries(context: clean, selection: [])).contains(.revert))
    }

    func testAddAndIgnoreOnlyForUntrackedSelection() {
        let with = actions(MenuModel.entries(context: clean, selection: [.untracked]))
        XCTAssertTrue(with.contains(.add))
        XCTAssertTrue(with.contains(.ignore))
        let without = actions(MenuModel.entries(context: clean, selection: [.modified]))
        XCTAssertFalse(without.contains(.add))
        XCTAssertFalse(without.contains(.ignore))
    }

    func testDetachedHeadTitle() {
        let detached = MenuContext(isInsideRepository: true, repositoryRoot: "/repo", branch: nil, hasChanges: false)
        XCTAssertEqual(topTitles(MenuModel.entries(context: detached, selection: [])).first, "Git Commit...")
    }

    func testTagsRoundTripAndAreUnique() {
        XCTAssertEqual(Set(MenuAction.allCases.map(\.tag)).count, MenuAction.allCases.count)
        for action in MenuAction.allCases {
            XCTAssertEqual(MenuAction(tag: action.tag), action)
            XCTAssertEqual(MenuAction(rawValue: action.rawValue), action)
        }
        XCTAssertNil(MenuAction(tag: 0))
        XCTAssertNil(MenuAction(tag: MenuAction.allCases.count + 1))
    }

    func testContextSurvivesEncoding() throws {
        let data = try JSONEncoder().encode(dirty)
        XCTAssertEqual(try JSONDecoder().decode(MenuContext.self, from: data), dirty)
    }
}
