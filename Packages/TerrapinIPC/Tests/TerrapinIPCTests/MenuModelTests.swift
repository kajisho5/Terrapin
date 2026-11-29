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

    func testEarlyActionsKeepTheirTags() {
        // Finder に渡した番号から操作を引くので、既存の操作の番号は変えてはいけない。
        XCTAssertEqual(MenuAction.clone.tag, 1)
        XCTAssertEqual(MenuAction.commit.tag, 3)
        XCTAssertEqual(MenuAction.settings.tag, 17)
        XCTAssertEqual(MenuAction.merge.tag, 18)
    }

    func testBlameOnlyForSingleTrackedFile() {
        XCTAssertTrue(actions(MenuModel.entries(context: clean, selection: [.clean])).contains(.blame))
        XCTAssertFalse(actions(MenuModel.entries(context: clean, selection: [.clean, .modified])).contains(.blame))
        XCTAssertFalse(actions(MenuModel.entries(context: clean, selection: [.untracked])).contains(.blame))
        XCTAssertFalse(actions(MenuModel.entries(context: clean, selection: [])).contains(.blame))
    }

    func testRenameAndDeleteOnlyForTrackedSelection() {
        let tracked = actions(MenuModel.entries(context: clean, selection: [.modified]))
        XCTAssertTrue(tracked.contains(.rename))
        XCTAssertTrue(tracked.contains(.remove))
        let untracked = actions(MenuModel.entries(context: clean, selection: [.untracked, .ignored]))
        XCTAssertFalse(untracked.contains(.rename))
        XCTAssertFalse(untracked.contains(.remove))
    }

    func testConflictSelectionOffersResolveAtTopLevel() {
        let entries = MenuModel.entries(context: dirty, selection: [.conflict])
        XCTAssertTrue(topTitles(entries).contains("Resolve Conflicts..."))
        XCTAssertFalse(topTitles(MenuModel.entries(context: dirty, selection: [.modified])).contains("Resolve Conflicts..."))
    }

    func testRepositoryWideActionsAreAlwaysInSubmenu() {
        let all = actions(MenuModel.entries(context: clean, selection: []))
        for action in [MenuAction.merge, .rebase, .reflog, .createTag, .refBrowser, .remotes, .bisect, .cleanup, .createPatch, .applyPatch, .export, .status, .submodules, .worktrees, .lfs, .revisionGraph, .repoBrowser, .requestPull, .daemon, .svn] {
            XCTAssertTrue(all.contains(action), action.rawValue)
        }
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
