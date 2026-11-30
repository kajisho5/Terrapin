import Foundation
import TerrapinIPC

/// クライアント側フックを実行する操作の種類（TortoiseGit の Client Side Hook Scripts 相当）。
/// git 標準の `.git/hooks` とは別に、アプリが操作の前後に実行する利用者登録のスクリプト。
public enum ClientHookKind: String, Codable, CaseIterable, Sendable {
    case startCommit = "start-commit"
    case preCommit = "pre-commit"
    case postCommit = "post-commit"
    case prePush = "pre-push"
    case postPush = "post-push"
    case preRebase = "pre-rebase"
}

/// 利用者が登録した 1 件のフック。
/// コマンドは「実行ファイルのパス」と「引数の配列」で持つ。シェルを介さず、文字列を連結して
/// コマンドを組み立てることはしない。
public struct ClientHook: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var kind: ClientHookKind
    /// このパス以下のリポジトリで有効。
    public var repositoryPath: String
    /// 実行ファイルの絶対パス。
    public var executable: String
    /// 利用者が決めた引数。実行時にその後ろへ「対象ファイル一覧のファイル、メッセージのファイル、作業フォルダ」が付く。
    public var arguments: [String]
    /// 終わるまで待つか。false なら起動だけして待たない（失敗しても操作は止まらない）。
    public var waitsForCompletion: Bool
    /// 失敗（終了コードが 0 以外、または起動できない）したら操作を止めるか。待つフックにだけ意味がある。
    public var abortsOnFailure: Bool
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(), kind: ClientHookKind, repositoryPath: String, executable: String,
        arguments: [String] = [], waitsForCompletion: Bool = true, abortsOnFailure: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.repositoryPath = repositoryPath
        self.executable = executable
        self.arguments = arguments
        self.waitsForCompletion = waitsForCompletion
        self.abortsOnFailure = abortsOnFailure
        self.isEnabled = isEnabled
    }
}

public enum ClientHookError: Error, Equatable, Sendable {
    case invalidFormat(String)
    case unsupportedVersion(Int)
    case fileUnreadable(path: String, reason: String)
    case fileUnwritable(path: String, reason: String)
    case temporaryFilesFailed(String)
}

/// フック定義の JSON 保存。保存先は呼び出し側が決める。
public enum ClientHookStore {
    static let currentVersion = 1

    private struct Document: Codable {
        var version: Int
        var hooks: [ClientHook]
    }

    public static func encode(_ hooks: [ClientHook]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Document(version: currentVersion, hooks: hooks))
    }

    public static func decode(_ data: Data) throws -> [ClientHook] {
        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: data)
        } catch {
            throw ClientHookError.invalidFormat(String(describing: error))
        }
        guard document.version == currentVersion else { throw ClientHookError.unsupportedVersion(document.version) }
        return document.hooks
    }

    /// ファイルから読む。ファイルが無いときは空（まだ登録が無い）。
    public static func load(from path: String) throws -> [ClientHook] {
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw ClientHookError.fileUnreadable(path: path, reason: String(describing: error))
        }
        return try decode(data)
    }

    /// ファイルへ書く（途中で壊れないよう一時ファイル経由で置き換える）。保存先のフォルダが無ければ作る。
    public static func save(_ hooks: [ClientHook], to path: String) throws {
        let data = try encode(hooks)
        let url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw ClientHookError.fileUnwritable(path: path, reason: String(describing: error))
        }
    }
}

/// フック 1 件を実行した結果。
public struct ClientHookOutcome: Equatable, Sendable {
    public enum Result: Equatable, Sendable {
        /// 待って終わった。
        case finished(exitCode: Int32)
        /// 待たない設定で起動した（結果は分からない）。
        case launched
        /// 起動できなかった。
        case launchFailed(String)
    }

    public let hook: ClientHook
    public let result: Result
    public let stdout: String
    public let stderr: String

    /// 失敗したか（終了コードが 0 以外、または起動できない）。待たないフックは失敗にならない。
    public var failed: Bool {
        switch result {
        case .finished(let code): return code != 0
        case .launched: return false
        case .launchFailed: return true
        }
    }
}

public struct ClientHookRunResult: Equatable, Sendable {
    public let outcomes: [ClientHookOutcome]

    /// 操作を止める原因になったフック（`abortsOnFailure` で待つ設定のものが失敗した）。
    public var abortingOutcome: ClientHookOutcome? {
        outcomes.first { $0.failed && $0.hook.abortsOnFailure && $0.hook.waitsForCompletion }
    }

    public var shouldAbortOperation: Bool { abortingOutcome != nil }
}

/// クライアント側フックの選択と実行。
public struct ClientHookRunner: Sendable {
    public let environment: [String: String]

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment
    }

    /// 種類とリポジトリに当てはまる有効なフックを、登録順のまま返す。
    /// `repositoryPath` が、フックの対象パスと同じか、その下にあるものが当てはまる（フォルダ単位で比べる）。
    public static func select(from hooks: [ClientHook], kind: ClientHookKind, repositoryPath: String) -> [ClientHook] {
        let repository = PathKey.normalize(path: repositoryPath).split(separator: "/")
        return hooks.filter { hook in
            guard hook.isEnabled, hook.kind == kind, !hook.repositoryPath.isEmpty else { return false }
            let scope = PathKey.normalize(path: hook.repositoryPath).split(separator: "/")
            return repository.starts(with: scope)
        }
    }

    /// 当てはまるフックを順に実行する。待つフックが失敗して `abortsOnFailure` なら、そこで打ち切る。
    ///
    /// 各フックには、登録された引数の後ろに次の 3 つを必ずこの順で付ける（TortoiseGit と同じ並び）。
    /// 1. 対象ファイルの一覧を 1 行 1 件で書いた一時ファイルのパス
    /// 2. メッセージを書いた一時ファイルのパス（メッセージが無い操作では空文字）
    /// 3. 作業フォルダ
    /// 一時ファイルは作った本人だけが読める場所に置き、待たないフックが終わった後で消す。
    ///
    /// - Throws: 一時ファイルを作れないとき。フックの失敗や起動失敗は投げずに結果へ入れる。
    public func run(
        kind: ClientHookKind, repositoryPath: String, hooks: [ClientHook],
        files: [String], message: String?, workingDirectory: String
    ) async throws -> ClientHookRunResult {
        let selected = Self.select(from: hooks, kind: kind, repositoryPath: repositoryPath)
        if selected.isEmpty { return ClientHookRunResult(outcomes: []) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("terrapin-hook-\(UUID().uuidString)", isDirectory: true)
        let pathsFile = directory.appendingPathComponent("paths.txt")
        let messageFile = directory.appendingPathComponent("message.txt")
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            try Data((files.map { $0 + "\n" }.joined()).utf8).write(to: pathsFile)
            if let message { try Data(message.utf8).write(to: messageFile) }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw ClientHookError.temporaryFilesFailed(String(describing: error))
        }
        let contextArguments = [pathsFile.path, message == nil ? "" : messageFile.path, workingDirectory]

        var outcomes: [ClientHookOutcome] = []
        var detached: [ProcessBox] = []
        for hook in selected {
            let (outcome, process) = await launch(hook, extraArguments: contextArguments, workingDirectory: workingDirectory)
            outcomes.append(outcome)
            if let process { detached.append(process) }
            if outcome.failed && hook.abortsOnFailure && hook.waitsForCompletion { break }
        }

        // 待たなかったフックが一時ファイルを読み終えるまで、消さずに待つ。
        if detached.isEmpty {
            try? FileManager.default.removeItem(at: directory)
        } else {
            let pending = detached
            // 共有のスレッドプール（GCD）ではなく専用のスレッドで待つ。
            // プールが他の処理で埋まっていると、フックが終わっても後片付けがいつまでも始まらないため。
            Thread.detachNewThread {
                for box in pending { box.process.waitUntilExit() }
                try? FileManager.default.removeItem(at: directory)
            }
        }
        return ClientHookRunResult(outcomes: outcomes)
    }

    private final class ProcessBox: @unchecked Sendable {
        let process: Process
        init(_ process: Process) { self.process = process }
    }

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }

    private func launch(
        _ hook: ClientHook, extraArguments: [String], workingDirectory: String
    ) async -> (ClientHookOutcome, ProcessBox?) {
        @Sendable func failure(_ reason: String) -> (ClientHookOutcome, ProcessBox?) {
            (ClientHookOutcome(hook: hook, result: .launchFailed(reason), stdout: "", stderr: ""), nil)
        }
        // 相対パスは作業フォルダ（リポジトリの中身）に依存して意図しないものを実行しかねないので受け付けない。
        guard hook.executable.hasPrefix("/") else { return failure(tr("実行ファイルは絶対パスで指定する: \(hook.executable)")) }
        guard FileManager.default.isExecutableFile(atPath: hook.executable) else {
            return failure(tr("実行できるファイルがない: \(hook.executable)"))
        }

        let arguments = hook.arguments + extraArguments
        let environment = self.environment
        let waits = hook.waitsForCompletion

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: hook.executable)
                process.arguments = arguments
                process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
                process.environment = environment
                process.standardInput = FileHandle.nullDevice
                let outPipe = Pipe()
                let errPipe = Pipe()
                if waits {
                    process.standardOutput = outPipe
                    process.standardError = errPipe
                } else {
                    process.standardOutput = FileHandle.nullDevice
                    process.standardError = FileHandle.nullDevice
                }
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: failure(String(describing: error)))
                    return
                }
                guard waits else {
                    continuation.resume(returning: (
                        ClientHookOutcome(hook: hook, result: .launched, stdout: "", stderr: ""), ProcessBox(process)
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
                continuation.resume(returning: (
                    ClientHookOutcome(
                        hook: hook, result: .finished(exitCode: process.terminationStatus),
                        stdout: String(decoding: out, as: UTF8.self), stderr: String(decoding: errBox.data, as: UTF8.self)
                    ), nil
                ))
            }
        }
    }
}
