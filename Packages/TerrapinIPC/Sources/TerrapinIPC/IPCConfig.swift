import Foundation

/// Host と拡張で共有する名前の定義。
public enum IPCConfig {
    public static let logSubsystem = "com.seventh-well.terrapin"
    public static let agentLabel = "com.seventh-well.terrapin.agent"
    public static let agentPlistName = "com.seventh-well.terrapin.agent.plist"
    public static let extensionBundleID = "com.seventh-well.terrapin.findersync"
    public static let urlScheme = "terrapin"
    public static let pongReply = "pong"

    /// launchd から常駐プロセスとして起動されたことを示す環境変数。
    public static let agentEnvironmentKey = "TERRAPIN_AGENT"

    /// 監視フォルダが変わったことを拡張へ知らせる通知名。
    public static let watchedFoldersDidChange = Notification.Name("com.seventh-well.terrapin.watchedFoldersDidChange")

    /// リポジトリの状態が変わったことを拡張へ知らせる通知名。object にリポジトリの最上位のパスを載せる。
    public static let repositoryDidChange = Notification.Name("com.seventh-well.terrapin.repositoryDidChange")

    /// Info.plist に書かれた Mach Service 名（Team ID の前置きはビルド時に入る）。
    public static func machServiceName(bundle: Bundle = .main) -> String? {
        guard let name = bundle.object(forInfoDictionaryKey: "XPCMachServiceName") as? String, !name.isEmpty else {
            return nil
        }
        return name
    }
}
