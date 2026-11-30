import Foundation
import Observation
import TerrapinCore

/// 設定画面「高速化」タブの状態。リポジトリごとに、git 組み込みのファイル監視（core.fsmonitor）を入れる・外す。
/// 既定はどのリポジトリもオフで、利用者が切り替えたリポジトリにだけ設定を書く。画面に関わる変更はメインスレッドで行う。
@Observable
final class FSMonitorSettingsModel {
    struct Row: Identifiable, Equatable {
        let root: String
        /// 読めたときの状態。
        var status: FSMonitorStatus?
        /// 状態を読めなかった理由。
        var problem: String?
        /// このリポジトリの設定にある、自動の読み取りで動きうるプログラムの設定（読めなかったら nil）。
        var programs: RepositoryProgramSettings? = nil
        var id: String { root }
    }

    private(set) var rows: [Row] = []
    private(set) var isLoading = false
    /// 一覧の上に出す注意（git が見つからない、監視フォルダを読めない、など）。
    private(set) var notice: String?
    /// 切り替えに失敗したときの理由。
    private(set) var errorText: String?
    /// 切り替えの途中のリポジトリ。
    private(set) var busyRoot: String?
    /// 利用者が信頼したリポジトリ（自動の読み取りでも、リポジトリの設定のプログラムを使う）。
    private(set) var trustedRoots: Set<String> = Preferences.trustedRepositoryRoots

    private let store: WatchedFolderStore
    private let repositories: RepositoryStore
    private let queue: RepositoryQueue
    private var cachedEnvironment: [String: String]?
    private var loadGeneration = 0

    init(store: WatchedFolderStore, repositories: RepositoryStore, queue: RepositoryQueue) {
        self.store = store
        self.repositories = repositories
        self.queue = queue
    }

    // MARK: - アプリが書いたことの記録

    /// アプリが core.fsmonitor=true を書いたリポジトリ。利用者がもともと設定していた値と区別し、オフのときに消してよいかを決める。
    private static let enabledRootsKey = "fsmonitorEnabledRepositories"

    private static var enabledRoots: Set<String> {
        get { Set(Preferences.defaults.stringArray(forKey: enabledRootsKey) ?? []) }
        set { Preferences.defaults.set(newValue.sorted(), forKey: enabledRootsKey) }
    }

    // MARK: - 読み込み

    @MainActor
    func reload() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        defer { if generation == loadGeneration { isLoading = false } }

        let known = await repositories.knownRoots()
        let candidates = FSMonitorCandidates.collect(watchedFolders: store.folders, known: known)
        guard generation == loadGeneration else { return }
        var notices: [String] = candidates.unreadableFolders.sorted { $0.key < $1.key }
            .map { tr("監視フォルダ「\($0.key)」の中を読めませんでした: \($0.value)") }

        guard let service = await makeService() else {
            guard generation == loadGeneration else { return }
            notice = ([tr("git が見つからないため、使えるかどうかを確かめられません。")] + notices).joined(separator: "\n")
            rows = candidates.repositories.map { Row(root: $0, status: nil, problem: tr("git が見つかりません")) }
            return
        }
        let environmentReason: FSMonitorUnavailableReason?
        do {
            environmentReason = try await service.environmentReason(in: NSHomeDirectory())
        } catch {
            guard generation == loadGeneration else { return }
            notice = ([tr("git のバージョンを確かめられませんでした: \(GitSettingsModel.describe(error))")] + notices).joined(separator: "\n")
            rows = candidates.repositories.map { Row(root: $0, status: nil, problem: tr("確かめられません")) }
            return
        }
        if let environmentReason {
            notices.insert(tr("この git では使えません: \(environmentReason.message)"), at: 0)
        }

        var loaded: [Row] = []
        for root in candidates.repositories {
            loaded.append(await readRow(root: root, service: service, environmentReason: environmentReason))
        }
        guard generation == loadGeneration else { return }
        rows = loaded
        notice = notices.isEmpty ? nil : notices.joined(separator: "\n")
    }

    @MainActor
    private func readRow(
        root: String, service: FSMonitorService, environmentReason: FSMonitorUnavailableReason?
    ) async -> Row {
        let appEnabled = Self.enabledRoots.contains(root)
        let isNetwork = FSMonitorService.isOnNetworkVolume(root)
        do {
            let status = try await queue.read(root: root) {
                try await service.status(
                    root: root, environmentReason: environmentReason, appEnabled: appEnabled, isNetworkVolume: isNetwork
                )
            }
            // アプリが書いたと覚えていても、利用者が local の値を変えていたら、その値は利用者のものとして手放す。
            if appEnabled, case .user(let scope, _) = status.setting, scope == "local" {
                Self.enabledRoots.remove(root)
                Log.host.notice("fsmonitor: local setting was changed by the user; no longer managed")
            }
            return Row(root: root, status: status, problem: nil, programs: await programs(root: root, runner: service.runner))
        } catch {
            Log.host.error("fsmonitor status failed: \(String(describing: error), privacy: .public)")
            return Row(root: root, status: nil, problem: tr("状態を読めませんでした: \(GitSettingsModel.describe(error))"))
        }
    }

    /// git の場所と実行環境を決めて、読み書きの道具を作る。git が見つからなければ nil。
    @MainActor
    private func makeService() async -> FSMonitorService? {
        let userPath = Preferences.gitPath
        let gitPath = await Task.detached(priority: .utility) { GitBinaryLocator().locate(userPath: userPath) }.value
        guard let gitPath else { return nil }
        let environment: [String: String]
        if let cachedEnvironment {
            environment = cachedEnvironment
        } else {
            // 常駐サービスから起動されたときは PATH が最小限なので、ログインシェルの PATH を引き継ぐ（初回だけ調べる）。
            let captured = await LoginEnvironment.capture()
            environment = LoginEnvironment.merge(current: ProcessInfo.processInfo.environment, captured: captured)
            cachedEnvironment = environment
        }
        return FSMonitorService(runner: GitRunner(gitPath: gitPath, environment: environment))
    }

    // MARK: - 切り替え

    /// オンにする・オフにする。書き込みは順番待ちを通す。終わったらその行を読み直す。
    @MainActor
    func setEnabled(_ enabled: Bool, root: String) async {
        guard busyRoot == nil, let status = rows.first(where: { $0.root == root })?.status, status.showsToggle,
              status.isOnByApp != enabled else { return }
        guard let service = await makeService() else {
            errorText = tr("git が見つかりません。")
            return
        }
        busyRoot = root
        errorText = nil
        defer { busyRoot = nil }
        if enabled {
            // 先に覚えておく（途中でアプリが終わっても、書いた設定をアプリのものとして外せるように）。失敗したら忘れる。
            Self.enabledRoots.insert(root)
            do {
                try await queue.write(root: root) { try await service.enable(root: root) }
                Log.host.notice("fsmonitor enabled for a repository")
            } catch {
                Self.enabledRoots.remove(root)
                Log.host.error("fsmonitor enable failed: \(String(describing: error), privacy: .public)")
                errorText = tr("オンにできませんでした。\(Self.describe(error))")
            }
        } else {
            do {
                try await queue.write(root: root) { try await service.disable(root: root) }
                Self.enabledRoots.remove(root)
                Log.host.notice("fsmonitor disabled for a repository")
            } catch {
                Log.host.error("fsmonitor disable failed: \(String(describing: error), privacy: .public)")
                errorText = tr("オフにできませんでした。\(Self.describe(error))")
            }
        }
        let environmentReason: FSMonitorUnavailableReason?
        do {
            environmentReason = try await service.environmentReason(in: NSHomeDirectory())
        } catch {
            errorText = [errorText, tr("git のバージョンを確かめられませんでした: \(GitSettingsModel.describe(error))")]
                .compactMap { $0 }.joined(separator: "\n")
            return
        }
        let row = await readRow(root: root, service: service, environmentReason: environmentReason)
        if let index = rows.firstIndex(where: { $0.root == root }) { rows[index] = row }
    }

    /// リポジトリの設定にある、自動の読み取りで動きうるプログラムの設定を読む（`git config` は設定のプログラムを動かさない）。
    @MainActor
    private func programs(root: String, runner: GitRunner) async -> RepositoryProgramSettings? {
        do {
            return try await RepositoryConfigGuard().inspect(root: root, runner: runner)
        } catch {
            Log.host.error("repository program settings could not be read: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    // MARK: - 信頼

    /// リポジトリを信頼する・やめる。信頼すると、自動の読み取りでもそのリポジトリの設定のプログラムを使う。
    /// 保存先は Terrapin の設定（リポジトリの中には書かない）。呼ぶ前に確認を出すこと（信頼するとき）。
    @MainActor
    func setTrusted(_ trusted: Bool, root: String) async {
        var roots = Preferences.trustedRepositoryRoots
        if trusted { roots.insert(root) } else { roots.remove(root) }
        Preferences.trustedRepositoryRoots = roots
        trustedRoots = roots
        Log.host.notice("repository trust changed (trusted: \(trusted, privacy: .public))")
        await repositories.setTrustedRoots(roots, changed: root)
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? FSMonitorError { return error.description }
        return GitSettingsModel.describe(error)
    }
}
