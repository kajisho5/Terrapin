import Foundation
import Observation
import TerrapinCore

/// 設定画面「高速化」タブの「定期的な手入れ（git maintenance）」の状態。リポジトリごとに登録する・外す。
/// 自動では登録しない。利用者が確認して押したリポジトリだけを登録する。画面に関わる変更はメインスレッドで行う。
@Observable
final class MaintenanceSettingsModel {
    struct Row: Identifiable, Equatable {
        let root: String
        /// 読めたときの状態。
        var status: MaintenanceStatus?
        /// 状態を読めなかった理由。
        var problem: String?
        var id: String { root }
    }

    private(set) var rows: [Row] = []
    private(set) var isLoading = false
    /// 一覧の上に出す注意（git が見つからない、など）。
    private(set) var notice: String?
    /// 登録・解除・停止に失敗したときの理由。
    private(set) var errorText: String?
    /// 登録・解除・停止の途中か。
    private(set) var isBusy = false
    /// git が plist を置くフォルダ（`$HOME/Library/LaunchAgents`。git に渡す環境変数 `HOME` から求める）。
    private(set) var launchAgentsDirectory = MaintenanceScheduler.launchAgentsDirectory(home: NSHomeDirectory())
    /// いま置かれている plist のパス（launchd の登録の目安）。
    private(set) var installedPlists: [String] = []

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

    /// launchd の登録（plist）があるか。
    var isSchedulerInstalled: Bool { !installedPlists.isEmpty }

    /// 「定期実行をすべて止める」を実行できるリポジトリ（git の決まりで、リポジトリの中で実行する）。
    var rootForStopping: String? { rows.first { $0.status != nil }?.root }

    // MARK: - アプリが書いたことの記録

    /// 登録のときに、リポジトリの設定（local）に新しく増えた値（リポジトリの最上位 → 設定の名前）。
    /// 利用者がもともと書いていた値と区別し、外すときに消してよいものだけを消す。
    private static let addedSettingsKey = "maintenanceAddedSettings"

    private static var addedSettings: [String: [String]] {
        get { Preferences.defaults.dictionary(forKey: addedSettingsKey) as? [String: [String]] ?? [:] }
        set { Preferences.defaults.set(newValue, forKey: addedSettingsKey) }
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

        guard let (service, home) = await makeService() else {
            guard generation == loadGeneration else { return }
            notice = tr("git が見つからないため、登録の状態を確かめられません。")
            rows = candidates.repositories.map { Row(root: $0, status: nil, problem: tr("git が見つかりません")) }
            return
        }
        launchAgentsDirectory = MaintenanceScheduler.launchAgentsDirectory(home: home)
        installedPlists = MaintenanceScheduler.installedPlists(home: home)

        let registered: [String]
        do {
            registered = try await service.registeredPaths(in: "/")
        } catch {
            guard generation == loadGeneration else { return }
            Log.host.error("maintenance list failed: \(String(describing: error), privacy: .public)")
            notice = tr("登録の一覧（maintenance.repo）を読めませんでした: \(GitSettingsModel.describe(error))")
            rows = candidates.repositories.map { Row(root: $0, status: nil, problem: tr("確かめられません")) }
            return
        }
        var loaded: [Row] = []
        for root in candidates.repositories {
            loaded.append(await readRow(root: root, service: service, registered: registered))
        }
        guard generation == loadGeneration else { return }
        rows = loaded
        notice = nil
    }

    @MainActor
    private func readRow(root: String, service: MaintenanceService, registered: [String]) async -> Row {
        do {
            let status = try await queue.read(root: root) { try await service.status(root: root, registered: registered) }
            return Row(root: root, status: status, problem: nil)
        } catch {
            Log.host.error("maintenance status failed: \(String(describing: error), privacy: .public)")
            return Row(root: root, status: nil, problem: tr("状態を読めませんでした: \(GitSettingsModel.describe(error))"))
        }
    }

    /// git の場所と実行環境を決めて、読み書きの道具を作る。git が見つからなければ nil。
    /// `home` は git に渡す環境変数 `HOME`（git は plist の置き場所をここから求める）。
    @MainActor
    private func makeService() async -> (service: MaintenanceService, home: String)? {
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
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return (MaintenanceService(runner: GitRunner(gitPath: gitPath, environment: environment)), home)
    }

    // MARK: - 登録する・外す・止める

    /// 登録する（`git maintenance start`）。**呼ぶ前に確認を出すこと。** 書き込みは順番待ちを通す。終わったら読み直す。
    @MainActor
    func register(root: String) async {
        await perform(failure: { detail in tr("登録できませんでした。\(detail)") }) { service in
            let added = try await self.queue.write(root: root) { try await service.register(root: root) }
            // 登録済みのものをもう一度登録したとき（定期実行を始め直すとき）は、前に増えた値の記録を残す。
            var record = Self.addedSettings
            record[root] = Array(Set(record[root] ?? []).union(added.map(\.rawValue))).sorted()
            Self.addedSettings = record
            Log.host.notice("maintenance registered for a repository")
        }
    }

    /// 登録を外す（`git maintenance unregister`）。**呼ぶ前に確認を出すこと。** この画面の登録で増えた設定は消す。
    @MainActor
    func unregister(root: String) async {
        await perform(failure: { detail in tr("登録を外せませんでした。\(detail)") }) { service in
            let added = (Self.addedSettings[root] ?? []).compactMap(MaintenanceLocalSetting.init(rawValue:))
            try await self.queue.write(root: root) { try await service.unregister(root: root, restoring: added) }
            var record = Self.addedSettings
            record[root] = nil
            Self.addedSettings = record
            Log.host.notice("maintenance unregistered for a repository")
        }
    }

    /// launchd の登録を外す（`git maintenance stop`）。**呼ぶ前に確認を出すこと。** 登録の一覧は変えない。
    @MainActor
    func stopScheduler() async {
        guard let root = rootForStopping else { return }
        await perform(failure: { detail in tr("止められませんでした。\(detail)") }) { service in
            try await self.queue.write(root: root) { try await service.stopScheduler(in: root) }
            Log.host.notice("maintenance scheduler stopped")
        }
    }

    @MainActor
    private func perform(
        failure: (String) -> String, _ operation: (MaintenanceService) async throws -> Void
    ) async {
        guard !isBusy else { return }
        guard let (service, _) = await makeService() else {
            errorText = tr("git が見つかりません。")
            return
        }
        isBusy = true
        errorText = nil
        do {
            try await operation(service)
        } catch {
            Log.host.error("maintenance operation failed: \(String(describing: error), privacy: .public)")
            errorText = failure(Self.describe(error))
        }
        isBusy = false
        // launchd の登録は全部のリポジトリに共通なので、全部の行を読み直す。
        await reload()
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? MaintenanceError { return error.description }
        return GitSettingsModel.describe(error)
    }
}
