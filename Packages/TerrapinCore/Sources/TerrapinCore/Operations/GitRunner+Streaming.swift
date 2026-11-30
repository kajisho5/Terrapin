import Foundation

/// 出力がどちらから届いたか。
public enum GitOutputSource: Equatable, Sendable {
    case standardOutput
    case standardError
}

/// 実行中に届いた出力の 1 行。
public struct GitOutputLine: Equatable, Sendable {
    public let source: GitOutputSource
    /// 区切り（`\n`・`\r`）を除いた内容。
    public let text: String
    /// 同じ出力元の直前の行が `\r` で終わっていた（＝進捗表示の書き換え）。
    /// true のとき、画面では直前の行をこの行で置き換える。
    public let replacesPrevious: Bool

    public init(source: GitOutputSource, text: String, replacesPrevious: Bool = false) {
        self.source = source
        self.text = text
        self.replacesPrevious = replacesPrevious
    }
}

/// 届いたバイト列を行に分ける。`\n` と `\r` の両方を区切りとして扱う。
/// 途中で切れて届いても（日本語の 1 文字が 2 回に分かれても）壊れないよう、区切りが来るまで溜めておく。
public struct GitOutputLineSplitter: Sendable {
    public let source: GitOutputSource
    private var buffer: [UInt8] = []
    /// 最後に出した行が `\r` で終わっていて、まだ `\n` で確定していない。
    private var currentLineIsOpen = false

    public init(source: GitOutputSource) {
        self.source = source
    }

    public mutating func append(_ data: Data) -> [GitOutputLine] {
        var lines: [GitOutputLine] = []
        for byte in data {
            switch byte {
            case UInt8(ascii: "\r"):
                // 進捗表示。次の内容がこの行を上書きする。届いた時点ですぐ出す。
                if !buffer.isEmpty {
                    lines.append(takeLine())
                    currentLineIsOpen = true
                }
            case UInt8(ascii: "\n"):
                if !buffer.isEmpty {
                    lines.append(takeLine())
                } else if !currentLineIsOpen {
                    lines.append(GitOutputLine(source: source, text: ""))   // 空行
                }
                // `\r\n` のときは、すでに出した行を確定させるだけ。
                currentLineIsOpen = false
            default:
                buffer.append(byte)
            }
        }
        return lines
    }

    /// 出力が終わったときに呼ぶ。区切りなしで終わった残りを返す。
    public mutating func finish() -> [GitOutputLine] {
        guard !buffer.isEmpty else { return [] }
        let line = takeLine()
        currentLineIsOpen = false
        return [line]
    }

    private mutating func takeLine() -> GitOutputLine {
        let line = GitOutputLine(
            source: source, text: String(decoding: buffer, as: UTF8.self), replacesPrevious: currentLineIsOpen
        )
        buffer.removeAll(keepingCapacity: true)
        return line
    }
}

extension GitRunner {
    /// git の終了後、出力の読み終わりを待つ上限（秒）。
    /// git が起動した別のプロセスが出力先を握ったまま残ると読み終わりが来ないため、ここで打ち切る。
    static let outputDrainGrace: TimeInterval = 2
    /// 中止してから git の終了を待つ上限（秒）。git が後片付け（作りかけのフォルダの削除など）をする時間。
    static let terminationGrace: TimeInterval = 5

    /// 出力を届いた順に受け取りながら実行する。
    ///
    /// - 進捗（Pull / Push / Fetch / Clone）は、引数に `--progress` を付けないと出ない（出力先が端末でないため）。
    /// - 呼び出した Task をキャンセルすると git を終了させ、`CancellationError` を投げる
    ///   （終了の合図で終わらなければ、`terminationGrace` 秒後に強制終了する）。
    ///   git が起動した別のプロセス（フックなど）まで必ず止まるとは限らない。
    /// - `onOutput` は同時には呼ばれない。標準出力どうし・標準エラーどうしの順序は保たれるが、
    ///   両者の間の前後は厳密ではない。中で時間のかかる処理をしないこと。
    ///
    /// - Parameters:
    ///   - interactive: 認証の入力を許すか（`launchEnvironment(for:interactive:)` を参照）。
    ///   - standardInput: 標準入力に渡す内容。nil のときは何も渡さない。
    ///   - acceptedExitCodes: 成功として結果を返す終了コード。既定は 0 だけ。終了コードそのものが答えになる
    ///     コマンド（`merge-tree --write-tree` の 1 は「競合あり」）で、標準出力を受け取るために足す。
    /// - Returns: 標準出力・標準エラーの全体と終了コード。
    /// - Throws: 起動できない、または終了コードが `acceptedExitCodes` に無いとき、それまでの標準エラーを持った `GitError`。
    @discardableResult
    public func runStreaming(
        _ arguments: [String], in directory: String, readOnly: Bool = false, interactive: Bool = false,
        standardInput: Data? = nil, acceptedExitCodes: Set<Int32> = [0],
        onOutput: @escaping @Sendable (GitOutputLine) -> Void
    ) async throws -> GitCommandResult {
        let full = Self.fullArguments(arguments, readOnly: readOnly)
        let launchEnvironment = self.launchEnvironment(for: arguments, interactive: interactive)
        let gitPath = self.gitPath
        let session = StreamingSession(onOutput: onOutput)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result(catching: {
                        try Self.launch(
                            gitPath: gitPath, arguments: full, directory: directory, environment: launchEnvironment,
                            standardInput: standardInput, acceptedExitCodes: acceptedExitCodes, session: session
                        )
                    }))
                }
            }
        } onCancel: {
            session.cancel()
        }
    }

    /// 出力を届いた順に `for try await` で受け取る。
    /// 受け取る側の Task をキャンセルするか、途中で受け取りをやめると git を終了させる。
    /// 終了コードが 0 以外なら、最後に `GitError` を投げる。
    public func stream(
        _ arguments: [String], in directory: String, readOnly: Bool = false, interactive: Bool = false,
        standardInput: Data? = nil
    ) -> AsyncThrowingStream<GitOutputLine, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await runStreaming(
                        arguments, in: directory, readOnly: readOnly, interactive: interactive,
                        standardInput: standardInput
                    ) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 標準入力に内容を渡して実行する（終わってからまとめて返す）。
    /// コミットメッセージやパスの一覧のように、引数にすると壊れたり長すぎたりするものを渡すのに使う。
    @discardableResult
    public func run(
        _ arguments: [String], in directory: String, standardInput: Data, readOnly: Bool = false,
        interactive: Bool = false
    ) async throws -> GitCommandResult {
        try await runStreaming(
            arguments, in: directory, readOnly: readOnly, interactive: interactive, standardInput: standardInput
        ) { _ in }
    }

    /// 起動して終了まで待つ（呼び出したスレッドを止める）。
    private static func launch(
        gitPath: String, arguments: [String], directory: String, environment: [String: String],
        standardInput: Data?, acceptedExitCodes: Set<Int32>, session: StreamingSession
    ) throws -> GitCommandResult {
        func launchFailure(_ error: Error) -> GitError {
            GitError(arguments: arguments, exitCode: -1, stderr: String(describing: error), kind: .launchFailed)
        }
        if session.isCancelled { throw CancellationError() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: gitPath)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        process.environment = environment

        // 標準入力はパイプではなく一時ファイルで渡す。パイプだと、git が読まずに終了したときの書き込みで
        // こちらのプロセスごと止められる（SIGPIPE）おそれがあるため。
        var inputFile: URL?
        if let standardInput {
            do {
                let file = try TemporaryFile.write(standardInput)
                inputFile = file
                process.standardInput = try FileHandle(forReadingFrom: file)
            } catch {
                if let inputFile { try? FileManager.default.removeItem(at: inputFile) }
                throw launchFailure(error)
            }
        } else {
            process.standardInput = FileHandle.nullDevice
        }
        // 開いたあとは名前を消しても読めるので、起動の成否にかかわらずすぐ消す。
        defer {
            if let inputFile { try? FileManager.default.removeItem(at: inputFile) }
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try withUnblockedSignals { try process.run() }
        } catch {
            throw launchFailure(error)
        }
        session.attach(process, stopWaiting: { exited.signal() })

        // 出力が多いと片方の読み取り待ちで止まるため、2 本を同時に読む。
        let readers = DispatchGroup()
        for (pipe, source) in [(outPipe, GitOutputSource.standardOutput), (errPipe, .standardError)] {
            readers.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let handle = pipe.fileHandleForReading
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    session.receive(chunk, from: source)
                }
                readers.leave()
            }
        }
        // 終了を待つ。中止したのに終了が確認できないときは、session が待ちを打ち切る。
        exited.wait()
        if process.isRunning {
            // 終了の合図（SIGTERM）で終わらなかった。強制的に終わらせ、少しだけ待って先へ進む。
            kill(process.processIdentifier, SIGKILL)
            _ = exited.wait(timeout: .now() + 1)
        }
        let confirmedExit = !process.isRunning
        if confirmedExit {
            // 終了は確認済みなので、すぐに戻る。Linux の Foundation（swift-corelibs-foundation）の Process は、
            // 起動時に作る自分を保持したままの部品を waitUntilExit() の中でしか手放さない。呼ばないと
            // Process ごと解放されず、パイプの読み口と標準入力のファイルが実行のたびに開いたまま残る。
            process.waitUntilExit()
            _ = readers.wait(timeout: .now() + outputDrainGrace)
        }
        let output = session.close()
        // Linux では、git が起動した別のプロセスが残っていると終了を確認できないことがある。
        guard confirmedExit else { throw CancellationError() }

        let stderr = String(decoding: output.stderr, as: UTF8.self)
        let status = process.terminationStatus
        if session.isCancelled && status != 0 { throw CancellationError() }
        if acceptedExitCodes.contains(status) {
            return GitCommandResult(stdout: output.stdout, stderr: stderr, exitCode: status)
        }
        if session.isCancelled { throw CancellationError() }
        throw GitError(arguments: arguments, exitCode: status, stderr: stderr)
    }
}

/// 実行 1 回ぶんの状態。読み取り用のスレッドと中止の通知から同時に触られるため、鍵をかけて扱う。
private final class StreamingSession: @unchecked Sendable {
    private let lock = NSLock()
    private let onOutput: @Sendable (GitOutputLine) -> Void
    private var process: Process?
    private var stopWaiting: (() -> Void)?
    private var cancelled = false
    private var closed = false
    private var stdout = Data()
    private var stderr = Data()
    private var outSplitter = GitOutputLineSplitter(source: .standardOutput)
    private var errSplitter = GitOutputLineSplitter(source: .standardError)

    init(onOutput: @escaping @Sendable (GitOutputLine) -> Void) {
        self.onOutput = onOutput
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    /// - Parameter stopWaiting: 終了待ちを打ち切らせる合図。
    func attach(_ process: Process, stopWaiting: @escaping () -> Void) {
        lock.lock()
        self.process = process
        self.stopWaiting = stopWaiting
        let alreadyCancelled = cancelled
        lock.unlock()
        // 起動より先に中止が届いていた場合。
        if alreadyCancelled { terminate() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
        terminate()
    }

    /// 終了の合図を送る。一定時間たっても終了を確認できなければ、待ちを打ち切らせる。
    private func terminate() {
        lock.lock()
        let process = self.process
        let stopWaiting = self.stopWaiting
        lock.unlock()
        guard let process, let stopWaiting else { return }
        if process.isRunning { process.terminate() }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + GitRunner.terminationGrace) {
            stopWaiting()
        }
    }

    func receive(_ data: Data, from source: GitOutputSource) {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        let lines: [GitOutputLine]
        switch source {
        case .standardOutput:
            stdout.append(data)
            lines = outSplitter.append(data)
        case .standardError:
            stderr.append(data)
            lines = errSplitter.append(data)
        }
        lines.forEach(onOutput)
    }

    /// 区切りなしで終わった残りを渡し、以後の出力を受け付けなくする。
    func close() -> (stdout: Data, stderr: Data) {
        lock.lock()
        defer { lock.unlock() }
        (outSplitter.finish() + errSplitter.finish()).forEach(onOutput)
        closed = true
        process = nil
        stopWaiting = nil
        return (stdout, stderr)
    }
}

/// シグナルを止めていない状態で `body` を実行する。
///
/// 子プロセスは、起動したスレッドの「シグナルを止める設定」を引き継ぐ。Linux では裏方のスレッドが
/// ほとんどのシグナルを止めているため、そのまま起動すると git に終了の合図（SIGTERM）が届かず、中止できない。
private func withUnblockedSignals<T>(_ body: () throws -> T) rethrows -> T {
    var none = sigset_t()
    var previous = sigset_t()
    sigemptyset(&none)
    pthread_sigmask(SIG_SETMASK, &none, &previous)
    defer { pthread_sigmask(SIG_SETMASK, &previous, nil) }
    return try body()
}

/// 自分だけが読める一時ファイル。
enum TemporaryFile {
    static func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
        else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        return url
    }
}
