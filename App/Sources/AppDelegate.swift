import AppKit
import TerrapinCore
import TerrapinIPC

/// 起動のされ方は 2 通りある。
/// - 常駐（launchd から起動）: 通信の待ち受け・メニューバーアイコン・画面を受け持つ。
/// - 直接起動（Finder や URL から）: 常駐側へ用件を渡して終了する。常駐側と話せないときだけ自分で画面を出す。
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let isAgent = ProcessInfo.processInfo.environment[IPCConfig.agentEnvironmentKey] == "1"
    private let store = WatchedFolderStore()
    private let repositories = RepositoryStore()
    private lazy var settings = SettingsWindowController(model: SettingsModel(store: store, onPreferencesChanged: { [weak self] in
        self?.configureRepositories()
    }))
    private lazy var client = IPCConfig.machServiceName().map { HostClient(serviceName: $0) }

    private var server: XPCServer?
    private var statusItem: StatusItemController?
    private var pendingURLs: [URL] = []
    private var isHosting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if isAgent {
            startHosting(withListener: true)
        } else {
            // URL で起動された場合、URL の受け取りがこの直後に来ることがあるので少し待つ。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.handOverToAgent() }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if isHosting {
            urls.forEach(handle(url:))
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    // MARK: - 常駐側

    private func startHosting(withListener: Bool) {
        isHosting = true
        statusItem = StatusItemController { [weak self] in self?.settings.show() }
        if withListener {
            guard let name = IPCConfig.machServiceName() else {
                Log.host.error("XPCMachServiceName is missing in Info.plist; listener not started")
                return
            }
            configureRepositories()
            let service = HostService(
                store: store,
                repositories: repositories,
                onShowSettings: { [weak self] in self?.settings.show() },
                onAction: { [weak self] in self?.perform($0) }
            )
            let server = XPCServer(serviceName: name, service: service)
            server.start()
            self.server = server
        }
        let urls = pendingURLs
        pendingURLs = []
        urls.forEach(handle(url:))
    }

    /// git の場所と設定を読み、状態の読み取りを有効にする（設定を変えたときも呼ぶ）。
    private func configureRepositories() {
        let propagate = Preferences.propagateUntracked
        let repositories = self.repositories
        DispatchQueue.global(qos: .userInitiated).async {
            let gitPath = GitBinaryLocator().locate()
            Task { await repositories.configure(gitPath: gitPath, propagateUntracked: propagate) }
        }
    }

    private func handle(url: URL) {
        guard let request = ActionRequest(url: url) else {
            Log.host.error("ignored an unknown URL")
            return
        }
        perform(request)
    }

    private func perform(_ request: ActionRequest) {
        Log.path("action \(request.name) selected=\(request.selectedPaths.count) target:", request.targetPath)
        guard let action = MenuAction(rawValue: request.name) else {
            Log.host.error("unknown action: \(request.name, privacy: .public)")
            return
        }
        switch action {
        case .settings:
            settings.show()
        default:
            // 各操作の画面は順次ここにつなぐ。
            Log.host.notice("no window yet for action: \(action.rawValue, privacy: .public)")
        }
    }

    // MARK: - 直接起動側

    private func handOverToAgent() {
        switch AgentRegistrar.registerIfNeeded() {
        case .success(let status):
            Log.host.notice("agent status: \(AgentRegistrar.text(status), privacy: .public)")
        case .failure(let error):
            Log.host.error("agent register failed: \(String(describing: error), privacy: .public)")
        }

        var settled = false
        let runStandalone: () -> Void = { [weak self] in
            DispatchQueue.main.async {
                guard let self, !settled else { return }
                settled = true
                // 常駐側と話せない。拡張とはつながらないが、設定と原因の表示はできるようにする。
                Log.host.error("agent is not reachable; running without XPC listener")
                let hadURLs = !self.pendingURLs.isEmpty
                self.startHosting(withListener: false)
                if !hadURLs { self.settings.show() }
            }
        }

        guard let client, let proxy = client.proxy(onError: { _ in runStandalone() }) else {
            runStandalone()
            return
        }
        proxy.ping { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, !settled else { return }
                settled = true
                self.forwardAndQuit(using: client)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { runStandalone() }
    }

    private func forwardAndQuit(using client: HostClient) {
        let quit: () -> Void = { DispatchQueue.main.async { NSApp.terminate(nil) } }
        guard let proxy = client.proxy(onError: { _ in quit() }) else {
            quit()
            return
        }
        let requests = pendingURLs.compactMap(ActionRequest.init(url:))
        pendingURLs = []
        if requests.isEmpty {
            proxy.showSettings()
        } else {
            for request in requests {
                proxy.triggerAction(name: request.name, targetPath: request.targetPath, selectedPaths: request.selectedPaths)
            }
        }
        // 同じ接続では送った順に届くので、最後の応答を待ってから終了すれば取りこぼさない。
        proxy.ping { _ in quit() }
    }
}
