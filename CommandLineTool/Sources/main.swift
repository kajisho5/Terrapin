import AppKit
import TerrapinCore
import TerrapinIPC

// コマンドラインの `terrapin`。アプリの束の中（Contents/Helpers/terrapin）に入れて、アプリと一緒に署名する。
// 引数の解釈・文言・JSON の組み立ては TerrapinCore の `CommandLineInterface` / `CLIStatusReport`（Linux でテストする）。
// ここは Mac でしか動かない部分（常駐との通信と、アプリの起動）だけにする。
//
// 画面を開く: 常駐へ `triggerAction`（Finder 拡張と同じ呼び出し）。常駐とつながらなければ、
// `terrapin://action?...`（`ActionRequest.url`）をこのアプリで開いて起動する（直接起動の受け渡しの仕組みに乗る）。
// 状態を読む: 常駐へ `queryMenuContext`。答えが無いときに、ほかの道（git を直接呼ぶなど）で値を作らない。

enum TerrapinCommand {
    /// 常駐の応答を待つ時間。止まっている常駐は、接続したときに launchd が起動する（起動に数秒かかる）。
    static let agentTimeout: TimeInterval = 5
    /// 状態の問い合わせの答えを待つ時間。初めて聞かれたリポジトリは、常駐がその場で `git status` を読むので長めに待つ。
    static let statusTimeout: TimeInterval = 30
    /// 状態をまだ読めていない常駐に、聞き直す間隔と、あきらめるまでの時間。
    static let statusRetryInterval: TimeInterval = 0.5
    static let statusDeadline: TimeInterval = 10

    struct AppBundle {
        let url: URL
        let bundle: Bundle
    }

    static func run() -> CLIExitCode {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let command: CLICommand
        switch CommandLineInterface.parse(arguments, currentDirectory: FileManager.default.currentDirectoryPath) {
        case .success(let parsed): command = parsed
        case .failure(let error): return fail(error)
        }
        switch command {
        case .help:
            print(CommandLineInterface.helpText)
            return .success
        case .actions:
            print(CommandLineInterface.actionsText)
            return .success
        case .version:
            guard let app = appBundle() else { return fail(notInBundle) }
            print(CommandLineInterface.versionText(
                shortVersion: app.bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                bundleVersion: app.bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            ))
            return .success
        case .status(let path, let json):
            guard let app = appBundle() else { return fail(notInBundle) }
            switch status(path: path, app: app) {
            case .success(let report):
                print(json ? report.json() : report.text())
                return .success
            case .failure(let error):
                return fail(error)
            }
        case .open(let request):
            guard let app = appBundle() else { return fail(notInBundle) }
            return open(request, app: app)
        }
    }

    // MARK: - 状態

    private static func status(path: String, app: AppBundle) -> Result<CLIStatusReport, CLIError> {
        guard let client = makeClient(app: app) else { return .failure(noServiceName) }
        let deadline = Date().addingTimeInterval(statusDeadline)
        while true {
            let context: MenuContext
            switch queryMenuContext(client: client, directory: path) {
            case .success(let value): context = value
            case .failure(let error): return .failure(error)
            }
            // 常駐がこのリポジトリの状態をまだ読めていない（起動直後で git の準備中など）。少し待って同じ問い合わせをし直す。
            if context.isInsideRepository && context.changes == nil && Date() < deadline {
                Thread.sleep(forTimeInterval: statusRetryInterval)
                continue
            }
            return CLIStatusReport.make(path: path, context: context)
        }
    }

    private static func queryMenuContext(client: HostClient, directory: String) -> Result<MenuContext, CLIError> {
        let result = Waiter<Result<MenuContext, CLIError>>()
        guard let proxy = client.proxy(onError: { error in
            result.set(.failure(unreachable(error)))
        }) else {
            return .failure(unreachable(nil))
        }
        proxy.queryMenuContext(directoryPath: directory) { data in
            guard !data.isEmpty else {
                result.set(.failure(CLIError("Terrapin returned an empty answer.", exitCode: .failure)))
                return
            }
            do {
                result.set(.success(try JSONDecoder().decode(MenuContext.self, from: data)))
            } catch {
                result.set(.failure(CLIError("Terrapin returned an answer that could not be read: \(error)", exitCode: .failure)))
            }
        }
        return result.wait(timeout: statusTimeout) ?? .failure(CLIError(
            "Terrapin's background agent did not report the state within \(Int(statusTimeout)) seconds.", exitCode: .failure
        ))
    }

    // MARK: - 画面を開く

    private static func open(_ request: ActionRequest, app: AppBundle) -> CLIExitCode {
        if let client = makeClient(app: app), ping(client: client) {
            let delivered = Waiter<Bool>()
            guard let proxy = client.proxy(onError: { _ in delivered.set(false) }) else { return launch(request, app: app) }
            proxy.triggerAction(name: request.name, targetPath: request.targetPath, selectedPaths: request.selectedPaths)
            // 同じ接続では送った順に届くので、後の ping の答えが来たら用件も届いている。
            proxy.ping { _ in delivered.set(true) }
            if delivered.wait(timeout: agentTimeout) == true { return .success }
            // 届いたか分からない。二重に開かないよう、起動し直しはせず失敗として返す。
            return fail(CLIError(
                "Terrapin did not confirm the request within \(Int(agentTimeout)) seconds. The window may still open.",
                exitCode: .failure
            ))
        }
        return launch(request, app: app)
    }

    private static func ping(client: HostClient) -> Bool {
        let answered = Waiter<Bool>()
        guard let proxy = client.proxy(onError: { _ in answered.set(false) }) else { return false }
        proxy.ping { reply in answered.set(reply == IPCConfig.pongReply) }
        return answered.wait(timeout: agentTimeout) == true
    }

    /// 常駐とつながらない。用件を URL にして、このアプリで開く（アプリが起動し、常駐へ渡すか自分で画面を出す）。
    private static func launch(_ request: ActionRequest, app: AppBundle) -> CLIExitCode {
        guard let url = request.url else {
            return fail(CLIError("could not build the request for Terrapin.", exitCode: .failure))
        }
        let opened = Waiter<Error?>()
        NSWorkspace.shared.open([url], withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            opened.set(error)
        }
        switch opened.wait(timeout: 30) {
        case .some(nil):
            return .success
        case .some(let error?):
            return fail(CLIError("could not start Terrapin (\(app.url.path)): \(error.localizedDescription)", exitCode: .failure))
        case nil:
            return fail(CLIError("Terrapin did not start within 30 seconds (\(app.url.path)).", exitCode: .failure))
        }
    }

    // MARK: - 束と接続

    /// このコマンドが入っているアプリの束。Homebrew などのシンボリックリンクから呼ばれても実体をたどる。
    private static func appBundle() -> AppBundle? {
        guard let executable = executablePath(),
              let path = CommandLineInterface.appBundlePath(forExecutable: URL(fileURLWithPath: executable).resolvingSymlinksInPath().path),
              let bundle = Bundle(path: path)
        else { return nil }
        return AppBundle(url: URL(fileURLWithPath: path), bundle: bundle)
    }

    /// 動いている実行ファイルの場所（`argv[0]` は PATH から探された名前だけのことがあるので使わない）。
    private static func executablePath() -> String? {
        // libproc の上限（PROC_PIDPATHINFO_MAXSIZE = 4 * MAXPATHLEN）。アプリの PeerExecutable と同じ取り方。
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(getpid(), &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func makeClient(app: AppBundle) -> HostClient? {
        IPCConfig.machServiceName(bundle: app.bundle).map { HostClient(serviceName: $0) }
    }

    private static let notInBundle = CLIError(
        "this command must stay inside Terrapin.app (Terrapin.app/\(CommandLineInterface.bundleRelativePath)). "
            + "Do not copy it elsewhere; add its folder to PATH or make a symbolic link to it instead.",
        exitCode: .failure
    )

    private static let noServiceName = CLIError(
        "Terrapin.app has no XPCMachServiceName in its Info.plist; it cannot be reached.", exitCode: .failure
    )

    private static func unreachable(_ error: Error?) -> CLIError {
        let detail = error.map { " (\(($0 as NSError).localizedDescription))" } ?? ""
        return CLIError(
            "Terrapin's background agent is not reachable\(detail). Open Terrapin once and try again.", exitCode: .failure
        )
    }

    private static func fail(_ error: CLIError) -> CLIExitCode {
        FileHandle.standardError.write(Data("\(CommandLineInterface.commandName): \(error.message)\n".utf8))
        return error.exitCode
    }
}

/// 別のスレッドから届く答えを、最初の 1 つだけ受け取って待つ。
final class Waiter<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var value: Value?
    private var isSet = false

    func set(_ newValue: Value) {
        lock.lock()
        guard !isSet else {
            lock.unlock()
            return
        }
        isSet = true
        value = newValue
        lock.unlock()
        semaphore.signal()
    }

    /// 時間内に答えが来なければ nil。
    func wait(timeout: TimeInterval) -> Value? {
        guard semaphore.wait(timeout: .now() + timeout) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

// 答えはメインのキューに届くことがあるので、処理は別のスレッドで行い、メインのキューは回しておく。
DispatchQueue.global(qos: .userInitiated).async {
    let code = TerrapinCommand.run()
    exit(code.rawValue)
}
dispatchMain()
