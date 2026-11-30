import Foundation

/// `git daemon` で 1 つのリポジトリを公開するときの指定。
public struct DaemonOptions: Equatable, Sendable {
    /// git:// の既定のポート。
    public static let defaultPort = 9418
    /// 「ネットワークに公開する」を選ばないときに待ち受けるアドレス（このコンピュータの中だけ）。
    public static let loopbackAddress = "127.0.0.1"

    /// 公開するリポジトリの最上位（絶対パス）。
    public var repositoryRoot: String
    public var port: Int
    /// true のときだけ、すべてのネットワークの口で待ち受ける（`--listen` を付けない）。
    public var exposeToNetwork: Bool
    /// 書き込み（push）を受け付けるか（`--enable=receive-pack`）。
    public var allowPush: Bool

    public init(
        repositoryRoot: String, port: Int = DaemonOptions.defaultPort, exposeToNetwork: Bool = false,
        allowPush: Bool = false
    ) {
        self.repositoryRoot = repositoryRoot
        self.port = port
        self.exposeToNetwork = exposeToNetwork
        self.allowPush = allowPush
    }

    /// 末尾の `/` を除いた最上位のパス。
    var normalizedRoot: String {
        var path = repositoryRoot
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// `--base-path` に渡す親フォルダ。
    public var basePath: String { (normalizedRoot as NSString).deletingLastPathComponent }

    /// URL に出るフォルダ名。
    public var folderName: String { (normalizedRoot as NSString).lastPathComponent }

    /// 指定の誤り。無ければ nil。
    public var problem: String? {
        do {
            _ = try Self.arguments(self)
            return nil
        } catch let error as ToolsInputError {
            return error.message
        } catch {
            return String(describing: error)
        }
    }

    /// `git daemon` に渡す引数（`daemon` から。`GitRunner.fullArguments` を付ける前）。
    public static func arguments(_ options: DaemonOptions) throws -> [String] {
        let root = options.normalizedRoot
        guard !root.isEmpty else { throw ToolsInputError(tr("公開するフォルダが空です")) }
        guard root.hasPrefix("/") else { throw ToolsInputError(tr("公開するフォルダは絶対パスで指定してください: \(root)")) }
        guard root != "/" else { throw ToolsInputError(tr("最上位のフォルダ（/）は公開できません")) }
        guard !root.contains("\n") else { throw ToolsInputError(tr("改行を含むパスは扱えません")) }
        guard (1...65535).contains(options.port) else {
            throw ToolsInputError(tr("ポートは 1〜65535 の数にしてください: \(options.port)"))
        }
        var arguments = [
            "daemon", "--verbose", "--export-all", "--base-path=" + options.basePath, "--reuseaddr",
        ]
        if !options.exposeToNetwork { arguments.append("--listen=" + loopbackAddress) }
        arguments.append("--port=\(options.port)")
        if options.allowPush { arguments.append("--enable=receive-pack") }
        // 公開を最上位のこのフォルダだけに絞る（親フォルダのほかのリポジトリは出さない）。
        arguments.append(root)
        return arguments
    }

    /// 接続に使う URL（`git://<ホスト>[:ポート]/<フォルダ名>`）。ポートが既定なら省く。
    /// - Parameter host: 接続する側から見たこのコンピュータの名前。ネットワークに公開しないときは無視して
    ///   `127.0.0.1` を使う。
    public static func connectionURL(_ options: DaemonOptions, host: String) -> String {
        var name = options.exposeToNetwork ? host.trimmingCharacters(in: .whitespaces) : loopbackAddress
        if name.isEmpty { name = loopbackAddress }
        // IPv6 のアドレスは角括弧で囲む。
        if name.contains(":") && !name.hasPrefix("[") { name = "[" + name + "]" }
        let port = options.port == defaultPort ? "" : ":\(options.port)"
        return "git://" + name + port + "/" + options.folderName
    }
}

/// `git daemon` が使えるかどうか。
public enum DaemonAvailability: Equatable, Sendable {
    /// 使える。値は git-daemon のプログラムの場所。
    case available(String)
    /// git の補助プログラムの場所（`git --exec-path`）に git-daemon が無い。
    case missing(execPath: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

public enum GitDaemonSupport {
    /// `git --exec-path` の中に git-daemon があるかで確かめる。git を起動できないなどの失敗は投げる。
    public static func availability(runner: GitRunner) async throws -> DaemonAvailability {
        let result = try await runner.run(["--exec-path"], in: FileManager.default.temporaryDirectory.path)
        let execPath = ToolsSupport.trimmed(result.stdout)
        let program = (execPath as NSString).appendingPathComponent("git-daemon")
        if FileManager.default.isExecutableFile(atPath: program) { return .available(program) }
        return .missing(execPath: execPath)
    }
}

/// 動いている `git daemon` の控え。アプリの終了時にまとめて止めるために使う。
public final class GitDaemonRegistry: @unchecked Sendable {
    /// アプリ全体で 1 つの登録簿。
    public static let shared = GitDaemonRegistry()

    private let lock = NSLock()
    private var processes: [UUID: GitDaemonProcess] = [:]

    public init() {}

    func register(_ process: GitDaemonProcess) {
        lock.lock()
        processes[process.id] = process
        lock.unlock()
    }

    func unregister(_ process: GitDaemonProcess) {
        lock.lock()
        processes[process.id] = nil
        lock.unlock()
    }

    /// いま動いている数。
    public var runningCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return processes.count
    }

    /// 動いているものをすべて止め、終わるまで待つ（呼び出したスレッドを止める）。
    /// - Parameter timeout: 1 つあたり、終了の合図のあと待つ秒数。過ぎたら強制終了する。
    /// - Returns: すべての終了を確かめられたら true。
    @discardableResult
    public func stopAll(timeout: TimeInterval = 3) -> Bool {
        lock.lock()
        let running = Array(processes.values)
        lock.unlock()
        var allStopped = true
        for process in running where !process.stop(timeout: timeout) {
            allStopped = false
        }
        return allStopped
    }
}

/// 長く動き続ける `git daemon` の 1 回の起動。出力は届いた順に渡す。
///
/// 通常の git の実行（`GitRunner.runStreaming`）と違い、利用者が止めるまで動き続けるので、
/// 起動と停止を呼び出し側が直接扱えるようにしている。起動したら `registry` に載り、終了したら外れる。
///
/// `git daemon` ではなく git-daemon のプログラムを直接起動する。`git` を間に挟むと、強制終了（SIGKILL）が
/// `git` にしか届かず、待ち受けている git-daemon が残ってしまうため。
public final class GitDaemonProcess: @unchecked Sendable {
    public let id = UUID()
    public let options: DaemonOptions
    /// git に渡す引数（`daemon` から）。
    public let arguments: [String]

    private let runner: GitRunner
    private let programPath: String
    private let registry: GitDaemonRegistry
    private let lock = NSLock()
    private var process: Process?
    private var started = false
    private var status: Int32?
    /// 終了して出力を読み終えたら抜ける。
    private let finished = DispatchGroup()

    /// - Parameters:
    ///   - programPath: git-daemon のプログラムの場所（`GitDaemonSupport.availability` が返すもの）。
    /// - Throws: 指定に誤りがあれば `ToolsInputError`（起動はしない）。
    public init(
        runner: GitRunner, programPath: String, options: DaemonOptions, registry: GitDaemonRegistry = .shared
    ) throws {
        guard !programPath.isEmpty else { throw ToolsInputError(tr("git-daemon のプログラムの場所が空です")) }
        self.runner = runner
        self.programPath = programPath
        self.options = options
        self.arguments = try DaemonOptions.arguments(options)
        self.registry = registry
    }

    /// 動いているか。
    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return process?.isRunning ?? false
    }

    /// 終了したときの終了コード。まだ動いている、または起動していなければ nil。
    public var exitStatus: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return status
    }

    /// 起動する。すぐに戻り、出力は `onOutput` に、終了は `onExit` に届く（どちらも裏のスレッドから）。
    /// - Parameter onExit: 終了して出力を読み終えたあとに 1 回だけ呼ばれる。引数は終了コード。
    /// - Throws: 2 回目の起動、または git を起動できないとき `GitError`（`.launchFailed`）。
    public func start(
        onOutput: @escaping @Sendable (GitOutputLine) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) throws {
        // 先頭の `daemon` はプログラム名に当たるので外す。
        let launchArguments = Array(arguments.dropFirst())
        let full = [programPath] + launchArguments
        lock.lock()
        guard !started else {
            lock.unlock()
            throw GitError(arguments: full, exitCode: -1, stderr: tr("git daemon はすでに起動しています"), kind: .launchFailed)
        }
        started = true
        lock.unlock()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: programPath)
        process.arguments = launchArguments
        process.currentDirectoryURL = URL(fileURLWithPath: options.basePath, isDirectory: true)
        var environment = runner.launchEnvironment(for: arguments, interactive: false)
        // 接続ごとに起動する upload-pack・receive-pack を、同じ git の補助プログラムの場所から探させる。
        environment["GIT_EXEC_PATH"] = (programPath as NSString).deletingLastPathComponent
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let readers = DispatchGroup()
        let sink = DaemonOutputSink(onOutput: onOutput)
        let finished = self.finished
        let registry = self.registry
        finished.enter()
        process.terminationHandler = { [weak self] ended in
            // 終了済みなので、すぐに戻る。Linux の Foundation の Process は、これを呼ばないと解放されず、
            // パイプの読み口が開いたまま残る（GitRunner.launch と同じ）。
            ended.waitUntilExit()
            let owner = self
            DispatchQueue.global(qos: .userInitiated).async {
                // git daemon が起動した別のプロセスが出力先を握ったまま残ると読み終わりが来ないため、打ち切る。
                _ = readers.wait(timeout: .now() + GitRunner.outputDrainGrace)
                sink.finish()
                let code = ended.terminationStatus
                if let owner {
                    owner.lock.lock()
                    owner.status = code
                    owner.lock.unlock()
                    registry.unregister(owner)
                }
                onExit(code)
                finished.leave()
            }
        }

        lock.lock()
        self.process = process
        lock.unlock()
        registry.register(self)
        do {
            try Self.withUnblockedSignals { try process.run() }
        } catch {
            registry.unregister(self)
            lock.lock()
            self.process = nil
            lock.unlock()
            finished.leave()
            throw GitError(arguments: full, exitCode: -1, stderr: String(describing: error), kind: .launchFailed)
        }

        for (pipe, source) in [(outPipe, GitOutputSource.standardOutput), (errPipe, .standardError)] {
            readers.enter()
            DispatchQueue.global(qos: .utility).async {
                let handle = pipe.fileHandleForReading
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    sink.receive(chunk, from: source)
                }
                readers.leave()
            }
        }
    }

    /// 止める。終了の合図（SIGTERM）を送り、`timeout` 秒待っても終わらなければ強制終了（SIGKILL）する。
    /// 呼び出したスレッドを止めて待つ。起動していなければ何もせず true。
    /// - Returns: 終了を確かめられたら true。
    @discardableResult
    public func stop(timeout: TimeInterval = 3) -> Bool {
        lock.lock()
        let process = self.process
        let wasStarted = started
        lock.unlock()
        guard wasStarted, let process else { return true }
        if process.isRunning { process.terminate() }
        if finished.wait(timeout: .now() + timeout) == .success { return true }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        return finished.wait(timeout: .now() + GitRunner.outputDrainGrace + 1) == .success
    }

    /// 終了するまで待つ。`timeout` 秒たっても終わらなければ nil。
    public func waitForExit(timeout: TimeInterval) -> Int32? {
        guard finished.wait(timeout: .now() + timeout) == .success else { return nil }
        return exitStatus
    }

    /// 子プロセスは、起動したスレッドの「シグナルを止める設定」を引き継ぐ。Linux では裏方のスレッドが
    /// ほとんどのシグナルを止めているため、外してから起動する（そうしないと終了の合図が届かない）。
    private static func withUnblockedSignals<T>(_ body: () throws -> T) rethrows -> T {
        var none = sigset_t()
        var previous = sigset_t()
        sigemptyset(&none)
        pthread_sigmask(SIG_SETMASK, &none, &previous)
        defer { pthread_sigmask(SIG_SETMASK, &previous, nil) }
        return try body()
    }
}

/// 2 本の出力を行に分けて、1 つずつ渡す。読み取りのスレッドから同時に触られるので鍵をかける。
private final class DaemonOutputSink: @unchecked Sendable {
    private let lock = NSLock()
    private let onOutput: @Sendable (GitOutputLine) -> Void
    private var outSplitter = GitOutputLineSplitter(source: .standardOutput)
    private var errSplitter = GitOutputLineSplitter(source: .standardError)
    private var closed = false

    init(onOutput: @escaping @Sendable (GitOutputLine) -> Void) {
        self.onOutput = onOutput
    }

    func receive(_ data: Data, from source: GitOutputSource) {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        let lines: [GitOutputLine]
        switch source {
        case .standardOutput: lines = outSplitter.append(data)
        case .standardError: lines = errSplitter.append(data)
        }
        lines.forEach(onOutput)
    }

    func finish() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        (outSplitter.finish() + errSplitter.finish()).forEach(onOutput)
        closed = true
    }
}
