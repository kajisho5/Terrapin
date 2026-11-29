import Foundation
import ServiceManagement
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
        case .enabled: return "動作中"
        case .notRegistered: return "未登録"
        case .requiresApproval: return "システム設定での許可が必要"
        case .notFound: return "登録用ファイルが見つかりません"
        @unknown default: return "不明"
        }
    }
}
