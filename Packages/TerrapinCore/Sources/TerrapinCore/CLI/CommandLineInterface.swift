import Foundation
import TerrapinIPC

/// コマンドラインの `terrapin` の終了コード。値は docs/CLI.md と `--help` に書いてあるので変えない。
public enum CLIExitCode: Int32, Sendable {
    /// 成功（画面を開く用件を渡した・状態を出した）。
    case success = 0
    /// Terrapin に届かなかった、または状態を答えてもらえなかった。
    case failure = 1
    /// 使い方の誤り（知らない命令やオプション、パスの数が合わない）。
    case usage = 2
    /// Git のリポジトリの外（またはパスが別々のリポジトリにある）。
    case notInRepository = 3
}

/// コマンドラインの誤り。`message` は利用者に見せる英語の文（先頭の `terrapin: ` は出す側が付ける）。
public struct CLIError: Error, Equatable, Sendable {
    public let message: String
    public let exitCode: CLIExitCode

    public init(_ message: String, exitCode: CLIExitCode) {
        self.message = message
        self.exitCode = exitCode
    }
}

/// 引数を読んだ結果。
public enum CLICommand: Equatable, Sendable {
    case help
    case version
    /// `terrapin <操作名>` で呼べる名前の一覧を出す。
    case actions
    /// 状態を出す。`path` は正規化済みの絶対パスで、リポジトリの中にあることを確かめてある。
    case status(path: String, json: Bool)
    /// 画面を開く（常駐へ渡す用件）。
    case open(ActionRequest)
}

/// コマンドラインの `terrapin` の、Mac に頼らない部分（引数の解釈・パスの扱い・文言）。
///
/// コマンドは「画面を開く」と「状態を読む」だけ。Commit や Push を確認なしに実行する命令は作らない。
public enum CommandLineInterface {
    public static let commandName = "terrapin"
    /// アプリの束の中でのコマンドの場所（束の最上位から）。
    public static let bundleRelativePath = "Contents/Helpers/terrapin"

    // MARK: - 操作の分類

    /// コマンドラインからは呼べない操作と、その理由。
    /// `add` は押すとすぐに `git add` を実行する（確認の画面が無い）ので、確認なしの書き込みになる。
    public static func unavailableReason(_ action: MenuAction) -> String? {
        guard action == .add else { return nil }
        return "'add' is not available from the command line: it changes the repository without a confirmation window. Use 'git add', or open the Commit window with 'terrapin commit'."
    }

    /// `terrapin <操作名>` で呼べる操作（`MenuAction` の並び順）。
    /// `status`（Check for Modifications の画面）は、名前を状態を読む命令 `terrapin status` に使っているので入れない。
    public static var openableActions: [MenuAction] {
        MenuAction.allCases.filter { $0 != .status && unavailableReason($0) == nil }
    }

    /// リポジトリの外でも使える操作。
    static func worksOutsideRepository(_ action: MenuAction) -> Bool {
        action == .settings || action == .clone || action == .initRepository
    }

    /// 項目を 1 つ以上選んでいないと開けない操作（アプリ側も選択が無いと開かない）。
    static func needsSelection(_ action: MenuAction) -> Bool {
        switch action {
        case .diff, .ignore, .remove, .move: return true
        default: return needsSingleSelection(action)
        }
    }

    /// 項目をちょうど 1 つ選ぶ操作。
    static func needsSingleSelection(_ action: MenuAction) -> Bool {
        action == .blame || action == .rename || action == .info
    }

    // MARK: - 引数の解釈

    /// - Parameters:
    ///   - arguments: コマンド名（`argv[0]`）を除いた引数。
    ///   - currentDirectory: 今いるフォルダ（絶対パス）。
    ///   - isDirectory: そのパスがフォルダとしてあるか。
    ///   - findRoot: 正規化済みの絶対パスを含むリポジトリの最上位（アプリと同じ `RepositoryLocator.findRoot`）。
    public static func parse(
        _ arguments: [String], currentDirectory: String,
        isDirectory: (String) -> Bool = { path in
            var flag: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &flag) && flag.boolValue
        },
        findRoot: (String) -> String? = { RepositoryLocator.findRoot(for: $0) }
    ) -> Result<CLICommand, CLIError> {
        guard let first = arguments.first else {
            return .failure(usageError("no command given."))
        }
        let rest = Array(arguments.dropFirst())
        // `--` より前に --help / -h があれば、ほかに何があっても使い方を出す。
        if arguments.prefix(while: { $0 != "--" }).contains(where: { $0 == "--help" || $0 == "-h" }) { return .success(.help) }
        switch first {
        case "help":
            return .success(.help)
        case "--version":
            guard rest.isEmpty else { return .failure(usageError("'--version' takes no arguments.")) }
            return .success(.version)
        case "actions":
            guard rest.isEmpty else { return .failure(usageError("'actions' takes no arguments.")) }
            return .success(.actions)
        case "status":
            return parseStatus(rest, currentDirectory: currentDirectory, findRoot: findRoot)
        default:
            break
        }
        if first.hasPrefix("-") {
            return .failure(usageError("unknown option '\(first)'."))
        }
        guard let action = MenuAction(rawValue: first) else {
            return .failure(usageError("unknown command '\(first)'. Run 'terrapin actions' for the list of action names."))
        }
        if let reason = unavailableReason(action) {
            return .failure(CLIError(reason, exitCode: .usage))
        }
        switch splitPaths(rest) {
        case .failure(let error):
            return .failure(error)
        case .success(let rawPaths):
            return parseAction(
                action, rawPaths: rawPaths, currentDirectory: currentDirectory, isDirectory: isDirectory, findRoot: findRoot
            )
        }
    }

    private static func parseStatus(
        _ arguments: [String], currentDirectory: String, findRoot: (String) -> String?
    ) -> Result<CLICommand, CLIError> {
        var json = false
        var paths: [String] = []
        var optionsEnded = false
        for argument in arguments {
            if !optionsEnded && argument == "--" {
                optionsEnded = true
            } else if !optionsEnded && argument == "--json" {
                json = true
            } else if !optionsEnded && argument.hasPrefix("-") && argument != "-" {
                return .failure(usageError("unknown option '\(argument)' for 'status'."))
            } else {
                paths.append(argument)
            }
        }
        guard paths.count <= 1 else { return .failure(usageError("'status' takes at most one path.")) }
        if let empty = paths.first, empty.isEmpty { return .failure(usageError("the path is empty.")) }
        let path = paths.first.map { absolutePath($0, currentDirectory: currentDirectory) }
            ?? absolutePath(currentDirectory, currentDirectory: currentDirectory)
        guard findRoot(path) != nil else { return .failure(notInRepository(path)) }
        return .success(.status(path: path, json: json))
    }

    /// 操作の引数（パスだけ）を取り出す。`--` の後ろは `-` で始まってもパスとして読む。
    private static func splitPaths(_ arguments: [String]) -> Result<[String], CLIError> {
        var paths: [String] = []
        var optionsEnded = false
        for argument in arguments {
            if !optionsEnded && argument == "--" {
                optionsEnded = true
            } else if !optionsEnded && argument.hasPrefix("-") && argument != "-" {
                return .failure(usageError("unknown option '\(argument)'."))
            } else if argument.isEmpty {
                return .failure(usageError("the path is empty."))
            } else {
                paths.append(argument)
            }
        }
        return .success(paths)
    }

    /// ショートカット App の「Terrapin の画面を開く」も、同じ決まりで用件を作る（`ShortcutActions.openRequest`）。
    static func parseAction(
        _ action: MenuAction, rawPaths: [String], currentDirectory: String,
        isDirectory: (String) -> Bool, findRoot: (String) -> String?
    ) -> Result<CLICommand, CLIError> {
        let name = action.rawValue
        let current = absolutePath(currentDirectory, currentDirectory: currentDirectory)
        let given = rawPaths.map { absolutePath($0, currentDirectory: currentDirectory) }

        switch action {
        case .settings:
            guard given.isEmpty else { return .failure(usageError("'settings' takes no arguments.")) }
            return .success(.open(ActionRequest(name: name, targetPath: current, selectedPaths: [])))
        case .clone:
            guard given.count <= 1 else { return .failure(usageError("'clone' takes at most one folder.")) }
            return .success(.open(ActionRequest(name: name, targetPath: given.first ?? current, selectedPaths: [])))
        case .initRepository:
            guard given.count <= 1 else { return .failure(usageError("'init' takes at most one folder.")) }
            let target = given.first ?? current
            guard isDirectory(target) else { return .failure(usageError("not a folder: \(target)")) }
            if let root = findRoot(target) {
                return .failure(CLIError("already inside a Git repository: \(root)", exitCode: .notInRepository))
            }
            return .success(.open(ActionRequest(name: name, targetPath: target, selectedPaths: [])))
        default:
            break
        }

        // パスを省いたら今いるフォルダ。選択が要る操作では、今いるフォルダを選んだことにする。
        let selected: [String]
        let target: String
        if given.isEmpty {
            target = current
            selected = needsSelection(action) ? [current] : []
        } else {
            selected = given
            // Finder と同じく「選んだ項目が並んでいるフォルダ」を対象にする。ただしフォルダを指したときはそのフォルダ自身
            // （リポジトリの最上位を指したときに、その外側を対象にしないため）。
            target = isDirectory(given[0]) ? given[0] : (given[0] as NSString).deletingLastPathComponent
        }
        guard let root = findRoot(target) else { return .failure(notInRepository(target)) }
        for path in selected where !isInside(path, root: root) {
            return .failure(CLIError(
                "all paths must be in the same Git repository (\(root)); this one is not: \(path)", exitCode: .notInRepository
            ))
        }
        if needsSingleSelection(action) {
            guard selected.count == 1, selected[0] != root else {
                return .failure(usageError("'\(name)' needs exactly one file or folder inside the repository."))
            }
        } else if needsSelection(action) {
            guard selected.contains(where: { $0 != root }) else {
                return .failure(usageError(
                    "'\(name)' needs at least one file or folder inside the repository (not the repository root itself)."
                ))
            }
        }
        return .success(.open(ActionRequest(name: name, targetPath: target, selectedPaths: selected)))
    }

    // MARK: - パス

    /// 絶対パスに直し、アプリと同じ決まり（`PathKey.normalize`: シンボリックリンクをたどり、NFC にそろえる）で正規化する。
    public static func absolutePath(_ path: String, currentDirectory: String) -> String {
        let absolute = path.hasPrefix("/") ? path : (currentDirectory.hasSuffix("/") ? currentDirectory : currentDirectory + "/") + path
        return PathKey.normalize(path: absolute)
    }

    static func isInside(_ path: String, root: String) -> Bool {
        if path == root { return true }
        return path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    /// コマンドの実行ファイル（シンボリックリンクをたどった後）の場所から、アプリの束（.app）の場所を求める。
    /// 束の中（`<名前>.app/Contents/Helpers/terrapin`）に無ければ nil。
    public static func appBundlePath(forExecutable path: String) -> String? {
        let helpers = (path as NSString).deletingLastPathComponent
        let contents = (helpers as NSString).deletingLastPathComponent
        let bundle = (contents as NSString).deletingLastPathComponent
        let bundleName = (bundle as NSString).lastPathComponent
        guard (helpers as NSString).lastPathComponent == "Helpers",
              (contents as NSString).lastPathComponent == "Contents",
              bundleName.hasSuffix(".app"), bundleName.count > ".app".count
        else { return nil }
        return bundle
    }

    /// 設定画面に出す「PATH に通す 1 行」（zsh / bash の設定ファイルに足す）。フォルダ名の特別な文字は逃がす。
    public static func pathExportLine(helpersDirectory: String) -> String {
        var escaped = ""
        for character in helpersDirectory {
            if "\\\"$`".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        return "export PATH=\"\(escaped):$PATH\""
    }

    // MARK: - 文言

    public static func versionText(shortVersion: String?, bundleVersion: String?) -> String {
        switch (shortVersion, bundleVersion) {
        case let (short?, build?): return "\(commandName) \(short) (\(build))"
        case let (short?, nil): return "\(commandName) \(short)"
        case let (nil, build?): return "\(commandName) (\(build))"
        case (nil, nil): return "\(commandName) (unknown version)"
        }
    }

    /// `terrapin actions` の出力（1 行に 1 つ）。
    public static var actionsText: String {
        openableActions.map(\.rawValue).joined(separator: "\n")
    }

    public static let helpText = """
    terrapin: open Terrapin's windows from the terminal, and print the state Terrapin knows.

    Usage:
      terrapin commit [<path>]            Open the Commit window
      terrapin log [<path>...]            Open the Log window (a path limits the history to it)
      terrapin diff [<path>...]           Open the Diff window for files or folders
      terrapin push [<path>]              Open the Push window
      terrapin pull [<path>]              Open the Pull window
      terrapin <action> [<path>...]       Open the window of any shortcut menu action
      terrapin actions                    List the action names
      terrapin status [<path>] [--json]   Print the branch, upstream, changes and any operation in progress
      terrapin settings                   Open Terrapin's settings
      terrapin --help                     Show this help
      terrapin --version                  Show the version of Terrapin

    Paths:
      With no path, the current folder is used. Paths may be relative. The paths you give are
      treated like items selected in Finder, and the repository is found from the first one.
      Use '--' before a path that starts with '-'.

    terrapin never commits, pushes or changes anything by itself. It opens the window, and you
    press the button there. If Terrapin is not running, it is started.

    Exit status:
      0  Success (the window was requested, or the state was printed)
      1  Terrapin could not be reached, or did not report the state of the repository
      2  Usage error (unknown command or option, or the wrong number of paths)
      3  Not inside a Git repository (or the paths are in different repositories)

    Details: https://github.com/kajisho5/Terrapin/blob/main/docs/CLI.md
    """

    static func usageError(_ message: String) -> CLIError {
        CLIError(message + "\nRun 'terrapin --help' for usage.", exitCode: .usage)
    }

    static func notInRepository(_ path: String) -> CLIError {
        CLIError("not inside a Git repository: \(path)", exitCode: .notInRepository)
    }
}
