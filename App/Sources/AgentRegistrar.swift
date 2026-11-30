import Foundation
import ServiceManagement
import TerrapinCore
import TerrapinIPC

/// 常駐サービス（LaunchAgent）の登録。登録すると、拡張が接続した時点で OS が Host を起動する。
enum AgentRegistrar {
    static var service: SMAppService { .agent(plistName: IPCConfig.agentPlistName) }

    static func registerIfNeeded() -> Result<SMAppService.Status, Error> {
        let service = service
        if service.status == .enabled { return .success(.enabled) }
        do {
            try service.register()
            return .success(service.status)
        } catch {
            return .failure(error)
        }
    }

    // MARK: - 登録し直す

    /// 登録を解除してから登録し直す。アプリを移動・更新した後、launchd が古い場所や古い実行ファイルを
    /// 起動し続けないようにするため。`completion` は任意のスレッドで 1 度だけ呼ばれる。
    ///
    /// - 登録済みのまま `register()` を呼んでも `kSMErrorAlreadyRegistered` になるだけなので、先に解除する。
    ///   https://developer.apple.com/documentation/servicemanagement/smappservice/register()
    /// - 解除すると動いている常駐プロセスは終了させられる（解除の完了を待ってから登録する）。
    ///   https://developer.apple.com/documentation/servicemanagement/smappservice/unregister()
    static func reregister(completion: @escaping (Result<SMAppService.Status, Error>) -> Void) {
        let service = service
        let status = service.status
        guard status == .enabled || status == .requiresApproval else {
            // 登録されていない（または登録用ファイルが見つからない）。解除するものが無いので登録だけ行う。
            Log.host.notice("agent re-register: was \(text(status), privacy: .public); registering only")
            register(service, retrying: true, completion: completion)
            return
        }
        service.unregister { error in
            if let error {
                Log.host.error("agent unregister failed: \(String(describing: error), privacy: .public)")
                completion(.failure(error))
                return
            }
            Log.host.notice("agent unregistered for re-register")
            register(service, retrying: true, completion: completion)
        }
    }

    /// 解除の直後の登録が失敗することがある、という報告がある（解除の完了後でも少し待つと通る）。
    /// https://developer.apple.com/forums/thread/768592
    /// そのため 1 秒おいて 1 度だけやり直す。2 度目も失敗したらそのエラーを返す。
    private static func register(_ service: SMAppService, retrying: Bool, completion: @escaping (Result<SMAppService.Status, Error>) -> Void) {
        do {
            try service.register()
            completion(.success(service.status))
        } catch {
            guard retrying else {
                completion(.failure(error))
                return
            }
            Log.host.notice("agent register failed right after unregister; retrying in 1 second: \(String(describing: error), privacy: .public)")
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                register(service, retrying: false, completion: completion)
            }
        }
    }

    /// 登録を解除する（アンインストール用）。動いている常駐プロセスも終了する。
    static func unregister() -> Result<SMAppService.Status, Error> {
        let service = service
        let status = service.status
        guard status == .enabled || status == .requiresApproval else { return .success(status) }
        do {
            try service.unregister()
            return .success(service.status)
        } catch {
            return .failure(error)
        }
    }

    /// 別のプロセスとして自分のアプリを起動し、登録し直させる（設定画面のボタン用）。
    /// 常駐プロセス自身が解除すると、登録し直す前に自分が終了させられるため、LaunchServices 経由で
    /// 新しいプロセスを起こして任せる（このプロセスの子ではないので、常駐と一緒には終了しない）。
    /// `completion` はメインスレッドで呼ばれる。`open` コマンド自体が失敗したときだけエラーになる。
    static func launchReregistration(completion: @escaping (Result<Void, ReregistrationLaunchError>) -> Void) {
        let bundlePath = Bundle.main.bundlePath
        guard FileManager.default.fileExists(atPath: bundlePath) else {
            completion(.failure(.bundleMissing))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-n", bundlePath, "--args", CommandLineTools.reregisterFlag, CommandLineTools.showSettingsFlag]
            process.standardInput = FileHandle.nullDevice
            let result: Result<Void, ReregistrationLaunchError>
            do {
                try process.run()
                process.waitUntilExit()
                result = process.terminationStatus == 0 ? .success(()) : .failure(.openFailed(tr("終了コード \(process.terminationStatus)")))
            } catch {
                result = .failure(.openFailed(String(describing: error)))
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    enum ReregistrationLaunchError: Error {
        /// 動いているアプリが元の場所に無い（移動・削除された）。
        case bundleMissing
        case openFailed(String)
    }

    // MARK: - 動いている常駐が自分と同じか

    enum Check {
        case decided(AgentRegistrationDecision, agent: AgentIdentity?)
        /// 判断に必要な情報が得られなかった。登録はそのままにする。
        case undecidable(String)
    }

    /// 動いている常駐に場所とバージョンを聞き、そのままにするか登録し直すかを決める。
    /// 先に ping が通っている（常駐が動いている）ことが前提。`completion` は任意のスレッドで呼ばれる。
    static func checkRunningAgent(client: HostClient, completion: @escaping (Check) -> Void) {
        guard let own = AgentIdentity.current() else {
            completion(.undecidable("this app's executable path is unknown"))
            return
        }
        client.queryAgentIdentity(timeout: 3) { result in
            switch result {
            case .success(let agent):
                let exists = FileManager.default.fileExists(atPath: agent.bundlePath)
                completion(.decided(AgentRegistrationPolicy.decide(own: own, agent: agent, agentBundleExists: exists), agent: agent))
            case .failure(let error):
                if error is DecodingError
                    || error as? HostClient.AgentIdentityQueryError == .emptyReply
                    || error as? HostClient.AgentIdentityQueryError == .noProxy {
                    completion(.undecidable(String(describing: error)))
                } else {
                    // 時間切れ・接続のエラー: 問い合わせを知らない古い常駐とみなす。
                    Log.host.notice("agent identity: no answer (\(String(describing: error), privacy: .public))")
                    completion(.decided(AgentRegistrationPolicy.decide(own: own, agent: nil, agentBundleExists: false), agent: nil))
                }
            }
        }
    }

    static func describe(_ decision: AgentRegistrationDecision) -> String {
        switch decision {
        case .keep(let reason): return "keep (\(reason.rawValue))"
        case .reregister(let reason): return "re-register (\(reason.rawValue))"
        }
    }

    // MARK: - 表示

    static func text(_ status: SMAppService.Status) -> String {
        switch status {
        case .enabled: return "enabled"
        case .notRegistered: return "notRegistered"
        case .requiresApproval: return "requiresApproval"
        case .notFound: return "notFound"
        @unknown default: return "unknown(\(status.rawValue))"
        }
    }

    static func localizedText(_ status: SMAppService.Status) -> String {
        switch status {
        case .enabled: return tr("動作中")
        case .notRegistered: return tr("未登録")
        case .requiresApproval: return tr("システム設定での許可が必要")
        case .notFound: return tr("登録用ファイルが見つかりません")
        @unknown default: return tr("不明")
        }
    }
}
