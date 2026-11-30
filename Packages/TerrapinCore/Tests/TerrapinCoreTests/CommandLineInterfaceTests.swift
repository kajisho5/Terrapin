import Foundation
import TerrapinIPC
import XCTest
@testable import TerrapinCore

/// コマンドラインの `terrapin` の引数の解釈・パスの扱い・誤りの文。
/// ファイルの有無は渡した一覧で決める（実際のフォルダは、正規化の確かめだけに使う）。
final class CommandLineInterfaceTests: XCTestCase {
    private let repo = "/Users/sample/Dev/sample-shop"
    private let outside = "/Users/sample/Downloads"
    /// フォルダとしてあるもの。
    private lazy var folders: Set<String> = [repo, repo + "/Sources", outside, "/Users/sample/Dev/other-repo"]

    private func parse(_ arguments: [String], cwd: String? = nil) -> Result<CLICommand, CLIError> {
        let folders = self.folders
        let repo = self.repo
        return CommandLineInterface.parse(
            arguments, currentDirectory: cwd ?? repo,
            isDirectory: { folders.contains($0) },
            findRoot: { path in
                if path == repo || path.hasPrefix(repo + "/") { return repo }
                if path.hasPrefix("/Users/sample/Dev/other-repo") { return "/Users/sample/Dev/other-repo" }
                return nil
            }
        )
    }

    private func request(_ arguments: [String], cwd: String? = nil, file: StaticString = #filePath, line: UInt = #line) -> ActionRequest? {
        switch parse(arguments, cwd: cwd) {
        case .success(.open(let request)): return request
        case let other:
            XCTFail("expected an open request, got \(other)", file: file, line: line)
            return nil
        }
    }

    private func error(_ arguments: [String], cwd: String? = nil, file: StaticString = #filePath, line: UInt = #line) -> CLIError? {
        switch parse(arguments, cwd: cwd) {
        case .failure(let error): return error
        case let other:
            XCTFail("expected an error, got \(other)", file: file, line: line)
            return nil
        }
    }

    // MARK: - help / version / actions

    func testHelpForms() {
        XCTAssertEqual(try parse(["--help"]).get(), .help)
        XCTAssertEqual(try parse(["-h"]).get(), .help)
        XCTAssertEqual(try parse(["help"]).get(), .help)
        // ほかの命令と一緒でも使い方を出す。
        XCTAssertEqual(try parse(["commit", "--help"]).get(), .help)
        XCTAssertEqual(try parse(["status", "--json", "-h"]).get(), .help)
    }

    func testHelpAfterDoubleDashIsAPath() {
        // `--` の後ろの `--help` はパス。リポジトリの中のファイルとして選ぶ。
        let request = request(["log", "--", "--help"])
        XCTAssertEqual(request?.selectedPaths, [repo + "/--help"])
    }

    func testNoArgumentsIsUsageError() {
        let error = error([])
        XCTAssertEqual(error?.exitCode, .usage)
        XCTAssertEqual(error?.message, "no command given.\nRun 'terrapin --help' for usage.")
    }

    func testVersion() {
        XCTAssertEqual(try parse(["--version"]).get(), .version)
        XCTAssertEqual(error(["--version", "x"])?.exitCode, .usage)
    }

    func testVersionText() {
        XCTAssertEqual(CommandLineInterface.versionText(shortVersion: "0.1.0", bundleVersion: "12"), "terrapin 0.1.0 (12)")
        XCTAssertEqual(CommandLineInterface.versionText(shortVersion: "0.1.0", bundleVersion: nil), "terrapin 0.1.0")
        XCTAssertEqual(CommandLineInterface.versionText(shortVersion: nil, bundleVersion: "12"), "terrapin (12)")
        XCTAssertEqual(CommandLineInterface.versionText(shortVersion: nil, bundleVersion: nil), "terrapin (unknown version)")
    }

    func testActionsList() {
        XCTAssertEqual(try parse(["actions"]).get(), .actions)
        XCTAssertEqual(error(["actions", "extra"])?.exitCode, .usage)
        let names = CommandLineInterface.actionsText.split(separator: "\n").map(String.init)
        // ショートカットメニューの操作のうち、add（確認なしの書き込み）と status（状態を読む命令と同じ名前）を除いたもの全部。
        XCTAssertEqual(names, MenuAction.allCases.filter { $0 != .add && $0 != .status }.map(\.rawValue))
        XCTAssertTrue(names.contains("commit"))
        XCTAssertTrue(names.contains("settings"))
        XCTAssertFalse(names.contains("add"))
        XCTAssertFalse(names.contains("status"))
    }

    func testEveryListedActionIsAccepted() {
        for action in CommandLineInterface.openableActions {
            var arguments = [action.rawValue]
            var cwd = repo
            switch action {
            case .initRepository: cwd = outside
            case .settings, .clone: break
            default: arguments.append("README.md")
            }
            guard case .success(.open(let request)) = parse(arguments, cwd: cwd) else {
                XCTFail("\(action.rawValue) was not accepted")
                continue
            }
            XCTAssertEqual(request.name, action.rawValue)
        }
    }

    func testHelpTextMentionsExitCodesAndCommands() {
        let help = CommandLineInterface.helpText
        for text in ["terrapin commit", "terrapin log", "terrapin diff", "terrapin push", "terrapin pull",
                     "terrapin status [<path>] [--json]", "terrapin settings", "terrapin actions", "--version",
                     "0  Success", "1  Terrapin could not be reached", "2  Usage error", "3  Not inside a Git repository"] {
            XCTAssertTrue(help.contains(text), text)
        }
    }

    // MARK: - 知らない命令・オプション

    func testUnknownCommand() {
        let error = error(["comit"])
        XCTAssertEqual(error?.exitCode, .usage)
        XCTAssertEqual(
            error?.message,
            "unknown command 'comit'. Run 'terrapin actions' for the list of action names.\nRun 'terrapin --help' for usage."
        )
    }

    func testUnknownOption() {
        XCTAssertEqual(error(["--verbose"])?.message, "unknown option '--verbose'.\nRun 'terrapin --help' for usage.")
        XCTAssertEqual(error(["commit", "--all"])?.message, "unknown option '--all'.\nRun 'terrapin --help' for usage.")
        XCTAssertEqual(error(["status", "--porcelain"])?.message, "unknown option '--porcelain' for 'status'.\nRun 'terrapin --help' for usage.")
    }

    func testAddIsRefused() {
        let error = error(["add", "README.md"])
        XCTAssertEqual(error?.exitCode, .usage)
        XCTAssertTrue(error?.message.hasPrefix("'add' is not available from the command line") == true)
    }

    func testEmptyPathIsRefused() {
        XCTAssertEqual(error(["log", ""])?.exitCode, .usage)
        XCTAssertEqual(error(["status", ""])?.exitCode, .usage)
    }

    // MARK: - パスの扱い

    func testNoPathUsesCurrentFolderWithoutSelection() {
        let request = request(["commit"], cwd: repo + "/Sources")
        XCTAssertEqual(request, ActionRequest(name: "commit", targetPath: repo + "/Sources", selectedPaths: []))
    }

    func testRelativeFileSelectsItAndTargetsItsFolder() {
        let request = request(["log", "Sources/CartStore.swift"])
        XCTAssertEqual(request, ActionRequest(name: "log", targetPath: repo + "/Sources", selectedPaths: [repo + "/Sources/CartStore.swift"]))
    }

    func testFolderPathTargetsTheFolderItself() {
        // リポジトリの最上位を指しても、その外側を対象にしない。
        XCTAssertEqual(request(["log", "."], cwd: repo), ActionRequest(name: "log", targetPath: repo, selectedPaths: [repo]))
        XCTAssertEqual(
            request(["log", "Sources"]), ActionRequest(name: "log", targetPath: repo + "/Sources", selectedPaths: [repo + "/Sources"])
        )
    }

    func testDotDotAndAbsolutePaths() {
        XCTAssertEqual(
            request(["diff", "../README.md"], cwd: repo + "/Sources"),
            ActionRequest(name: "diff", targetPath: repo, selectedPaths: [repo + "/README.md"])
        )
        XCTAssertEqual(
            request(["diff", repo + "/CartView.swift", "Sources/CartStore.swift"]),
            ActionRequest(name: "diff", targetPath: repo, selectedPaths: [repo + "/CartView.swift", repo + "/Sources/CartStore.swift"])
        )
    }

    func testMissingFileIsStillAccepted() {
        // 消したファイルの履歴も見られるよう、作業ツリーに無いパスも受け付ける（アプリの Log と同じ）。
        XCTAssertEqual(
            request(["log", "Deleted.swift"]),
            ActionRequest(name: "log", targetPath: repo, selectedPaths: [repo + "/Deleted.swift"])
        )
    }

    func testOutsideRepository() {
        let error = error(["commit"], cwd: outside)
        XCTAssertEqual(error?.exitCode, .notInRepository)
        XCTAssertEqual(error?.message, "not inside a Git repository: \(outside)")
        XCTAssertEqual(self.error(["log", outside + "/file.zip"])?.exitCode, .notInRepository)
    }

    func testPathsInDifferentRepositories() {
        let error = error(["diff", "README.md", "/Users/sample/Dev/other-repo/README.md"])
        XCTAssertEqual(error?.exitCode, .notInRepository)
        XCTAssertEqual(
            error?.message,
            "all paths must be in the same Git repository (\(repo)); this one is not: /Users/sample/Dev/other-repo/README.md"
        )
    }

    func testSelectionNeededActions() {
        // パスを省くと今いるフォルダを選んだことになる。
        XCTAssertEqual(
            request(["diff"], cwd: repo + "/Sources"),
            ActionRequest(name: "diff", targetPath: repo + "/Sources", selectedPaths: [repo + "/Sources"])
        )
        // リポジトリの最上位だけでは開けない（アプリ側も開かない）。
        let atRoot = error(["diff"], cwd: repo)
        XCTAssertEqual(atRoot?.exitCode, .usage)
        XCTAssertEqual(
            atRoot?.message,
            "'diff' needs at least one file or folder inside the repository (not the repository root itself).\nRun 'terrapin --help' for usage."
        )
        XCTAssertEqual(error(["remove", "."], cwd: repo)?.exitCode, .usage)
    }

    func testSingleSelectionActions() {
        XCTAssertNotNil(request(["blame", "README.md"]))
        let two = error(["blame", "README.md", "CartView.swift"])
        XCTAssertEqual(two?.message, "'blame' needs exactly one file or folder inside the repository.\nRun 'terrapin --help' for usage.")
        XCTAssertEqual(error(["rename"], cwd: repo)?.exitCode, .usage)
        XCTAssertEqual(error(["info", "."], cwd: repo)?.exitCode, .usage)
    }

    func testPushAndPullAcceptAPath() {
        XCTAssertEqual(request(["push"]), ActionRequest(name: "push", targetPath: repo, selectedPaths: []))
        XCTAssertEqual(request(["pull", "Sources"])?.targetPath, repo + "/Sources")
    }

    func testDoubleDashAllowsDashPaths() {
        XCTAssertEqual(request(["log", "--", "-notes.md"])?.selectedPaths, [repo + "/-notes.md"])
        // `-` だけはオプションではなくパスとして読む。
        XCTAssertEqual(request(["log", "-"])?.selectedPaths, [repo + "/-"])
    }

    // MARK: - リポジトリの外で使える操作

    func testSettingsWorksAnywhereAndTakesNoArguments() {
        XCTAssertEqual(request(["settings"], cwd: outside), ActionRequest(name: "settings", targetPath: outside, selectedPaths: []))
        XCTAssertEqual(error(["settings", "x"])?.exitCode, .usage)
    }

    func testClone() {
        XCTAssertEqual(request(["clone"], cwd: outside), ActionRequest(name: "clone", targetPath: outside, selectedPaths: []))
        XCTAssertEqual(request(["clone", "/Users/sample/Dev"])?.targetPath, "/Users/sample/Dev")
        XCTAssertEqual(error(["clone", "a", "b"])?.exitCode, .usage)
    }

    func testInit() {
        XCTAssertEqual(request(["init"], cwd: outside), ActionRequest(name: "init", targetPath: outside, selectedPaths: []))
        let inside = error(["init"], cwd: repo + "/Sources")
        XCTAssertEqual(inside?.exitCode, .notInRepository)
        XCTAssertEqual(inside?.message, "already inside a Git repository: \(repo)")
        XCTAssertEqual(error(["init", "missing-folder"], cwd: outside)?.message, "not a folder: \(outside)/missing-folder\nRun 'terrapin --help' for usage.")
    }

    // MARK: - status

    func testStatusForms() {
        XCTAssertEqual(try parse(["status"]).get(), .status(path: repo, json: false))
        XCTAssertEqual(try parse(["status", "--json"]).get(), .status(path: repo, json: true))
        XCTAssertEqual(try parse(["status", "Sources", "--json"]).get(), .status(path: repo + "/Sources", json: true))
        XCTAssertEqual(try parse(["status", "--json", "Sources"]).get(), .status(path: repo + "/Sources", json: true))
        XCTAssertEqual(try parse(["status", "--", "--json"]).get(), .status(path: repo + "/--json", json: false))
        XCTAssertEqual(error(["status", "a", "b"])?.message, "'status' takes at most one path.\nRun 'terrapin --help' for usage.")
        XCTAssertEqual(error(["status"], cwd: outside)?.exitCode, .notInRepository)
    }

    // MARK: - 正規化（実際のフォルダとシンボリックリンク）

    func testAbsolutePathFollowsTheAppRule() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-cli-\(UUID().uuidString)")
        let real = base.appendingPathComponent("sample-shop")
        try FileManager.default.createDirectory(at: real.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let link = base.appendingPathComponent("shop-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let expected = PathKey.normalize(real.appendingPathComponent("Sources"))
        // シンボリックリンクを通ったパスも、アプリと同じく実体の場所にそろう。
        XCTAssertEqual(CommandLineInterface.absolutePath("Sources", currentDirectory: link.path), expected)
        XCTAssertEqual(CommandLineInterface.absolutePath(link.path + "/Sources/../Sources", currentDirectory: "/"), expected)
        XCTAssertEqual(CommandLineInterface.absolutePath("Sources", currentDirectory: link.path + "/"), expected)
        // 濁点を分けた形（NFD）で書いても、合わせた形（NFC）にそろう。
        let decomposed = "ト\u{3099}キュメント"
        XCTAssertEqual(
            CommandLineInterface.absolutePath(decomposed, currentDirectory: "/Users/sample"), "/Users/sample/ドキュメント"
        )
    }

    func testRealRepositoryLookup() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-cli-\(UUID().uuidString)")
        let repo = base.appendingPathComponent("sample-shop")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        try Data("v1\n".utf8).write(to: repo.appendingPathComponent("Sources/CartStore.swift"))
        defer { try? FileManager.default.removeItem(at: base) }
        let root = PathKey.normalize(repo)

        let result = CommandLineInterface.parse(["log", "Sources/CartStore.swift"], currentDirectory: repo.path)
        XCTAssertEqual(
            try result.get(),
            .open(ActionRequest(name: "log", targetPath: root + "/Sources", selectedPaths: [root + "/Sources/CartStore.swift"]))
        )
        let outside = CommandLineInterface.parse(["commit"], currentDirectory: base.path)
        XCTAssertEqual(outside, .failure(CLIError("not inside a Git repository: \(PathKey.normalize(base))", exitCode: .notInRepository)))
    }

    // MARK: - 束の中の場所

    func testAppBundlePath() {
        XCTAssertEqual(
            CommandLineInterface.appBundlePath(forExecutable: "/Applications/Terrapin.app/Contents/Helpers/terrapin"),
            "/Applications/Terrapin.app"
        )
        XCTAssertEqual(
            CommandLineInterface.appBundlePath(forExecutable: "/Users/sample/Applications/My Tools/Terrapin.app/Contents/Helpers/terrapin"),
            "/Users/sample/Applications/My Tools/Terrapin.app"
        )
        XCTAssertNil(CommandLineInterface.appBundlePath(forExecutable: "/usr/local/bin/terrapin"))
        XCTAssertNil(CommandLineInterface.appBundlePath(forExecutable: "/Applications/Terrapin.app/Contents/MacOS/terrapin"))
        XCTAssertNil(CommandLineInterface.appBundlePath(forExecutable: "/.app/Contents/Helpers/terrapin"))
    }

    func testPathExportLine() {
        XCTAssertEqual(
            CommandLineInterface.pathExportLine(helpersDirectory: "/Applications/Terrapin.app/Contents/Helpers"),
            "export PATH=\"/Applications/Terrapin.app/Contents/Helpers:$PATH\""
        )
        // 空白はそのまま（二重引用符の中）、二重引用符の中で意味を持つ文字は逃がす。
        XCTAssertEqual(
            CommandLineInterface.pathExportLine(helpersDirectory: "/Users/sample/My \"Apps\" $x `y` \\z/Terrapin.app/Contents/Helpers"),
            "export PATH=\"/Users/sample/My \\\"Apps\\\" \\$x \\`y\\` \\\\z/Terrapin.app/Contents/Helpers:$PATH\""
        )
    }
}
