import AppKit
import TerrapinCore
import TerrapinIPC

/// アプリ本体が `--askpass "<質問文>"` で起動されたときの動き（git / ssh の askpass として）。
///
/// 答えは標準出力に 1 行で書いて終了コード 0、キャンセルなら 1。答えはログにもファイルにも残さない。
/// 標準出力は git / ssh が答えとして読むので、答え以外を書かない。
enum AskPassCommand {
    /// 常駐側が動いているかを確かめる待ち時間（秒）。答えを待つ時間には上限を設けない（利用者が入力するまで待つ）。
    static let pingTimeout: TimeInterval = 3

    static func run(arguments: [String]) -> Int32 {
        // arguments[0] は実行ファイル、[1] は `--askpass`、[2] が質問文（無いこともある）。
        let prompt = arguments.count > 2 ? arguments[2] : ""
        let environment = ProcessInfo.processInfo.environment
        let mode = AskPassMode(environment: environment)
        let helperState = mode == .input ? credentialHelperState(prompt: prompt, environment: environment) : .unknown
        let dialog = AskPassDialog.make(prompt: prompt, mode: mode, credentialHelperConfigured: helperState.configured)

        if mode == .notify {
            // 知らせるだけの窓は、ssh が用事を終えるとこのプロセスごと止める。常駐側に出すと窓が残ってしまうので、ここで出す。
            // 答えは返さない（ssh も読まない）。
            _ = presentLocally(dialog)
            return 0
        }
        #if DEBUG
        // 画面テスト（`--ui-test`）中のアプリ本体が起動した git から呼ばれた。質問はそのアプリ本体に出させる
        // （`UITestAskPassChannel`）。届かなければ他の経路に回さず、理由をログに残して答えない。
        if let socketPath = environment[UITestAskPassChannel.socketPathKey], !socketPath.isEmpty {
            switch UITestAskPassChannel.ask(socketPath: socketPath, prompt: prompt, mode: mode, helperState: helperState) {
            case .answered(let text):
                FileHandle.standardOutput.write(Data((text + "\n").utf8))
                return 0
            case .cancelled:
                return 1
            case .failed(let reason):
                Log.host.error("askpass: ui-test listener not reachable (\(reason, privacy: .public))")
                return 1
            }
        }
        #endif
        let answer: String?
        switch askAgent(prompt: prompt, mode: mode, helperState: helperState) {
        case .answered(let text):
            answer = text
        case .cancelled:
            answer = nil
        case .unavailable(let reason):
            Log.host.notice("askpass: agent not available (\(reason, privacy: .public)); asking in this process")
            answer = presentLocally(dialog)
        }
        guard let answer else { return 1 }
        FileHandle.standardOutput.write(Data((answer + "\n").utf8))
        return 0
    }

    // MARK: - credential.helper

    /// HTTPS の質問のときだけ、保存の仕組みが設定されているかを調べる（案内を出すかどうかに使う）。
    private static func credentialHelperState(prompt: String, environment: [String: String]) -> AskPassHelperState {
        let classified = AskPassPrompt.classify(prompt)
        guard classified.offersCredentialHelperHint else { return .unknown }
        guard let gitPath = environment[AskPassEnvironment.gitPathKey], !gitPath.isEmpty else {
            Log.host.notice("askpass: git path is not given; credential.helper is not checked")
            return .unknown
        }
        do {
            // git は askpass を自分の作業フォルダで起動するので、ここはリポジトリ（Clone なら保存先の親）。
            let configured = try CredentialHelperCheck.isConfigured(
                gitPath: gitPath, directory: FileManager.default.currentDirectoryPath, url: classified.url,
                environment: environment
            )
            return AskPassHelperState(configured: configured)
        } catch {
            Log.host.error("askpass: credential.helper check failed: \(String(describing: error), privacy: .public)")
            return .unknown
        }
    }

    // MARK: - 常駐側に聞く

    private enum AgentResult {
        case answered(String)
        case cancelled
        case unavailable(String)
    }

    private static func askAgent(prompt: String, mode: AskPassMode, helperState: AskPassHelperState) -> AgentResult {
        guard let name = IPCConfig.machServiceName() else { return .unavailable("XPCMachServiceName is missing") }
        let client = HostClient(serviceName: name)
        defer { client.reset() }

        // 1. 常駐側が動いているか。動いていなければ待たずに自分で聞く。
        let pinged = DispatchSemaphore(value: 0)
        let pingBox = AnswerBox<Bool>()
        let pingProxy = client.proxy { _ in
            pingBox.set(false)
            pinged.signal()
        }
        guard let pingProxy else { return .unavailable("no proxy") }
        pingProxy.ping { reply in
            pingBox.set(reply == IPCConfig.pongReply)
            pinged.signal()
        }
        guard pinged.wait(timeout: .now() + pingTimeout) == .success else { return .unavailable("no answer to ping") }
        guard pingBox.get() == true else { return .unavailable("ping failed") }

        // 2. 質問を渡し、利用者が答えるまで待つ。
        let answered = DispatchSemaphore(value: 0)
        let box = AnswerBox<AgentResult>()
        let proxy = client.proxy { error in
            box.set(.unavailable("connection lost: \(error)"))
            answered.signal()
        }
        guard let proxy else { return .unavailable("no proxy") }
        proxy.askPass(prompt: prompt, mode: mode.rawValue, credentialHelperState: helperState.rawValue) { status, answer in
            switch AskPassReplyStatus(wireValue: status) {
            case .answered: box.set(.answered(answer))
            case .cancelled: box.set(.cancelled)
            case .refused: box.set(.unavailable("agent refused the request"))
            }
            answered.signal()
        }
        answered.wait()
        return box.get() ?? .unavailable("no result")
    }

    // MARK: - 自分で聞く

    /// 常駐側に届かないとき（`--ui-test` の単体起動など）は、このプロセスで窓を出す。
    private static func presentLocally(_ dialog: AskPassDialog) -> String? {
        let application = NSApplication.shared
        // Dock にアイコンを出さない。
        application.setActivationPolicy(.accessory)
        return AskPassPanel.run(dialog)
    }

    /// 通信用のスレッドから届く結果を、待っている側へ渡す。最初の 1 回だけを採る。
    private final class AnswerBox<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value?

        func set(_ new: Value) {
            lock.lock()
            if value == nil { value = new }
            lock.unlock()
        }

        func get() -> Value? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }
}
