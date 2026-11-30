import AppKit
import FinderSync
import Observation
import ServiceManagement
import TerrapinCore
import TerrapinIPC

@Observable
final class SettingsModel {
    private(set) var folders: [String] = []
    private(set) var extensionEnabled = false
    private(set) var agentStatus = ""
    private(set) var agentRunning = false
    /// 常駐サービスが、システム設定での許可を待っているか。
    private(set) var agentNeedsApproval = false
    /// 動いている常駐サービスのバージョン（分からないときは理由）。
    private(set) var runningAgentVersion = ""
    /// 動いている常駐サービスのアプリの場所（分からないときは空）。
    private(set) var runningAgentLocation = ""
    /// 常駐サービスのアプリが、記録されている場所にもう無いか。
    private(set) var runningAgentBundleMissing = false
    /// 「登録し直す」を押してから、結果が分かるまで。
    private(set) var isReregisteringAgent = false
    private(set) var agentMessage: String?
    private(set) var message: String?

    /// 「Git」タブの状態。
    let git: GitSettingsModel
    /// 「フック」タブの状態。
    let hooks = HooksModel()
    /// 「フック」タブの「git が動かすフック」の状態。
    let gitHooks: GitHooksSectionModel
    /// 「高速化」タブの状態。
    let fsMonitor: FSMonitorSettingsModel
    /// 「高速化」タブの「定期的な手入れ」の状態。
    let maintenance: MaintenanceSettingsModel
    /// 「一般」タブの「新しいバージョン」の状態（メニューバーのメニューと共有する）。
    let updates: UpdateNotifier
    /// 「一般」タブの「通知」の状態（操作の窓と共有する）。
    let completionNotifier: CompletionNotifier

    /// 無視されたファイルのバッジを表示するか。
    private(set) var showIgnoredBadge = Preferences.showIgnoredBadge

    func setShowIgnoredBadge(_ value: Bool) {
        guard value != showIgnoredBadge else { return }
        showIgnoredBadge = value
        Preferences.showIgnoredBadge = value
        onPreferencesChanged()
    }

    /// 未追跡ファイルがあるとき、親フォルダにも「未追跡」を出すか。
    private(set) var propagateUntracked = Preferences.propagateUntracked

    private(set) var appearance = Preferences.appearance

    func setAppearance(_ value: String) {
        guard value != appearance else { return }
        appearance = value
        Preferences.appearance = value
        AppAppearance.apply()
    }

    func setPropagateUntracked(_ value: Bool) {
        guard value != propagateUntracked else { return }
        propagateUntracked = value
        Preferences.propagateUntracked = value
        onPreferencesChanged()
    }

    private let store: WatchedFolderStore
    private let onPreferencesChanged: () -> Void
    /// 常駐側に場所とバージョンを聞くための接続（このプロセスが常駐側のときは使わない）。
    private let client = IPCConfig.machServiceName().map { HostClient(serviceName: $0) }
    private let isAgent = ProcessInfo.processInfo.environment[IPCConfig.agentEnvironmentKey] == "1"

    init(
        store: WatchedFolderStore, repositories: RepositoryStore, writeQueue: RepositoryQueue, updates: UpdateNotifier,
        completionNotifier: CompletionNotifier, onPreferencesChanged: @escaping () -> Void
    ) {
        self.store = store
        self.updates = updates
        self.completionNotifier = completionNotifier
        self.onPreferencesChanged = onPreferencesChanged
        self.git = GitSettingsModel(onPreferencesChanged: onPreferencesChanged)
        self.gitHooks = GitHooksSectionModel(store: store, repositories: repositories, queue: writeQueue)
        self.fsMonitor = FSMonitorSettingsModel(store: store, repositories: repositories, queue: writeQueue)
        self.maintenance = MaintenanceSettingsModel(store: store, repositories: repositories, queue: writeQueue)
    }

    func refresh() {
        folders = store.folders
        extensionEnabled = FIFinderSyncController.isExtensionEnabled
        let status = AgentRegistrar.service.status
        agentStatus = AgentRegistrar.localizedText(status)
        agentRunning = status == .enabled
        agentNeedsApproval = status == .requiresApproval
        loadRunningAgent()
        // システム設定の「通知」で変えて戻ってきたときのため（設定が切のあいだは読まない）。
        Task { @MainActor [completionNotifier] in await completionNotifier.refreshAuthorization() }
    }

    /// 動いている常駐のバージョンと場所を読む。このプロセスが常駐なら自分の情報、そうでなければ常駐に聞く。
    private func loadRunningAgent() {
        if isAgent {
            if let identity = AgentIdentity.current() {
                showRunningAgent(.success(identity))
            } else {
                showRunningAgent(.failure(HostClient.AgentIdentityQueryError.emptyReply))
            }
            return
        }
        guard agentRunning, let client else {
            runningAgentVersion = tr("動いていません")
            runningAgentLocation = ""
            runningAgentBundleMissing = false
            return
        }
        runningAgentVersion = tr("確認中…")
        client.queryAgentIdentity(timeout: 3) { [weak self] result in
            DispatchQueue.main.async { self?.showRunningAgent(result) }
        }
    }

    private func showRunningAgent(_ result: Result<AgentIdentity, Error>) {
        switch result {
        case .success(let identity):
            runningAgentVersion = identity.versionText
            runningAgentLocation = identity.bundlePath
            runningAgentBundleMissing = !FileManager.default.fileExists(atPath: identity.bundlePath)
        case .failure(let error):
            Log.host.error("running agent identity unavailable: \(String(describing: error), privacy: .public)")
            runningAgentVersion = error as? HostClient.AgentIdentityQueryError == .timedOut
                ? tr("答えがありません（古いバージョンの常駐の可能性があります）")
                : tr("確認できません")
            runningAgentLocation = ""
            runningAgentBundleMissing = false
        }
    }

    /// 常駐サービスの登録を解除して登録し直す。常駐が自分自身だと解除の途中で終了させられるので、
    /// 別のプロセスとしてアプリを起動して任せる。登録し直した常駐が設定画面を開き直す。
    func reregisterAgent() {
        guard !isReregisteringAgent else { return }
        isReregisteringAgent = true
        agentMessage = tr("登録し直しています…")
        AgentRegistrar.launchReregistration { [weak self] result in
            guard let self else { return }
            self.isReregisteringAgent = false
            switch result {
            case .success:
                Log.host.notice("agent re-registration launched from settings")
                self.agentMessage = tr("登録し直しを始めました。常駐サービスが入れ替わると、設定画面がもう一度開きます。")
            case .failure(.bundleMissing):
                Log.host.error("agent re-registration not launched: this app is no longer at its location")
                self.agentMessage = tr("動いている Terrapin が元の場所にありません。移動した先の Terrapin を開くと、自動で登録し直します。")
            case .failure(.openFailed(let detail)):
                Log.host.error("agent re-registration launch failed: \(detail, privacy: .public)")
                self.agentMessage = tr("登録し直しを始められませんでした（\(detail)）。")
            }
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func openExtensionSettings() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    func addFolder() {
        guard let url = PanelChooser.chooseFolder(prompt: tr("追加")) else { return }
        switch store.add(url) {
        case .ok:
            message = nil
        case .duplicate:
            message = tr("すでに追加されています。")
        case .insideExisting(let other):
            message = tr("「\(other)」の中にあるため追加できません（監視フォルダは入れ子にできません）。")
        case .containsExisting(let other):
            message = tr("「\(other)」を中に含むため追加できません（監視フォルダは入れ子にできません）。")
        case .rootNotAllowed:
            message = tr("ディスクの最上位は追加できません。")
        }
        folders = store.folders
    }

    /// 画面操作の自動テストで、同期フォルダの判定に使うホームを一時フォルダに変えるための環境変数（`--ui-test` のときだけ見る）。
    static let uiTestSyncHomeKey = "TERRAPIN_UITEST_SYNC_HOME"

    /// 同期フォルダの判定に使うホーム（監視フォルダと同じ形に正規化したもの）。
    private let syncHome: String = {
        #if DEBUG
        // 自動テストでは利用者の本物の同期フォルダに触らないよう、テストが指定した場所をホームとみなす（配布用ビルドには入らない）。
        if CommandLine.arguments.contains("--ui-test"),
           let path = ProcessInfo.processInfo.environment[SettingsModel.uiTestSyncHomeKey], !path.isEmpty {
            return PathKey.normalize(path: path)
        }
        #endif
        return PathKey.normalize(path: NSHomeDirectory())
    }()

    /// 監視フォルダが同期アプリのフォルダと重なるときの注意（重ならなければ nil）。根拠は `docs/SYNC_FOLDERS.md`。
    func syncFolderNote(for path: String) -> String? {
        switch SyncFolderRules.overlap(of: path, home: syncHome) {
        case nil:
            return nil
        case .inside(let service):
            let name: String
            switch service {
            case .iCloudDrive: name = "iCloud Drive"
            case .cloudStorage(let folder): name = folder
            case .dropbox: name = "Dropbox"
            }
            return tr("同期アプリ（\(name)）のフォルダの中です。同じ場所を同期アプリも Finder に表示していると、")
                + tr("Terrapin のバッジやショートカットメニューが出ないことがあります。")
                + tr("また Git は、リポジトリを同期サービスで同期すると壊れることがあると案内しています。")
        case .containsSyncFolder:
            return tr("中に同期アプリのフォルダ（iCloud Drive・CloudStorage・Dropbox）があります。")
                + tr("その中では、Terrapin のバッジやショートカットメニューが出ないことがあります。")
        }
    }

    func remove(_ path: String) {
        store.remove(path)
        message = nil
        folders = store.folders
    }
}
