import Foundation
import TerrapinIPC
import XCTest
@testable import TerrapinCore

/// macOS のサービス（Finder の「サービス」）から開く画面の用件の組み立てと、誤りの文。
/// ファイルの有無は渡した一覧で決める（ショートカットとコマンドラインのテストと同じ作り）。
final class ServiceMenuActionsTests: XCTestCase {
    private let repo = "/Users/sample/Library/Mobile Documents/com~apple~CloudDocs/sample-shop"
    private let other = "/Users/sample/Dev/sample-admin"
    private let outside = "/Users/sample/Downloads"

    private func findRoot(_ path: String) -> String? {
        for root in [repo, other] where path == root || path.hasPrefix(root + "/") { return root }
        return nil
    }

    private func isDirectory(_ path: String) -> Bool {
        [repo, repo + "/Sources", other, outside].contains(path)
    }

    private func open(_ item: ServiceMenuItem, _ paths: [String]) -> Result<ActionRequest, ServiceMenuError> {
        ServiceMenuActions.openRequest(item: item, paths: paths, isDirectory: isDirectory, findRoot: findRoot)
    }

    /// Info.plist の NSUserData と同じ生の値。開くのは画面だけの操作。
    func testItemsMapToActionsThatOnlyOpenAWindow() {
        XCTAssertEqual(ServiceMenuItem.allCases.map(\.rawValue), ["commit", "diff", "log"])
        XCTAssertEqual(ServiceMenuItem.allCases.map(\.action), [.commit, .diff, .log])
        XCTAssertEqual(ServiceMenuItem.allCases.map(\.windowName), ["Commit", "Diff", "Log"])
    }

    /// ファイルなら入っているフォルダが対象で、そのファイルを選んだことになる（Finder で選んだときと同じ）。
    func testFileTargetsItsFolderAndSelectsTheFile() throws {
        for item in ServiceMenuItem.allCases {
            let request = try open(item, [repo + "/Sources/Cart.swift"]).get()
            XCTAssertEqual(
                request,
                ActionRequest(name: item.rawValue, targetPath: repo + "/Sources", selectedPaths: [repo + "/Sources/Cart.swift"])
            )
        }
    }

    func testFolderTargetsTheFolderItself() throws {
        XCTAssertEqual(try open(.commit, [repo]).get(), ActionRequest(name: "commit", targetPath: repo, selectedPaths: [repo]))
        XCTAssertEqual(
            try open(.log, [repo + "/Sources"]).get(),
            ActionRequest(name: "log", targetPath: repo + "/Sources", selectedPaths: [repo + "/Sources"])
        )
    }

    /// 同じリポジトリの中なら、別のフォルダの項目をまとめて選んでよい（一覧の表示で開いたフォルダなど）。
    func testSeveralItemsInOneRepository() throws {
        let paths = [repo + "/README.md", repo + "/Sources/Cart.swift"]
        XCTAssertEqual(try open(.diff, paths).get(), ActionRequest(name: "diff", targetPath: repo, selectedPaths: paths))
    }

    func testPathsAreNormalized() throws {
        let request = try open(.commit, [repo + "/Sources/../README.md"]).get()
        XCTAssertEqual(request.selectedPaths, [repo + "/README.md"])
        XCTAssertEqual(request.targetPath, repo)
    }

    func testNothingReceived() {
        XCTAssertEqual(open(.commit, []), .failure(.noFilePath))
    }

    /// リポジトリの外の項目が 1 つでもあれば開かない。文にはその項目の場所を出す。
    func testOutsideRepositoryIsRefusedWithThePath() {
        XCTAssertEqual(open(.log, [outside + "/notes.txt"]), .failure(.notInRepository(path: outside + "/notes.txt")))
        XCTAssertEqual(
            open(.commit, [repo + "/README.md", outside]), .failure(.notInRepository(path: outside))
        )
    }

    /// 2 つのリポジトリにまたがる選択は、どちらか片方を選んで開いたりしない。
    func testItemsInTwoRepositoriesAreRefused() {
        XCTAssertEqual(open(.commit, [repo + "/README.md", other + "/README.md"]), .failure(.multipleRepositories))
        XCTAssertEqual(open(.log, [repo, other]), .failure(.multipleRepositories))
    }

    /// Diff は比べる項目が要る。最上位のフォルダだけでは開けない（アプリ側も開かない）。
    func testDiffNeedsAnItemInsideTheRepository() {
        XCTAssertEqual(open(.diff, [repo]), .failure(.needsItemInsideRepository))
        XCTAssertNoThrow(try open(.diff, [repo + "/Sources"]).get())
        // Commit と Log は最上位のフォルダでも開ける（Log はリポジトリ全体の履歴）。
        XCTAssertNoThrow(try open(.commit, [repo]).get())
        XCTAssertNoThrow(try open(.log, [repo]).get())
    }

    func testErrorMessages() {
        // ショートカット App のアクションと同じ文を使う。
        XCTAssertEqual(
            ServiceMenuError.notInRepository(path: outside).message,
            ShortcutError.notInRepository(path: outside).message
        )
        XCTAssertEqual(ServiceMenuError.needsItemInsideRepository.message, ShortcutError.needsItemInsideRepository.message)
        let all: [ServiceMenuError] = [.noFilePath, .notInRepository(path: outside), .multipleRepositories, .needsItemInsideRepository]
        XCTAssertEqual(Set(all.map(\.message)).count, all.count)
        for error in all { XCTAssertFalse(error.message.isEmpty) }
    }
}
