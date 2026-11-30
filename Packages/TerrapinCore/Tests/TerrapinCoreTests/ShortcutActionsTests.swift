import Foundation
import TerrapinIPC
import XCTest
@testable import TerrapinCore

/// ショートカット App（App Intents）の操作の中身: 用件の組み立て、状態の読み方、要約の文、誤りの文。
/// ファイルの有無は渡した一覧で決める（コマンドラインのテストと同じ作り）。
final class ShortcutActionsTests: XCTestCase {
    private let repo = "/Users/sample/Dev/sample-shop"
    private let outside = "/Users/sample/Downloads"

    private func findRoot(_ path: String) -> String? {
        path == repo || path.hasPrefix(repo + "/") ? repo : nil
    }

    private func isDirectory(_ path: String) -> Bool {
        [repo, repo + "/Sources", outside].contains(path)
    }

    private func open(_ window: ShortcutWindow, _ path: String) -> Result<ActionRequest, ShortcutError> {
        ShortcutActions.openRequest(window: window, path: path, isDirectory: isDirectory, findRoot: findRoot)
    }

    private func context(
        branch: String? = "feature/payment", ahead: Int? = 2, behind: Int? = 1,
        operation: MenuOngoingOperation? = nil, conflicts: Bool = false,
        changes: MenuChangeCounts? = MenuChangeCounts(conflicted: 0, modified: 1, added: 1, untracked: 2)
    ) -> MenuContext {
        MenuContext(
            isInsideRepository: true, repositoryRoot: repo, branch: branch, hasChanges: true,
            ahead: ahead, behind: behind, ongoingOperation: operation, hasConflicts: conflicts, changes: changes
        )
    }

    // MARK: - 開ける画面

    /// 開けるのは、画面を開くだけの操作。確認の画面なしにリポジトリを変える `add` は入れない。
    func testWindowsMapToActionsThatOnlyOpenAWindow() {
        XCTAssertEqual(ShortcutWindow.allCases.map(\.rawValue), ["commit", "log", "diff", "changes", "push", "pull", "fetch"])
        XCTAssertEqual(
            ShortcutWindow.allCases.map(\.action), [.commit, .log, .diff, .status, .push, .pull, .fetch]
        )
        for window in ShortcutWindow.allCases {
            XCTAssertNil(CommandLineInterface.unavailableReason(window.action), window.rawValue)
        }
    }

    // MARK: - 画面を開く用件

    func testFolderTargetsTheFolderItself() throws {
        let request = try open(.commit, repo).get()
        XCTAssertEqual(request, ActionRequest(name: "commit", targetPath: repo, selectedPaths: [repo]))
    }

    func testFileTargetsItsFolderAndSelectsTheFile() throws {
        let request = try open(.log, repo + "/Sources/Cart.swift").get()
        XCTAssertEqual(
            request,
            ActionRequest(name: "log", targetPath: repo + "/Sources", selectedPaths: [repo + "/Sources/Cart.swift"])
        )
    }

    /// 状態の一覧（Check for Modifications）は、コマンドラインでは名前を `status` の出力に使っているが、ここでは開ける。
    func testChangesOpensTheStatusWindow() throws {
        let request = try open(.changes, repo + "/Sources").get()
        XCTAssertEqual(request.name, MenuAction.status.rawValue)
        XCTAssertEqual(request.targetPath, repo + "/Sources")
    }

    func testEveryWindowBuildsARequestForAFile() throws {
        for window in ShortcutWindow.allCases {
            let request = try open(window, repo + "/README.md").get()
            XCTAssertEqual(request.name, window.action.rawValue)
            XCTAssertEqual(request.targetPath, repo)
            XCTAssertEqual(request.selectedPaths, [repo + "/README.md"])
        }
    }

    func testPathIsNormalized() throws {
        let request = try open(.push, repo + "/Sources/../Sources/").get()
        XCTAssertEqual(request.targetPath, repo + "/Sources")
    }

    func testOutsideRepositoryIsRefusedWithThePath() {
        XCTAssertEqual(open(.commit, outside), .failure(.notInRepository(path: outside)))
        // 文には、渡されたパスをそのまま出す（ファイルが入っているフォルダではなく）。
        XCTAssertEqual(open(.pull, outside + "/notes.txt"), .failure(.notInRepository(path: outside + "/notes.txt")))
    }

    /// Diff は比べる項目が要る。最上位のフォルダだけでは開けない（アプリ側も開かない）。
    func testDiffNeedsAnItemInsideTheRepository() {
        XCTAssertEqual(open(.diff, repo), .failure(.needsItemInsideRepository))
        XCTAssertNoThrow(try open(.diff, repo + "/Sources").get())
    }

    // MARK: - 状態

    func testStatusPathIsNormalizedAndCheckedBeforeAsking() {
        XCTAssertEqual(
            ShortcutActions.statusPath(for: repo + "/Sources/../Sources", findRoot: findRoot), .success(repo + "/Sources")
        )
        XCTAssertEqual(
            ShortcutActions.statusPath(for: outside, findRoot: findRoot), .failure(.notInRepository(path: outside))
        )
    }

    /// 中身は `terrapin status --json` と同じ（同じ `CLIStatusReport`）。
    func testStatusHasTheSameContentAsTheCommandLine() throws {
        let status = try ShortcutActions.status(path: repo + "/Sources", context: context()).get()
        XCTAssertEqual(status.report, try CLIStatusReport.make(path: repo + "/Sources", context: context()).get())
        XCTAssertEqual(status.repositoryName, "sample-shop")
        XCTAssertEqual(status.report.branch, "feature/payment")
        XCTAssertEqual(status.report.changes.total, 4)
        XCTAssertEqual(status.report.upstream, CLIStatusReport.Upstream(ahead: 2, behind: 1))
    }

    func testStatusFailures() {
        XCTAssertEqual(
            ShortcutActions.status(path: outside, context: .outside), .failure(.notInRepository(path: outside))
        )
        XCTAssertEqual(
            ShortcutActions.status(path: repo, context: context(changes: nil)), .failure(.stateUnavailable)
        )
        let refused = MenuContext(
            isInsideRepository: true, repositoryRoot: repo, branch: nil, hasChanges: false, hasOwnershipProblem: true
        )
        XCTAssertEqual(ShortcutActions.status(path: repo, context: refused), .failure(.ownershipProblem))
    }

    /// 聞き直すのは「リポジトリの中なのに、まだ読めていない」ときだけ。
    func testAskAgainOnlyWhileTheStateIsNotReadYet() {
        XCTAssertTrue(ShortcutActions.shouldAskAgain(context(changes: nil)))
        XCTAssertFalse(ShortcutActions.shouldAskAgain(context()))
        XCTAssertFalse(ShortcutActions.shouldAskAgain(.outside))
        let refused = MenuContext(
            isInsideRepository: true, repositoryRoot: repo, branch: nil, hasChanges: false, hasOwnershipProblem: true
        )
        XCTAssertFalse(ShortcutActions.shouldAskAgain(refused))
    }

    // MARK: - 要約の文

    func testSummary() throws {
        let status = try ShortcutActions.status(path: repo, context: context()).get()
        XCTAssertEqual(status.summary, """
        リポジトリ: sample-shop
        ブランチ: feature/payment
        上流との差: 未送信 2、未取得 1
        変更: 4（競合 0、変更 1、追加 1、未追跡 2）
        """)
    }

    func testSummaryWithoutBranchUpstreamOrChanges() throws {
        let clean = context(branch: nil, ahead: nil, behind: nil, changes: .zero)
        XCTAssertEqual(try ShortcutActions.status(path: repo, context: clean).get().summary, """
        リポジトリ: sample-shop
        ブランチ: なし（detached HEAD）
        上流: 未設定
        変更: なし
        """)
    }

    func testSummaryUpToDateWithAnOperationInProgress() throws {
        let merging = context(
            ahead: 0, behind: 0, operation: .merge, conflicts: true,
            changes: MenuChangeCounts(conflicted: 1, modified: 0, added: 0, untracked: 0)
        )
        XCTAssertEqual(try ShortcutActions.status(path: repo, context: merging).get().summary, """
        リポジトリ: sample-shop
        ブランチ: feature/payment
        上流との差: なし
        途中の操作: Merge
        変更: 1（競合 1、変更 0、追加 0、未追跡 0）
        """)
    }

    // MARK: - 誤りの文

    func testErrorMessages() {
        XCTAssertEqual(
            ShortcutError.notInRepository(path: outside).message, "Git のリポジトリの中ではありません: /Users/sample/Downloads"
        )
        XCTAssertTrue(ShortcutError.ownershipProblem.message.contains("safe.directory"))
        let all: [ShortcutError] = [
            .noFilePath, .notInRepository(path: outside), .needsItemInsideRepository, .agentUnreachable, .stateUnavailable,
            .ownershipProblem,
        ]
        XCTAssertEqual(Set(all.map(\.message)).count, all.count)
        for error in all { XCTAssertFalse(error.message.isEmpty) }
    }
}
