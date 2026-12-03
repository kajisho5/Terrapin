import AppKit
import ServiceManagement
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 起動のされ方は 2 通りある。
/// - 常駐（launchd から起動）: 通信の待ち受け・メニューバーアイコン・画面を受け持つ。
/// - 直接起動（Finder や URL から）: 常駐側へ用件を渡して終了する。常駐側と話せないときだけ自分で画面を出す。
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let isAgent = ProcessInfo.processInfo.environment[IPCConfig.agentEnvironmentKey] == "1"
    private let store = WatchedFolderStore()
    private let repositories = RepositoryStore()
    /// 「新しいバージョンがあります」の通知。自動の確認は常駐だけが始める。
    private let updates = UpdateNotifier()
    /// 時間のかかった操作が終わったときの通知（設定で入にしたときだけ）。
    let completionNotifier = CompletionNotifier()
    private lazy var settings = SettingsWindowController(model: SettingsModel(
        store: store, repositories: repositories, writeQueue: writeQueue, updates: updates,
        completionNotifier: completionNotifier,
        onPreferencesChanged: { [weak self] in self?.configureRepositories() }
    ))
    private lazy var client = IPCConfig.machServiceName().map { HostClient(serviceName: $0) }

    let dialogs = DialogWindowManager()
    /// git を実行する道具。git の場所が分かるまでは nil。
    var gitRunner: GitRunner?
    /// git の場所と実行環境を調べ終えたか（見つからなかった場合も true）。
    private var gitResolved = false
    /// git の準備が終わる前に届いた操作。準備が終わったら順に実行する。
    private var waitingRequests: [ActionRequest] = []
    /// 同じリポジトリへの書き込み操作を 1 つずつ順番に実行するための順番待ち。
    let writeQueue = RepositoryQueue()

    private var server: XPCServer?
    /// askpass の質問を 1 つずつ出す。
    private let askPassPresenter = AskPassPresenter()
    #if DEBUG
    /// 画面テスト（`--ui-test`）のときだけ使う、askpass の質問の待ち受け。
    private var uiTestAskPassListener: UITestAskPassListener?
    #endif
    private var statusItem: StatusItemController?
    /// Finder の「サービス」から Commit・Diff・Log を開く受け口（Issue #81、`ServiceMenuProvider`）。
    private lazy var serviceProvider = ServiceMenuProvider(
        onOpen: { [weak self] request in self?.receiveServiceRequest(request) },
        onRefused: { [weak self] item, refusal in self?.showServiceRefusal(item, refusal) }
    )
    private var pendingURLs: [URL] = []
    private var isHosting = false
    /// git を動かす環境（ログインシェルの PATH と SSH の設定を引き継いだもの）。起動後に初めて要るときに 1 回だけ取り、
    /// 設定を変えたとき（`configureRepositories`）も使い回す。取った値は git の場所の設定によらない
    /// （ログインシェルの起動に git の場所は使わない）ので、git の場所を変えても取り直す必要は無い。
    /// シェルの設定ファイル（.zprofile など）を書き換えたときは、アプリを起動し直すまで反映されない。
    private lazy var loginEnvironment = Task.detached(priority: .userInitiated) { () -> [String: String] in
        let captured = await LoginEnvironment.capture()
        Log.host.notice("login environment captured: \(captured != nil, privacy: .public)")
        return LoginEnvironment.merge(current: ProcessInfo.processInfo.environment, captured: captured)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppAppearance.apply()
        MainMenu.install()
        #if DEBUG
        // 画面操作の自動テスト用（配布用ビルドには入らない）。常駐側へ渡さず、このプロセスで画面を開く。
        if CommandLine.arguments.contains("--ui-test") {
            // ファイル・フォルダを選ぶ対話の答えを、テストから環境変数で受け取る（渡されなければ対話は通常どおり）。
            PanelChooser.configureForUITest(environment: ProcessInfo.processInfo.environment)
            // 認証の質問を、このプロセスの窓に出させる（常駐の有無で窓の出るプロセスが変わらないように）。
            // git の準備（環境変数の取り込み）より前に始める。
            uiTestAskPassListener = UITestAskPassListener.start { [weak self] dialog, completion in
                guard let self else {
                    completion(nil)
                    return
                }
                self.askPassPresenter.ask(dialog, completion: completion)
            }
            startHosting(withListener: false)
            if let request = Self.uiTestRequest() { perform(request) }
            return
        }
        #endif
        if isAgent {
            startHosting(withListener: true)
            registerServices(updateList: true)
        } else {
            registerServices(updateList: false)
            // URL やサービスで起動された場合、その受け取りがこの直後に来ることがあるので少し待つ。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.handOverToAgent() }
        }
    }

    // MARK: - サービス（Finder の「サービス」。Issue #81）

    /// サービスの受け口を登録する。登録した直後から用件が届くことがあるので、受けられる状態になってから呼ぶ（Apple の文書）。
    /// 常駐が先に登録していれば、システムは常駐に届ける。常駐が動いていなければシステムがアプリを起動し、
    /// 直接起動の側が受けて、URL と同じ道で常駐へ渡す。
    /// - Parameter updateList: システムのサービスの一覧を作り直させるか。一覧はログインのときに作られるので、
    ///   入れたばかりや置き換えたばかりのアプリのサービスは、ログインし直すまで出ないことがある。常駐はログインのときと、
    ///   アプリを置き換えて登録し直したときに起動するので、そのときに 1 回だけ作り直させる（`NSUpdateDynamicServices`）。
    private func registerServices(updateList: Bool) {
        NSApp.servicesProvider = serviceProvider
        if updateList { NSUpdateDynamicServices() }
        Log.host.notice("services provider registered (list updated: \(updateList, privacy: .public))")
    }

    private func receiveServiceRequest(_ request: ActionRequest) {
        if isHosting {
            perform(request)
        } else if let url = request.url {
            // 直接起動の側。URL で起動されたときと同じく、常駐へ渡す（常駐と話せなければ、このプロセスで開く）。
            pendingURLs.append(url)
        } else {
            Log.host.error("service: the request could not be passed on: \(request.name, privacy: .public)")
        }
    }

    /// 受け取った項目では画面を開けない。理由を知らせる（ショートカット App のアクションと同じ文）。
    private func showServiceRefusal(_ item: ServiceMenuItem, _ refusal: ServiceMenuError) {
        // 直接起動の側は、用件を渡すとすぐ終了する。知らせを閉じるまで終了を待たせ、設定画面もひとりでに開かない
        // （ショートカットの操作と同じ仕組み。`forwardAndQuit`）。
        ShortcutActivity.shared.begin()
        // サービスの呼び出しにはすぐ返し、知らせは後で出す（呼び出した Finder を待たせない）。
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            DailyAlert.notify(title: item.windowName, message: refusal.message)
            ShortcutActivity.shared.end()
        }
    }

    #if DEBUG
    /// `--action <名前> --target <フォルダ> [--selected <パス>]...` から操作を組み立てる。
    private static func uiTestRequest() -> ActionRequest? {
        let arguments = CommandLine.arguments
        func values(after flag: String) -> [String] {
            arguments.indices.filter { arguments[$0] == flag && $0 + 1 < arguments.count }.map { arguments[$0 + 1] }
        }
        guard let name = values(after: "--action").first, let target = values(after: "--target").first else { return nil }
        return ActionRequest(name: name, targetPath: PathKey.normalize(path: target), selectedPaths: values(after: "--selected").map { PathKey.normalize(path: $0) })
    }
    #endif

    func applicationWillTerminate(_ notification: Notification) {
        // 公開中の Daemon を残さない（終わるまで待ち、間に合わなければ強制終了する）。
        GitDaemonRegistry.shared.stopAll()
        // 拡張は Host が落ちると見ているフォルダを伝え直す（そのとき launchd が Host を起動し直す）。
        // 利用者が終了させたときは起動し直さないよう、先に知らせる。強制終了ではここを通らないので伝え直しが動く。
        if isAgent {
            DistributedNotificationCenter.default().postNotificationName(
                IPCConfig.hostWillQuit, object: nil, userInfo: nil, deliverImmediately: true
            )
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
        statusItem = StatusItemController(
            updates: updates,
            onShowSettings: { [weak self] in self?.settings.show() },
            onAction: { [weak self] in self?.perform($0) }
        )
        // 終わった操作の通知。設定が切のあいだは、macOS の通知の仕組みに触らない。
        completionNotifier.isWindowFrontmost = { [weak self] key in self?.dialogs.isFrontmost(key: key) ?? false }
        completionNotifier.start { [weak self] key in
            // 通知が押された。操作の窓がまだ開いていれば前面に出す。
            if let key {
                self?.dialogs.bringToFront(key: key)
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        // 常駐側と話せず単独で動く場合も、操作を受けられるよう git の準備は必ず行う。
        configureRepositories()
        // 新しいバージョンの自動の確認は常駐だけ（直接起動・画面操作のテストでは「今すぐ確認」だけが確認する）。
        if isAgent { updates.startAutomaticChecks() }
        if withListener {
            guard let name = IPCConfig.machServiceName() else {
                Log.host.error("XPCMachServiceName is missing in Info.plist; listener not started")
                return
            }
            let service = HostService(
                store: store,
                repositories: repositories,
                onShowSettings: { [weak self] in self?.settings.show() },
                onAction: { [weak self] in self?.perform($0) },
                onAskPass: { [weak self] dialog, completion in
                    guard let self else {
                        completion(nil)
                        return
                    }
                    self.askPassPresenter.ask(dialog, completion: completion)
                }
            )
            // 書き込み操作が終わったら、ファイル監視を待たずにすぐ状態を読み直す。
            let repositories = self.repositories
            let queue = writeQueue
            Task {
                await queue.addWriteObserver { root in
                    Task { await repositories.refreshNow(root) }
                }
            }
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
        let showIgnored = Preferences.showIgnoredBadge
        let userGitPath = Preferences.gitPath
        let trustedRoots = Preferences.trustedRepositoryRoots
        let repositories = self.repositories
        let loginEnvironment = self.loginEnvironment
        DispatchQueue.global(qos: .userInitiated).async {
            let askPassScript = Self.installAskPassScript()
            let gitPath = GitBinaryLocator().locate(userPath: userGitPath)
            Task {
                await repositories.configure(
                    gitPath: gitPath, propagateUntracked: propagate, showIgnoredBadge: showIgnored, trustedRoots: trustedRoots
                )
            }
            // 常駐サービスとして起動すると PATH が最小限になる。ターミナルと同じ結果になるよう、
            // ログインシェルの PATH と SSH の設定を引き継いだ環境で git を動かす（取得は起動後の 1 回だけ）。
            Task {
                let environment = await loginEnvironment.value
                // git と同じフォルダにある拡張コマンド（Homebrew の git-lfs など）も見つかるようにする。
                let runner = gitPath.map {
                    GitRunner(
                        gitPath: $0, environment: LoginEnvironment.addingDirectory(ofGit: $0, to: environment),
                        askPassScriptPath: askPassScript
                    )
                }
                await MainActor.run { self.gitBecameReady(runner) }
            }
        }
    }

    /// 認証の質問を受ける askpass のスクリプトを書き出す（起動のたび・設定を変えたとき）。
    /// 書き出せなければ、認証が要る操作は今までどおり質問されずに失敗する（理由はログに残す）。
    private static func installAskPassScript() -> String? {
        guard let executable = Bundle.main.executableURL?.path else {
            Log.host.error("askpass script not installed: executable path is unknown")
            return nil
        }
        do {
            let path = try AskPassScript.install(executablePath: executable)
            Log.host.notice("askpass script ready")
            return path
        } catch {
            Log.host.error("askpass script not installed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func handle(url: URL) {
        guard let request = ActionRequest(url: url) else {
            Log.host.error("ignored an unknown URL")
            return
        }
        perform(request)
    }

    /// git の準備が終わった。待たせていた操作を順に実行する。
    private func gitBecameReady(_ runner: GitRunner?) {
        gitRunner = runner
        gitResolved = true
        let waiting = waitingRequests
        waitingRequests = []
        Log.host.notice("git ready: \(runner != nil, privacy: .public), waiting actions: \(waiting.count, privacy: .public)")
        waiting.forEach(perform)
    }

    private func perform(_ request: ActionRequest) {
        // 起動直後は git の準備（場所と実行環境の確認）が終わっていないことがある。
        // その間に届いた操作は捨てずに待たせる（設定画面だけは git が要らないのですぐ開く）。
        if !gitResolved, request.name != MenuAction.settings.rawValue {
            waitingRequests.append(request)
            Log.host.notice("action queued until git is ready: \(request.name, privacy: .public)")
            return
        }
        Log.path("action \(request.name) selected=\(request.selectedPaths.count) target:", request.targetPath)
        guard let action = MenuAction(rawValue: request.name) else {
            Log.host.error("unknown action: \(request.name, privacy: .public)")
            return
        }
        switch action {
        case .settings:
            settings.show()
        case .diff:
            showDiff(for: request)
        case .commit:
            showCommit(for: request)
        case .fetch:
            showOperation(.fetch, for: request)
        case .pull:
            showOperation(.pull, for: request)
        case .push:
            showOperation(.push, for: request)
        case .sync:
            showOperation(.sync, for: request)
        case .log:
            showSelectionLog(for: request)
        case .clone:
            showClone(for: request)
        case .initRepository:
            performInit(for: request)
        case .revert:
            showRevert(for: request)
        case .switchBranch:
            showSwitch(for: request)
        case .createBranch:
            showCreateBranch(for: request)
        case .createTag:
            showCreateTag(for: request)
        case .refBrowser:
            showRefBrowser(for: request) { [weak self] ref in self?.showLog(for: request, ref: ref) }
        case .remotes:
            showRemotes(for: request)
        case .stashSave:
            showStashSave(for: request)
        case .stashPop:
            showStashList(for: request)
        case .add:
            performAdd(for: request)
        case .ignore:
            showIgnore(for: request)
        case .merge:
            showMerge(for: request)
        case .rebase:
            showRebase(for: request)
        case .reflog:
            showReflog(for: request)
        case .conflicts:
            showConflicts(for: request)
        case .blame:
            showBlame(for: request)
        case .bisect:
            showBisect(for: request)
        case .export:
            showExport(for: request)
        case .createPatch:
            showCreatePatch(for: request)
        case .applyPatch:
            showApplyPatch(for: request)
        case .cleanup:
            showCleanup(for: request)
        case .remove:
            showRemove(for: request)
        case .rename:
            showRename(for: request)
        case .status:
            showStatus(for: request)
        case .submodules:
            showSubmodules(for: request)
        case .worktrees:
            showWorktrees(for: request)
        case .lfs:
            showLFS(for: request)
        case .revisionGraph:
            showRevisionGraph(for: request)
        case .repoBrowser:
            showRepoBrowser(for: request)
        case .requestPull:
            showRequestPull(for: request)
        case .daemon:
            showDaemon(for: request)
        case .svn:
            showSVN(for: request)
        case .move:
            showMove(for: request)
        case .info:
            showInfo(for: request)
        case .openRemotePage:
            performRemotePage(for: request, copy: false)
        case .copyRemoteLink:
            performRemotePage(for: request, copy: true)
        case .safeDirectory:
            performSafeDirectory(for: request)
        case .branchCleanup:
            showBranchCleanup(for: request)
        case .undoLast:
            showUndo(for: request)
        }
    }

    /// 操作のあと、ファイル監視を待たずに常駐の状態（バッジとメニューの状況）を読み直す。
    func refreshRepositoryState(root: String) {
        let repositories = self.repositories
        Task { await repositories.refreshNow(root) }
    }

    /// 操作の対象になるリポジトリと git の準備を確かめる。だめなら理由をログに残して nil。
    func repositoryContext(for request: ActionRequest) -> (root: String, runner: GitRunner)? {
        guard let runner = gitRunner else {
            Log.host.error("git is not ready; action ignored: \(request.name, privacy: .public)")
            return nil
        }
        guard let root = RepositoryLocator.findRoot(for: request.targetPath) else {
            Log.host.error("not inside a repository; action ignored: \(request.name, privacy: .public)")
            return nil
        }
        // メニューバーの「最近のリポジトリ」に出す。
        Preferences.recordRecentRepository(root)
        return (root, runner)
    }

    func relativePaths(_ paths: [String], in root: String) -> [String] {
        let prefix = root + "/"
        return paths.compactMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil }
    }

    private func showDiff(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let paths = relativePaths(request.selectedPaths, in: context.root)
        guard !paths.isEmpty else {
            Log.host.error("diff needs at least one selected file")
            return
        }
        let name = (context.root as NSString).lastPathComponent
        let model = DiffWindowModel(root: context.root, relativePaths: paths, runner: context.runner)
        dialogs.show(
            key: "diff:\(context.root):\(paths.joined(separator: "|"))", title: "Diff — \(name)",
            size: NSSize(width: 900, height: 600), minSize: NSSize(width: 520, height: 320)
        ) { _ in
            DiffWindowView(model: model)
        }
        Log.host.notice("diff window opened: \(paths.count, privacy: .public) file(s)")
    }

    /// ショートカットメニューの「Log」。ファイルかフォルダを 1 つだけ選んでいればその履歴に絞り、
    /// 選択なし・複数選択・リポジトリの最上位を選んだときはリポジトリ全体の履歴を開く。
    private func showSelectionLog(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        var pathFilter: LogPathFilter?
        if request.selectedPaths.count == 1, let path = relativePaths(request.selectedPaths, in: context.root).first {
            let absolute = request.selectedPaths[0]
            let isFolder: Bool
            do {
                // シンボリックリンクは辿らない（git はリンクそのものを 1 つのファイルとして扱う）。
                isFolder = try FileManager.default.attributesOfItem(atPath: absolute)[.type] as? FileAttributeType == .typeDirectory
            } catch {
                // 作業ツリーに無いパス（消したファイルなど）は、ファイルとしてリネーム前まで辿る。
                Log.host.notice("log path is not in the working tree; treated as a file: \(String(describing: error), privacy: .public)")
                isFolder = false
            }
            pathFilter = LogPathFilter(path: path, isFolder: isFolder)
        }
        showLog(for: request, pathFilter: pathFilter)
    }

    /// - Parameters:
    ///   - ref: 起点にする参照やコミット（refs/heads/main、refs/tags/v1.0、ハッシュなど）。nil なら現在のブランチ。
    ///   - pathFilter: 履歴を絞るファイルまたはフォルダ。nil ならリポジトリ全体。
    func showLog(for request: ActionRequest, ref: String? = nil, pathFilter: LogPathFilter? = nil) {
        guard let context = repositoryContext(for: request) else { return }
        let name = (context.root as NSString).lastPathComponent
        let model = LogWindowModel(
            root: context.root, runner: context.runner,
            initialScope: ref.map { LogScopeChoice.branch($0) } ?? LogScopeChoice.current, pathFilter: pathFilter
        )
        let root = context.root
        let runner = context.runner
        model.onAction = { [weak self, weak model] action, commit in
            self?.handleLogAction(
                action, commit: commit, root: root, runner: runner, request: request,
                onChanged: { model?.reload() }
            )
        }
        model.onCompare = { [weak self] base, target in
            self?.showCompareDiff(root: root, runner: runner, base: base, target: target)
        }
        model.onRebase = { [weak self] preset in
            self?.showRebase(root: root, runner: runner, preset: preset)
        }
        var key = ref.map { "log:\(context.root):\($0)" } ?? "log:\(context.root)"
        var title = "Log — \(name)"
        if let pathFilter {
            // 行の範囲の履歴は、範囲ごとに別の画面にする。
            key += ":path:\(pathFilter.displayText)"
            title = "Log — \(name)/\(pathFilter.displayText)"
        }
        dialogs.show(
            key: key, title: title,
            size: NSSize(width: 1000, height: 680), minSize: NSSize(width: 640, height: 420)
        ) { _ in
            LogWindowView(model: model)
        }
        Log.host.notice("log window opened")
    }

    /// 履歴画面の「作業ツリーと比較」。あるコミットと作業ツリーの差分の画面を開く。
    func showWorkingTreeComparison(root: String, runner: GitRunner, commit: Commit) {
        let name = (root as NSString).lastPathComponent
        let model = LogWorkingTreeDiffModel(root: root, runner: runner, commit: commit)
        dialogs.show(
            key: "worktree-diff:\(root):\(commit.hash)", title: tr("Diff \(commit.shortHash)..作業ツリー — \(name)"),
            size: NSSize(width: 960, height: 620), minSize: NSSize(width: 560, height: 340)
        ) { _ in
            LogWorkingTreeDiffView(model: model)
        }
        Log.host.notice("working-tree diff window opened")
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
        let fallBack: () -> Void = { [weak self] in
            DispatchQueue.main.async {
                guard let self, !settled else { return }
                settled = true
                Log.host.error("agent is not reachable; running without XPC listener")
                self.runStandalone()
            }
        }

        guard let client, let proxy = client.proxy(onError: { _ in fallBack() }) else {
            fallBack()
            return
        }
        proxy.ping { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, !settled else { return }
                settled = true
                self.checkAgentThenForward(using: client)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { fallBack() }
    }

    /// 常駐側と話せない。拡張とはつながらないが、設定と原因の表示はできるようにする。
    private func runStandalone() {
        let hadURLs = !pendingURLs.isEmpty
        startHosting(withListener: false)
        if !hadURLs { settings.show() }
    }

    /// 動いている常駐が、移動前の場所や古いバージョンのままなら登録し直してから用件を渡す（判定は AgentRegistrationPolicy）。
    private func checkAgentThenForward(using client: HostClient) {
        AgentRegistrar.checkRunningAgent(client: client) { check in
            DispatchQueue.main.async {
                guard case .decided(.reregister(let reason), _) = check else {
                    switch check {
                    case .decided(let decision, _):
                        Log.host.notice("agent check: \(AgentRegistrar.describe(decision), privacy: .public)")
                    case .undecidable(let detail):
                        Log.host.error("agent check undecidable; registration left as is: \(detail, privacy: .public)")
                    }
                    self.forwardAndQuit(using: client)
                    return
                }
                Log.host.notice("agent check: re-register (\(reason.rawValue, privacy: .public))")
                AgentRegistrar.reregister { result in
                    DispatchQueue.main.async { self.finishReregister(result, using: client) }
                }
            }
        }
    }

    private func finishReregister(_ result: Result<SMAppService.Status, Error>, using client: HostClient) {
        switch result {
        case .success(let status) where status == .enabled:
            Log.host.notice("agent re-registered")
            // 古い常駐は終了している。次の接続で launchd が新しい登録の常駐を起動する。
            client.reset()
            AgentRegistrar.checkRunningAgent(client: client) { check in
                switch check {
                case .decided(let decision, _):
                    Log.host.notice("agent check after re-register: \(AgentRegistrar.describe(decision), privacy: .public)")
                case .undecidable(let detail):
                    Log.host.error("agent check after re-register undecidable: \(detail, privacy: .public)")
                }
                DispatchQueue.main.async { self.forwardAndQuit(using: client) }
            }
        case .success(let status):
            // 許可待ちなど。常駐は起動できないので、このプロセスで設定画面（許可の案内）を出す。
            Log.host.error("agent re-registered but not enabled: \(AgentRegistrar.text(status), privacy: .public)")
            runStandalone()
        case .failure(let error):
            Log.host.error("agent re-register failed: \(String(describing: error), privacy: .public)")
            runStandalone()
        }
    }

    private func forwardAndQuit(using client: HostClient) {
        // ショートカット（App Intents）の操作がこのプロセスで動いている間は、結果を返し終えるまで終了を待つ（docs/SHORTCUTS.md）。
        let quit: () -> Void = {
            ShortcutActivity.shared.whenIdle { DispatchQueue.main.async { NSApp.terminate(nil) } }
        }
        guard let proxy = client.proxy(onError: { _ in quit() }) else {
            quit()
            return
        }
        let requests = pendingURLs.compactMap(ActionRequest.init(url:))
        pendingURLs = []
        if requests.isEmpty {
            // システムがショートカットの実行のために起動したときは、設定画面を開かない（操作がもう始まっていれば、そう判断する）。
            if ShortcutActivity.shared.hasStarted {
                Log.host.notice("launched for a shortcut; settings not shown")
            } else {
                proxy.showSettings()
            }
        } else {
            for request in requests {
                proxy.triggerAction(name: request.name, targetPath: request.targetPath, selectedPaths: request.selectedPaths)
            }
        }
        // 同じ接続では送った順に届くので、最後の応答を待ってから終了すれば取りこぼさない。
        proxy.ping { _ in quit() }
    }
}
