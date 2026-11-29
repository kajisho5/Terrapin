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
        self.arguments = arguments
        self.exitCode = exitCode
        self.stderr = stderr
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

    public init(gitPath: String, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.gitPath = gitPath
        self.baseEnvironment = environment
    }

    /// 実際に渡す引数の並び。
    /// - Parameter readOnly: 状態を読むだけの実行。`--no-optional-locks` を付け、git が索引を書き換えて
    ///   ファイル監視を再び起こすのを防ぐ。
    public static func fullArguments(_ arguments: [String], readOnly: Bool) -> [String] {
        (readOnly ? ["--no-optional-locks"] : []) + baseOptions + arguments
    }

    /// - Parameter interactive: 認証の入力を許すか。false のときは入力待ちで止まらないようにする。
    /// - Throws: 起動できない、または終了コードが 0 以外のとき `GitError`。
    @discardableResult
    public func run(
        _ arguments: [String], in directory: String, readOnly: Bool = false, interactive: Bool = false
    ) async throws -> GitCommandResult {
        let full = Self.fullArguments(arguments, readOnly: readOnly)
        var environment = baseEnvironment
        if !interactive { environment["GIT_TERMINAL_PROMPT"] = "0" }
        let gitPath = self.gitPath
        let launchEnvironment = environment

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
