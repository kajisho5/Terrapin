import XCTest
@testable import TerrapinIPC

final class MenuModelTests: XCTestCase {
    private func actions(_ entries: [MenuEntry]) -> [MenuAction] {
        entries.flatMap { entry -> [MenuAction] in
            switch entry {
            case .action(let action, _): return [action]
            case .separator, .info: return []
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
            case .info(let title): return "[" + title + "]"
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
        for action in [MenuAction.merge, .rebase, .reflog, .undoLast, .createTag, .refBrowser, .branchCleanup, .remotes, .bisect, .cleanup, .createPatch, .applyPatch, .export, .status, .submodules, .worktrees, .lfs, .revisionGraph, .repoBrowser, .requestPull, .daemon, .svn] {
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

    // MARK: - 持ち主の違うフォルダ（safe.directory）

    private let refused = MenuContext(
        isInsideRepository: true, repositoryRoot: "/Volumes/Shared/sample-shop", branch: nil, hasChanges: false,
        hasOwnershipProblem: true
    )

    /// git が何も読ませないので、理由と「信頼して足す」の入口と設定だけを出す（ほかの操作は同じ理由で失敗する）。
    func testOwnershipProblemOffersOnlyTheReasonAndTheTrustAction() {
        let entries = MenuModel.entries(context: refused, selection: [.none])
        XCTAssertEqual(topTitles(entries), [
            "[持ち主の違うフォルダのため、git が状態を読ませません]", "Trust This Folder (safe.directory)...", "-", "Terrapin ▸",
        ])
        XCTAssertEqual(actions(entries), [.safeDirectory, .settings])
    }

    func testToolbarWithOwnershipProblemDoesNotShowUnreadState() {
        let entries = MenuModel.toolbarEntries(context: refused)
        XCTAssertEqual(topTitles(entries), [
            "[持ち主の違うフォルダのため、git が状態を読ませません]", "Trust This Folder (safe.directory)...", "-", "Settings...",
        ])
        XCTAssertFalse(infoTitles(entries).contains("変更なし"), "読めていない状態を「変更なし」と出さない")
    }

    func testTrustActionIsNotOfferedWithoutOwnershipProblem() {
        XCTAssertFalse(actions(MenuModel.entries(context: clean, selection: [])).contains(.safeDirectory))
        XCTAssertFalse(actions(MenuModel.entries(context: dirty, selection: [.modified])).contains(.safeDirectory))
        XCTAssertFalse(actions(MenuModel.entries(context: .outside, selection: [])).contains(.safeDirectory))
        XCTAssertFalse(actions(MenuModel.toolbarEntries(context: clean)).contains(.safeDirectory))
    }

    func testOwnershipProblemSurvivesEncodingAndOlderHostReadsAsNoProblem() throws {
        XCTAssertEqual(try JSONDecoder().decode(MenuContext.self, from: JSONEncoder().encode(refused)), refused)
        let json = #"{"isInsideRepository":true,"repositoryRoot":"/repo","branch":"main","hasChanges":true}"#
        XCTAssertFalse(try JSONDecoder().decode(MenuContext.self, from: Data(json.utf8)).hasOwnershipProblem)
    }

    /// 後から足した操作は末尾（すでに Finder に渡した番号がずれない）。
    func testSafeDirectoryActionIsAppendedAtTheEnd() {
        XCTAssertEqual(MenuAction.safeDirectory.rawValue, "safe-directory")
        // リモートのページの 2 つ（44・45）の後ろ。先に足した操作の番号はずらさない。
        XCTAssertEqual(MenuAction.copyRemoteLink.tag + 1, MenuAction.safeDirectory.tag)
        XCTAssertEqual(MenuAction.safeDirectory.tag, 46)
    }

    /// 持ち主が違うときは、origin が読めていたときの値が残っていても、リモートの 2 項目を出さない。
    func testOwnershipProblemHidesRemotePageItems() {
        let context = MenuContext(
            isInsideRepository: true, repositoryRoot: "/Volumes/Shared/sample-shop", branch: nil, hasChanges: false,
            hasRemotePage: true, hasOwnershipProblem: true
        )
        for selection in [[], [BadgeState.clean], [.modified]] {
            let all = actions(MenuModel.entries(context: context, selection: selection, folder: .clean))
            XCTAssertEqual(all, [.safeDirectory, .settings], "\(selection)")
        }
        XCTAssertEqual(try JSONDecoder().decode(MenuContext.self, from: JSONEncoder().encode(context)), context)
    }

    // MARK: - ツールバーのメニュー

    private func infoTitles(_ entries: [MenuEntry]) -> [String] {
        entries.compactMap { entry in
            if case .info(let title) = entry { return title }
            return nil
        }
    }

    func testToolbarWithoutContextOffersOnlySettings() {
        XCTAssertEqual(MenuModel.toolbarEntries(context: nil), [.action(.settings, title: "Settings...")])
    }

    func testToolbarOutsideRepository() {
        XCTAssertEqual(
            topTitles(MenuModel.toolbarEntries(context: .outside)),
            ["Git Clone...", "Git Create repository here (init)", "-", "Settings..."]
        )
    }

    func testToolbarInsideRepositoryShowsInfoThenActions() {
        let context = MenuContext(
            isInsideRepository: true, repositoryRoot: "/Users/sample/Dev/sample-shop", branch: "feature/cart-badge",
            hasChanges: true, ahead: 2, behind: 1
        )
        let entries = MenuModel.toolbarEntries(context: context)
        XCTAssertEqual(topTitles(entries), [
            "[ブランチ: feature/cart-badge]",
            "[上流との差: ↑2 ↓1]",
            "[変更あり]",
            "-",
            "Git Commit -> \"feature/cart-badge\"...",
            "Git Sync (Pull / Push)...",
            "Pull...",
            "Push...",
            "-",
            "Show Log",
            "Check for Modifications",
            "Switch / Checkout...",
            "-",
            "Settings...",
        ])
        XCTAssertEqual(actions(entries), [.commit, .sync, .pull, .push, .log, .status, .switchBranch, .settings])
    }

    func testToolbarActionTitlesMatchContextMenu() {
        // 操作名はショートカットメニューと同じにする。
        let context = MenuContext(isInsideRepository: true, repositoryRoot: "/repo", branch: "main", hasChanges: false, ahead: 0, behind: 0)
        func titles(_ entries: [MenuEntry]) -> [MenuAction: String] {
            var result: [MenuAction: String] = [:]
            func walk(_ entries: [MenuEntry]) {
                for entry in entries {
                    switch entry {
                    case .action(let action, let title): result[action] = title
                    case .submenu(_, let children): walk(children)
                    case .separator, .info: break
                    }
                }
            }
            walk(entries)
            return result
        }
        let toolbar = titles(MenuModel.toolbarEntries(context: context))
        let contextual = titles(MenuModel.entries(context: context, selection: []))
        for (action, title) in toolbar { XCTAssertEqual(contextual[action], title, action.rawValue) }
        let outside = titles(MenuModel.toolbarEntries(context: .outside))
        let contextualOutside = titles(MenuModel.entries(context: .outside, selection: []))
        for (action, title) in outside where action != .settings { XCTAssertEqual(contextualOutside[action], title, action.rawValue) }
    }

    func testToolbarUpstreamLine() {
        func info(ahead: Int?, behind: Int?, branch: String? = "main", changes: Bool = false) -> [String] {
            infoTitles(MenuModel.toolbarEntries(context: MenuContext(
                isInsideRepository: true, repositoryRoot: "/repo", branch: branch, hasChanges: changes, ahead: ahead, behind: behind
            )))
        }
        XCTAssertEqual(info(ahead: nil, behind: nil), ["ブランチ: main", "変更なし"])
        XCTAssertEqual(info(ahead: 0, behind: 0), ["ブランチ: main", "上流との差: 最新", "変更なし"])
        XCTAssertEqual(info(ahead: 3, behind: 0, changes: true), ["ブランチ: main", "上流との差: ↑3", "変更あり"])
        XCTAssertEqual(info(ahead: 0, behind: 4), ["ブランチ: main", "上流との差: ↓4", "変更なし"])
        XCTAssertEqual(info(ahead: nil, behind: nil, branch: nil).first, "ブランチ: （ブランチ上にいません）")
    }

    func testUpstreamText() {
        XCTAssertNil(MenuModel.upstreamText(ahead: nil, behind: nil))
        XCTAssertNil(MenuModel.upstreamText(ahead: 1, behind: nil))
        XCTAssertEqual(MenuModel.upstreamText(ahead: 2, behind: 1), "↑2 ↓1")
        XCTAssertEqual(MenuModel.upstreamText(ahead: 0, behind: 0), "最新")
    }

    func testContextWithUpstreamSurvivesEncoding() throws {
        let context = MenuContext(isInsideRepository: true, repositoryRoot: "/repo", branch: "main", hasChanges: true, ahead: 2, behind: 1)
        let data = try JSONEncoder().encode(context)
        XCTAssertEqual(try JSONDecoder().decode(MenuContext.self, from: data), context)
    }

    func testContextFromOlderHostWithoutUpstreamDecodes() throws {
        // 上流との差を知らない古い Host の JSON。
        let json = #"{"isInsideRepository":true,"repositoryRoot":"/repo","branch":"main","hasChanges":false}"#
        let context = try JSONDecoder().decode(MenuContext.self, from: Data(json.utf8))
        XCTAssertEqual(context, MenuContext(isInsideRepository: true, repositoryRoot: "/repo", branch: "main", hasChanges: false))
        XCTAssertNil(context.ahead)
        XCTAssertNil(context.behind)
    }

    func testNewContextDecodesWithOlderShape() throws {
        // 古い拡張は知らない項目を読み飛ばす。必須の項目が今まで通り入っていることを確かめる。
        struct OlderContext: Decodable, Equatable {
            let isInsideRepository: Bool
            let repositoryRoot: String?
            let branch: String?
            let hasChanges: Bool
        }
        let data = try JSONEncoder().encode(MenuContext(isInsideRepository: true, repositoryRoot: "/repo", branch: "main", hasChanges: true, ahead: 1, behind: 0))
        XCTAssertEqual(
            try JSONDecoder().decode(OlderContext.self, from: data),
            OlderContext(isInsideRepository: true, repositoryRoot: "/repo", branch: "main", hasChanges: true)
        )
    }

    // MARK: - 途中の操作

    private func ongoing(_ operation: MenuOngoingOperation?, changes: Bool = true) -> MenuContext {
        MenuContext(
            isInsideRepository: true, repositoryRoot: "/Users/sample/Dev/sample-shop", branch: "feature/payment",
            hasChanges: changes, ahead: 1, behind: 0, ongoingOperation: operation
        )
    }

    func testOngoingEntriesForEachOperation() {
        XCTAssertEqual(MenuModel.ongoingEntries(nil), [])
        XCTAssertEqual(topTitles(MenuModel.ongoingEntries(.merge)), [
            "[Merge の途中です]", "Resolve Conflicts...", "Continue Merge...", "Abort Merge...", "-",
        ])
        XCTAssertEqual(topTitles(MenuModel.ongoingEntries(.rebase)), [
            "[Rebase の途中です]", "Resolve Conflicts...", "Continue Rebase...", "Skip Current Commit...", "Abort Rebase...", "-",
        ])
        XCTAssertEqual(topTitles(MenuModel.ongoingEntries(.cherryPick)), [
            "[Cherry-pick の途中です]", "Resolve Conflicts...", "Continue Cherry-pick...", "Skip Current Commit...",
            "Abort Cherry-pick...", "-",
        ])
        XCTAssertEqual(topTitles(MenuModel.ongoingEntries(.revert)), [
            "[Revert の途中です]", "Resolve Conflicts...", "Continue Revert...", "Abort Revert...", "-",
        ])
        XCTAssertEqual(topTitles(MenuModel.ongoingEntries(.bisect)), ["[Bisect の途中です]", "Bisect...", "-"])
        XCTAssertEqual(topTitles(MenuModel.ongoingEntries(.applyingPatches)), ["[git am の途中です]", "-"])
    }

    func testContinueSkipAbortOpenConflictsWindow() {
        // 画面なしで直接実行しない。どれも「進行中の操作」の画面を開く。
        for operation in [MenuOngoingOperation.merge, .rebase, .cherryPick, .revert] {
            XCTAssertEqual(Set(actions(MenuModel.ongoingEntries(operation))), [.conflicts], operation.rawValue)
        }
        XCTAssertEqual(actions(MenuModel.ongoingEntries(.bisect)), [.bisect])
        XCTAssertEqual(actions(MenuModel.ongoingEntries(.applyingPatches)), [])
    }

    func testContextMenuStartsWithOngoingOperation() {
        let entries = MenuModel.entries(context: ongoing(.rebase), selection: [.conflict])
        XCTAssertEqual(Array(topTitles(entries).prefix(8)), [
            "[Rebase の途中です]", "Resolve Conflicts...", "Continue Rebase...", "Skip Current Commit...", "Abort Rebase...", "-",
            "Git Commit -> \"feature/payment\"...", "Git Sync (Pull / Push)...",
        ])
        XCTAssertEqual(topTitles(entries).filter { $0 == "Resolve Conflicts..." }.count, 1, "競合したファイルを選んでいても、上の階層に重ねて出さない")
        // 下の階層は今まで通り。
        let all = actions(entries)
        XCTAssertEqual(all.last, .settings)
        XCTAssertTrue(all.contains(.bisect))
    }

    func testContextMenuDuringBisectShowsBisectFirst() {
        let entries = MenuModel.entries(context: ongoing(.bisect, changes: false), selection: [.conflict])
        XCTAssertEqual(Array(topTitles(entries).prefix(4)), ["[Bisect の途中です]", "Bisect...", "-", "Git Commit -> \"feature/payment\"..."])
        XCTAssertTrue(topTitles(entries).contains("Resolve Conflicts..."), "Bisect の欄には無いので、競合を選んだときの項目は今まで通り")
    }

    func testMenusWithoutOngoingOperationAreUnchanged() {
        let plain = MenuContext(
            isInsideRepository: true, repositoryRoot: "/Users/sample/Dev/sample-shop", branch: "feature/payment",
            hasChanges: true, ahead: 1, behind: 0
        )
        XCTAssertEqual(MenuModel.entries(context: ongoing(nil), selection: [.conflict]), MenuModel.entries(context: plain, selection: [.conflict]))
        XCTAssertEqual(MenuModel.toolbarEntries(context: ongoing(nil)), MenuModel.toolbarEntries(context: plain))
    }

    func testToolbarStartsWithOngoingOperation() {
        let entries = MenuModel.toolbarEntries(context: ongoing(.merge))
        XCTAssertEqual(Array(topTitles(entries).prefix(9)), [
            "[Merge の途中です]", "Resolve Conflicts...", "Continue Merge...", "Abort Merge...", "-",
            "[ブランチ: feature/payment]", "[上流との差: ↑1]", "[変更あり]", "-",
        ])
        XCTAssertEqual(Array(topTitles(MenuModel.toolbarEntries(context: ongoing(.bisect))).prefix(3)), ["[Bisect の途中です]", "Bisect...", "-"])
        XCTAssertEqual(actions(MenuModel.toolbarEntries(context: ongoing(.merge))).last, .settings)
    }

    func testContextWithOngoingOperationSurvivesEncoding() throws {
        for operation in MenuOngoingOperation.allCases {
            let context = ongoing(operation)
            let data = try JSONEncoder().encode(context)
            XCTAssertEqual(try JSONDecoder().decode(MenuContext.self, from: data), context, operation.rawValue)
        }
    }

    func testOngoingOperationWireNames() throws {
        // 拡張と Host のあいだの名前。変えると古い相手と食い違う。
        XCTAssertEqual(MenuOngoingOperation.allCases.map(\.rawValue), ["merge", "rebase", "cherry-pick", "revert", "bisect", "am"])
        let data = try JSONEncoder().encode(ongoing(.cherryPick))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["ongoingOperation"] as? String, "cherry-pick")
    }

    func testContextFromOlderHostWithoutOngoingOperationDecodes() throws {
        let json = #"{"isInsideRepository":true,"repositoryRoot":"/repo","branch":"main","hasChanges":true,"ahead":1,"behind":0}"#
        let context = try JSONDecoder().decode(MenuContext.self, from: Data(json.utf8))
        XCTAssertNil(context.ongoingOperation)
        XCTAssertEqual(context, MenuContext(isInsideRepository: true, repositoryRoot: "/repo", branch: "main", hasChanges: true, ahead: 1, behind: 0))
    }

    func testContextWithUnknownOngoingOperationStillDecodes() throws {
        // 新しい Host が足した操作の名前でも、全体は読めて、途中の操作は無しとして扱う。
        let json = #"{"isInsideRepository":true,"repositoryRoot":"/repo","branch":"main","hasChanges":false,"ongoingOperation":"future-operation"}"#
        let context = try JSONDecoder().decode(MenuContext.self, from: Data(json.utf8))
        XCTAssertNil(context.ongoingOperation)
        XCTAssertEqual(context.branch, "main")
    }

    func testContextWithMissingRequiredFieldStillFails() {
        let json = #"{"repositoryRoot":"/repo","hasChanges":false}"#
        XCTAssertThrowsError(try JSONDecoder().decode(MenuContext.self, from: Data(json.utf8)))
    }

    func testNewContextWithOngoingOperationDecodesWithOlderShape() throws {
        struct OlderContext: Decodable, Equatable {
            let isInsideRepository: Bool
            let repositoryRoot: String?
            let branch: String?
            let hasChanges: Bool
            let ahead: Int?
            let behind: Int?
        }
        let data = try JSONEncoder().encode(ongoing(.rebase))
        XCTAssertEqual(
            try JSONDecoder().decode(OlderContext.self, from: data),
            OlderContext(isInsideRepository: true, repositoryRoot: "/Users/sample/Dev/sample-shop", branch: "feature/payment", hasChanges: true, ahead: 1, behind: 0)
        )
    }

    // MARK: - Resolve Conflicts... は 1 回だけ

    /// 下位メニューも含めた、Resolve Conflicts... の数と、出ている場所（"top"・"ongoing"・"submenu"）。
    private func resolvePlaces(_ entries: [MenuEntry]) -> [String] {
        var places: [String] = []
        var inOngoing = false
        for entry in entries {
            switch entry {
            case .info: inOngoing = true
            case .separator: inOngoing = false
            case .action(.conflicts, "Resolve Conflicts..."): places.append(inOngoing ? "ongoing" : "top")
            case .action: break
            case .submenu(_, let children):
                for child in children {
                    if case .action(.conflicts, "Resolve Conflicts...") = child { places.append("submenu") }
                }
            }
        }
        return places
    }

    private func repository(ongoing operation: MenuOngoingOperation? = nil, conflicts: Bool) -> MenuContext {
        MenuContext(
            isInsideRepository: true, repositoryRoot: "/Users/sample/Dev/sample-shop", branch: "feature/payment",
            hasChanges: conflicts, ongoingOperation: operation, hasConflicts: conflicts
        )
    }

    func testResolveIsHiddenWithoutConflictsOrOngoingOperation() {
        XCTAssertEqual(resolvePlaces(MenuModel.entries(context: clean, selection: [])), [])
        XCTAssertEqual(resolvePlaces(MenuModel.entries(context: dirty, selection: [.modified])), [])
        XCTAssertEqual(resolvePlaces(MenuModel.entries(context: repository(conflicts: false), selection: [])), [])
    }

    func testResolveInSubmenuWhenOnlyConflictedFilesRemain() {
        // stash pop の競合など: 途中の操作は無く、競合したファイルも選んでいない。
        XCTAssertEqual(resolvePlaces(MenuModel.entries(context: repository(conflicts: true), selection: [])), ["submenu"])
        XCTAssertEqual(resolvePlaces(MenuModel.entries(context: repository(conflicts: true), selection: [.modified])), ["submenu"])
    }

    func testResolveAtTopOnlyWhenConflictedFileIsSelected() {
        XCTAssertEqual(resolvePlaces(MenuModel.entries(context: repository(conflicts: true), selection: [.conflict])), ["top"])
        // 古い Host（競合の有無を送らない）でも、競合したファイルを選べば出る。
        XCTAssertEqual(resolvePlaces(MenuModel.entries(context: dirty, selection: [.conflict])), ["top"])
    }

    func testResolveOnlyInOngoingSectionDuringResumableOperation() {
        for operation in MenuOngoingOperation.allCases where operation.isResumableInConflictsWindow {
            for conflicts in [false, true] {
                for selection in [[], [BadgeState.conflict], [.modified]] {
                    XCTAssertEqual(
                        resolvePlaces(MenuModel.entries(context: repository(ongoing: operation, conflicts: conflicts), selection: selection)),
                        ["ongoing"], "\(operation.rawValue) conflicts=\(conflicts) selection=\(selection)"
                    )
                }
            }
        }
    }

    func testResolveDuringNonResumableOperation() {
        for operation in [MenuOngoingOperation.bisect, .applyingPatches] {
            XCTAssertEqual(resolvePlaces(MenuModel.entries(context: repository(ongoing: operation, conflicts: false), selection: [])), [], operation.rawValue)
            XCTAssertEqual(resolvePlaces(MenuModel.entries(context: repository(ongoing: operation, conflicts: true), selection: [])), ["submenu"], operation.rawValue)
            XCTAssertEqual(resolvePlaces(MenuModel.entries(context: repository(ongoing: operation, conflicts: true), selection: [.conflict])), ["top"], operation.rawValue)
        }
    }

    func testContextWithConflictsSurvivesEncodingAndOlderHostReadsAsNoConflicts() throws {
        let context = repository(conflicts: true)
        XCTAssertEqual(try JSONDecoder().decode(MenuContext.self, from: JSONEncoder().encode(context)), context)
        let json = #"{"isInsideRepository":true,"repositoryRoot":"/repo","branch":"main","hasChanges":true}"#
        XCTAssertFalse(try JSONDecoder().decode(MenuContext.self, from: Data(json.utf8)).hasConflicts)
    }

    // MARK: - リモートのページ

    private func remote(_ hasRemotePage: Bool = true) -> MenuContext {
        MenuContext(
            isInsideRepository: true, repositoryRoot: "/Users/sample/Dev/sample-shop", branch: "main", hasChanges: true,
            hasRemotePage: hasRemotePage
        )
    }

    private func offersRemote(_ context: MenuContext, _ selection: [BadgeState], folder: BadgeState? = nil) -> Bool {
        let all = actions(MenuModel.entries(context: context, selection: selection, folder: folder))
        XCTAssertEqual(all.contains(.openRemotePage), all.contains(.copyRemoteLink), "2 つの項目は一緒に出る")
        return all.contains(.openRemotePage)
    }

    func testRemotePageItemsNeedKnownRemote() {
        XCTAssertTrue(offersRemote(remote(), [.clean]))
        XCTAssertFalse(offersRemote(remote(false), [.clean]), "origin が無い・分からないホストでは出さない")
        XCTAssertFalse(offersRemote(clean, [.clean]), "指定しなければ出さない")
        XCTAssertFalse(offersRemote(.outside, [.none]))
    }

    func testRemotePageItemsOnlyForSingleTrackedSelection() {
        for state in [BadgeState.clean, .modified, .added, .conflict] {
            XCTAssertTrue(offersRemote(remote(), [state]), state.rawValue)
        }
        for state in [BadgeState.untracked, .ignored, .none] {
            XCTAssertFalse(offersRemote(remote(), [state]), state.rawValue)
        }
        XCTAssertFalse(offersRemote(remote(), [.clean, .clean]), "複数選択では出さない")
        XCTAssertFalse(offersRemote(remote(), [.clean, .untracked]))
    }

    func testRemotePageItemsForOpenedFolder() {
        XCTAssertTrue(offersRemote(remote(), []), "フォルダのバッジが分からなければ出す")
        XCTAssertTrue(offersRemote(remote(), [], folder: .clean))
        XCTAssertTrue(offersRemote(remote(), [], folder: .modified))
        XCTAssertTrue(offersRemote(remote(), [], folder: BadgeState.none))
        XCTAssertFalse(offersRemote(remote(), [], folder: .untracked))
        XCTAssertFalse(offersRemote(remote(), [], folder: .ignored))
        // 項目を選んでいるときは、フォルダのバッジは見ない。
        XCTAssertTrue(offersRemote(remote(), [.clean], folder: .untracked))
    }

    func testRemotePageItemsSitInSubmenuAfterProperties() throws {
        let entries = MenuModel.entries(context: remote(), selection: [.clean])
        XCTAssertFalse(topTitles(entries).contains(MenuModel.remotePageTitle), "最上位には出さない")
        let sub = actions(entries.compactMap { entry -> MenuEntry? in
            if case .submenu = entry { return entry }
            return nil
        })
        let index = try XCTUnwrap(sub.firstIndex(of: .info))
        XCTAssertEqual(Array(sub[(index + 1)...(index + 2)]), [.openRemotePage, .copyRemoteLink])
        XCTAssertEqual(MenuModel.remotePageTitle, "リモートのページを開く")
        XCTAssertEqual(MenuModel.remoteLinkTitle, "リモートのリンクをコピー")
    }

    func testRemotePageItemsAreNotInToolbarMenu() {
        let all = actions(MenuModel.toolbarEntries(context: remote()))
        XCTAssertFalse(all.contains(.openRemotePage))
        XCTAssertFalse(all.contains(.copyRemoteLink))
    }

    func testRemotePageActionsAreAppendedAfterExistingOnes() {
        // 既存の操作の番号と名前は変えない（Finder に渡した番号と、Host へ送る名前）。
        XCTAssertEqual(MenuAction.info.tag, 43)
        XCTAssertEqual(MenuAction.openRemotePage.tag, 44)
        XCTAssertEqual(MenuAction.copyRemoteLink.tag, 45)
        XCTAssertEqual(MenuAction.openRemotePage.rawValue, "open-remote-page")
        XCTAssertEqual(MenuAction.copyRemoteLink.rawValue, "copy-remote-link")
        // このあとに足した操作（safe-directory）は、さらに後ろ。
        XCTAssertEqual(MenuAction.safeDirectory.tag, 46)
        // そのあとに足した操作（branch-cleanup）も、さらに後ろ。
        XCTAssertEqual(MenuAction.branchCleanup.tag, 47)
        // さらにあとに足した操作（undo-last）も、後ろ。
        XCTAssertEqual(MenuAction.undoLast.tag, 48)
        XCTAssertEqual(MenuAction.allCases.count, 48)
    }

    // MARK: - ブランチの掃除

    /// 後から足した操作は末尾（すでに Finder に渡した番号と、Host へ送る名前を変えない）。
    func testBranchCleanupActionIsAppendedAtTheEnd() {
        XCTAssertEqual(MenuAction.allCases[46], .branchCleanup)
        XCTAssertEqual(MenuAction.branchCleanup.rawValue, "branch-cleanup")
        XCTAssertEqual(MenuAction.safeDirectory.tag + 1, MenuAction.branchCleanup.tag)
        XCTAssertEqual(MenuAction(tag: 47), .branchCleanup)
        XCTAssertEqual(MenuAction(rawValue: "branch-cleanup"), .branchCleanup)
        // 先に足した操作の名前と番号はそのまま。
        XCTAssertEqual(MenuAction.allCases.prefix(46).map(\.rawValue), [
            "clone", "init", "commit", "sync", "diff", "pull", "push", "fetch", "log", "revert", "switch", "branch",
            "stash-save", "stash-pop", "add", "ignore", "settings", "merge", "rebase", "reflog", "conflicts", "tag", "refs",
            "remotes", "blame", "bisect", "export", "create-patch", "apply-patch", "cleanup", "remove", "rename", "status",
            "submodules", "worktrees", "lfs", "revision-graph", "repo-browser", "request-pull", "daemon", "svn", "move", "info",
            "open-remote-page", "copy-remote-link", "safe-directory",
        ])
    }

    /// 「参照」の並び（Browse References... のすぐ下）に出す。リポジトリの外・持ち主の違うフォルダ・ツールバーには出さない。
    func testBranchCleanupSitsNextToBrowseReferences() throws {
        let sub = try XCTUnwrap(MenuModel.entries(context: clean, selection: []).compactMap { entry -> [MenuEntry]? in
            if case .submenu(_, let entries) = entry { return entries }
            return nil
        }.first)
        let index = try XCTUnwrap(sub.firstIndex(of: .action(.refBrowser, title: "Browse References...")))
        XCTAssertEqual(sub[index + 1], .action(.branchCleanup, title: "Clean Up Branches..."))
        XCTAssertFalse(actions(MenuModel.entries(context: clean, selection: [])).filter { $0 == .branchCleanup }.count > 1)
        XCTAssertFalse(actions(MenuModel.entries(context: .outside, selection: [])).contains(.branchCleanup))
        XCTAssertFalse(actions(MenuModel.entries(context: refused, selection: [])).contains(.branchCleanup))
        XCTAssertFalse(actions(MenuModel.entries(context: nil, selection: [])).contains(.branchCleanup))
        XCTAssertFalse(actions(MenuModel.toolbarEntries(context: clean)).contains(.branchCleanup))
    }

    // MARK: - 直前の操作を取り消す

    /// 後から足した操作は末尾（すでに Finder に渡した番号と、Host へ送る名前を変えない）。
    func testUndoLastActionIsAppendedAtTheEnd() {
        XCTAssertEqual(MenuAction.allCases.last, .undoLast)
        XCTAssertEqual(MenuAction.undoLast.rawValue, "undo-last")
        XCTAssertEqual(MenuAction.branchCleanup.tag + 1, MenuAction.undoLast.tag)
        XCTAssertEqual(MenuAction(tag: 48), .undoLast)
        XCTAssertNil(MenuAction(tag: 49))
        XCTAssertEqual(MenuAction(rawValue: "undo-last"), .undoLast)
        // 先に足した操作の名前と番号はそのまま。
        XCTAssertEqual(MenuAction.allCases.prefix(47).map(\.rawValue), [
            "clone", "init", "commit", "sync", "diff", "pull", "push", "fetch", "log", "revert", "switch", "branch",
            "stash-save", "stash-pop", "add", "ignore", "settings", "merge", "rebase", "reflog", "conflicts", "tag", "refs",
            "remotes", "blame", "bisect", "export", "create-patch", "apply-patch", "cleanup", "remove", "rename", "status",
            "submodules", "worktrees", "lfs", "revision-graph", "repo-browser", "request-pull", "daemon", "svn", "move", "info",
            "open-remote-page", "copy-remote-link", "safe-directory", "branch-cleanup",
        ])
    }

    /// 履歴の並び（Show Reflog のすぐ下）に 1 回だけ出す。リポジトリの外・持ち主の違うフォルダ・ツールバーには出さない。
    func testUndoLastSitsNextToShowReflog() throws {
        let sub = try XCTUnwrap(MenuModel.entries(context: clean, selection: []).compactMap { entry -> [MenuEntry]? in
            if case .submenu(_, let entries) = entry { return entries }
            return nil
        }.first)
        let index = try XCTUnwrap(sub.firstIndex(of: .action(.reflog, title: "Show Reflog")))
        XCTAssertEqual(sub[index + 1], .action(.undoLast, title: "Undo Last Operation..."))
        XCTAssertEqual(actions(MenuModel.entries(context: clean, selection: [])).filter { $0 == .undoLast }.count, 1)
        XCTAssertEqual(actions(MenuModel.entries(context: clean, selection: [.modified])).filter { $0 == .undoLast }.count, 1)
        XCTAssertFalse(actions(MenuModel.entries(context: .outside, selection: [])).contains(.undoLast))
        XCTAssertFalse(actions(MenuModel.entries(context: refused, selection: [])).contains(.undoLast))
        XCTAssertFalse(actions(MenuModel.entries(context: nil, selection: [])).contains(.undoLast))
        XCTAssertFalse(actions(MenuModel.toolbarEntries(context: clean)).contains(.undoLast))
    }

    /// Host と拡張のあいだの JSON（MenuContext）は、この操作（と、あとから足した undo-last）を足しても変わらない。
    func testContextJSONIsUnchangedByBranchCleanup() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode(MenuContext.outside), as: UTF8.self)
        XCTAssertEqual(
            json,
            #"{"hasChanges":false,"hasConflicts":false,"hasOwnershipProblem":false,"hasRemotePage":false,"isInsideRepository":false}"#
        )
    }

    func testContextWithRemotePageSurvivesEncodingAndOlderHostReadsAsUnknown() throws {
        let context = remote()
        XCTAssertEqual(try JSONDecoder().decode(MenuContext.self, from: JSONEncoder().encode(context)), context)
        let json = #"{"isInsideRepository":true,"repositoryRoot":"/repo","branch":"main","hasChanges":true}"#
        XCTAssertFalse(try JSONDecoder().decode(MenuContext.self, from: Data(json.utf8)).hasRemotePage)
        // 古い拡張は、知らない項目を読み飛ばす。
        struct OlderContext: Decodable {
            let isInsideRepository: Bool
            let hasChanges: Bool
        }
        XCTAssertTrue(try JSONDecoder().decode(OlderContext.self, from: JSONEncoder().encode(context)).isInsideRepository)
    }
}
