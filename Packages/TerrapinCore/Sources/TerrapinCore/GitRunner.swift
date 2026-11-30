import Foundation

public struct GitCommandResult: Sendable {
    public let stdout: Data
    public let stderr: String
    public let exitCode: Int32
}

/// git が失敗したときの情報。画面のログにそのまま出せるよう、実行した内容と標準エラーを持つ。
public struct GitError: Error, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case launchFailed
        case notARepository
        case authenticationFailed
        case indexLocked
        case conflict
        case hookRejected
        case other
    }

    public let arguments: [String]
    public let exitCode: Int32
    public let stderr: String
    public let kind: Kind

    public init(arguments: [String], exitCode: Int32, stderr: String, kind: Kind? = nil) {
        // URL にパスワードを埋めた指定（`https://user:secret@host`）で失敗したとき、
        // この値がログや画面に出てもパスワードが漏れないよう、ここで伏せておく。
        self.arguments = arguments.map(AskPassPrompt.redactingURLPasswords)
        self.exitCode = exitCode
        self.stderr = AskPassPrompt.redactingURLPasswords(stderr)
        self.kind = kind ?? Self.classify(stderr)
    }

    /// 標準エラーの文面から原因を推定する。git の表示が英語のときだけ当たる（それ以外は `.other`）。
    static func classify(_ stderr: String) -> Kind {
        let text = stderr.lowercased()
        if text.contains("not a git repository") { return .notARepository }
        if text.contains("authentication failed") || text.contains("permission denied (publickey")
            || text.contains("could not read username") || text.contains("terminal prompts disabled") {
            return .authenticationFailed
        }
        if text.contains("index.lock") { return .indexLocked }
        if text.contains("conflict") || text.contains("unmerged") { return .conflict }
        if text.contains("hook declined") || text.contains("pre-commit hook") || text.contains("pre-receive hook") {
            return .hookRejected
        }
        return .other
    }
}

/// git コマンドを実行する。
public struct GitRunner: Sendable {
    /// すべての実行に付けるオプション。日本語のパスをそのままの文字で受け取るためのもの。
    public static let baseOptions = ["-c", "core.quotepath=false", "-c", "core.precomposeunicode=true"]

    public let gitPath: String
    public let baseEnvironment: [String: String]
    /// 認証の質問を受ける askpass（`AskPassScript` が書き出したスクリプト）のパス。
    /// nil のとき（Linux のテストなど）は、認証が要る操作は質問されずに失敗する。
    public let askPassScriptPath: String?

    public init(
        gitPath: String, environment: [String: String] = ProcessInfo.processInfo.environment,
        askPassScriptPath: String? = nil
    ) {
        self.gitPath = gitPath
        self.baseEnvironment = environment
        self.askPassScriptPath = askPassScriptPath
    }

    /// 実行に渡す環境変数。
    ///
    /// 通信を伴う実行（`interactive` を指定したもの、または `usesNetwork` に当たる引数）で askpass が
    /// 設定されていれば、git / ssh の質問を askpass へ回す。それ以外は `GIT_TERMINAL_PROMPT=0` を付け、
    /// 質問で止まらずに失敗させる。答え（パスワードなど）は環境変数には入らない。
    public func launchEnvironment(for arguments: [String], interactive: Bool) -> [String: String] {
        if interactive || Self.usesNetwork(arguments), let askPassScriptPath {
            var environment = AskPassEnvironment.environment(askPassPath: askPassScriptPath, base: baseEnvironment)
            environment[AskPassEnvironment.gitPathKey] = gitPath
            return environment
        }
        var environment = baseEnvironment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        return environment
    }

    /// 引数の並び（`fullArguments` を付ける前でも後でもよい）が、リモートと通信して認証を求められうる操作か。
    /// push / pull / fetch / clone / ls-remote / remote update・show・prune / submodule add・update / lfs の通信系。
    public static func usesNetwork(_ arguments: [String]) -> Bool {
        // 値を別の引数で取る git 全体のオプション。
        let optionsWithValue: Set<String> = ["-c", "-C", "--git-dir", "--work-tree", "--namespace", "--config-env"]
        var index = 0
        while index < arguments.count, arguments[index].hasPrefix("-") {
            index += optionsWithValue.contains(arguments[index]) ? 2 : 1
        }
        guard index < arguments.count else { return false }
        let command = arguments[index]
        let rest = arguments[(index + 1)...].filter { !$0.hasPrefix("-") }
        let sub = rest.first
        switch command {
        case "push", "pull", "fetch", "clone", "ls-remote":
            return true
        case "remote":
            return ["update", "show", "prune"].contains(sub ?? "")
        case "submodule":
            return ["add", "update"].contains(sub ?? "")
        case "lfs":
            return ["fetch", "pull", "push", "clone", "smudge", "locks", "lock", "unlock"].contains(sub ?? "")
        default:
            return false
        }
    }

    /// 実際に渡す引数の並び。
    /// - Parameter readOnly: 状態を読むだけの実行。`--no-optional-locks` を付け、git が索引を書き換えて
    ///   ファイル監視を再び起こすのを防ぐ。
    public static func fullArguments(_ arguments: [String], readOnly: Bool) -> [String] {
        (readOnly ? ["--no-optional-locks"] : []) + baseOptions + arguments
    }

    /// - Parameter interactive: 認証の入力を許すか（askpass が設定されているときだけ意味を持つ）。
    ///   false でも、引数が通信を伴う操作なら認証の入力を許す（`launchEnvironment(for:interactive:)`）。
    /// - Throws: 起動できない、または終了コードが 0 以外のとき `GitError`。
    @discardableResult
    public func run(
        _ arguments: [String], in directory: String, readOnly: Bool = false, interactive: Bool = false
    ) async throws -> GitCommandResult {
        let full = Self.fullArguments(arguments, readOnly: readOnly)
        let launchEnvironment = self.launchEnvironment(for: arguments, interactive: interactive)
        let gitPath = self.gitPath

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: gitPath)
                process.arguments = full
                process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
                process.environment = launchEnvironment
                process.standardInput = FileHandle.nullDevice
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: GitError(
                        arguments: full, exitCode: -1, stderr: String(describing: error), kind: .launchFailed
                    ))
                    return
                }
                // 出力が多いと片方の読み取り待ちで止まるため、2 本を同時に読む。
                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let out = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()

                let stderr = String(decoding: errBox.data, as: UTF8.self)
                let status = process.terminationStatus
                if status == 0 {
                    continuation.resume(returning: GitCommandResult(stdout: out, stderr: stderr, exitCode: status))
                } else {
                    continuation.resume(throwing: GitError(arguments: full, exitCode: status, stderr: stderr))
                }
            }
        }
    }

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }
}
