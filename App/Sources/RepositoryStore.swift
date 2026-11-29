import Foundation
import TerrapinCore
import TerrapinIPC

/// リポジトリごとの状態を持ち、ファイルの変更に合わせて読み直す。
actor RepositoryStore {
    private enum Outcome {
        case loaded(RepoSnapshot)
        /// リポジトリでなくなった（.git が消えた等）。
        case gone
        /// 一時的な失敗（他の git がロック中など）。前の状態を保つ。
        case failed
    }

    private struct Entry {
        var snapshot: RepoSnapshot?
        /// 途中の操作（メニューの先頭に出す）。状態を読み直すたびに、`.git` の中の目印のファイルから決める。
        var ongoingOperation: MenuOngoingOperation?
        var observers = 0
        var lastAccess = Date()
        var monitor: FSEventsMonitor?
        var loading: Task<Outcome, Never>?
        var debounce: Task<Void, Never>?
        var pendingSince: Date?
    }

    /// 最後の変更からこの時間だけ待って読み直す。
    private static let debounceNanoseconds: UInt64 = 300_000_000
    /// 変更が途切れなく続いても、この時間を超えては待たない。
    private static let maxWait: TimeInterval = 2
    /// 覚えておくリポジトリの上限。超えたら、開かれていないもののうち古い順に手放す。
    private static let maxRepositories = 30

    private var entries: [String: Entry] = [:]
    private var service: StatusService?
    /// 追跡ファイルの一覧は大きくなりうるので、索引が変わったときだけ取り直す。
    private let trackedFileCache = TrackedFileCache()
    /// 無視されたファイルのバッジを拡張へ返すか（設定）。
    private var showsIgnoredBadge = true

    func configure(gitPath: String?, propagateUntracked: Bool, showIgnoredBadge: Bool) async {
        let ignoredBadgeChanged = showsIgnoredBadge != showIgnoredBadge
        showsIgnoredBadge = showIgnoredBadge
        guard let gitPath else {
            service = nil
            Log.host.error("git was not found; badges are disabled")
            return
        }
        service = StatusService(
            runner: GitRunner(gitPath: gitPath), propagateUntracked: propagateUntracked, trackedFileCache: trackedFileCache,
            // 無視のバッジを出さないなら、無視されたファイルを集めない（大きなリポジトリで git status が速くなる）。
            includeIgnored: showIgnoredBadge
        )
        Log.host.notice("git: \(gitPath, privacy: .public)")
        for root in entries.keys { await refresh(root, since: Date()) }
        // 状態が同じままでも、返すバッジが変わるので、表示中のバッジを更新させる。
        if ignoredBadgeChanged {
            for root in entries.keys {
                DistributedNotificationCenter.default().postNotificationName(
                    IPCConfig.repositoryDidChange, object: root, userInfo: nil, deliverImmediately: true
                )
            }
        }
    }

    // MARK: - 拡張からの問い合わせ

    func statuses(for paths: [String]) async -> [String: String] {
        var result: [String: String] = [:]
        for path in paths {
            guard let root = RepositoryLocator.findRoot(for: path) else {
                result[path] = BadgeState.none.badgeIdentifier
                continue
            }
            let snapshot = await snapshot(for: root)
            var badge = snapshot?.badge(forAbsolutePath: path) ?? .none
            if badge == .ignored && !showsIgnoredBadge { badge = .none }
            result[path] = badge.badgeIdentifier
        }
        return result
    }

    func menuContext(for directory: String) async -> MenuContext {
        guard let root = RepositoryLocator.findRoot(for: directory) else { return .outside }
        let snapshot = await snapshot(for: root)
        return MenuContext(
            isInsideRepository: true, repositoryRoot: root,
            branch: snapshot?.branch, hasChanges: snapshot?.hasChanges ?? false,
            ahead: snapshot?.ahead, behind: snapshot?.behind,
            ongoingOperation: entries[root]?.ongoingOperation
        )
    }

    /// 状態を覚えているリポジトリの最上位（設定画面「高速化」の一覧に使う）。
    func knownRoots() -> [String] {
        Array(entries.keys)
    }

    func beginObserving(directory: String) async {
        guard let root = RepositoryLocator.findRoot(for: directory) else { return }
        entries[root, default: Entry()].observers += 1
        _ = await snapshot(for: root)
    }

    func endObserving(directory: String) {
        guard let root = RepositoryLocator.findRoot(for: directory), let count = entries[root]?.observers, count > 0 else { return }
        entries[root]?.observers = count - 1
    }

    // MARK: - 読み込み

    private func snapshot(for root: String) async -> RepoSnapshot? {
        entries[root, default: Entry()].lastAccess = Date()
        if let snapshot = entries[root]?.snapshot { return snapshot }
        return await load(root).snapshot
    }

    /// git から読み直す。同じリポジトリの読み込みが進行中なら、その結果を待って共有する。
    private func load(_ root: String) async -> (snapshot: RepoSnapshot?, changed: Bool) {
        if let running = entries[root]?.loading {
            // 読み込みを始めた側が結果を保存するより先に、こちらが再開されることがある。
            // 保存済みの値ではなく、読み込みの結果そのものを使う。
            switch await running.value {
            case .loaded(let snapshot): return (snapshot, false)
            case .gone: return (nil, false)
            case .failed: return (entries[root]?.snapshot, false)
            }
        }
        guard let service else { return (entries[root]?.snapshot, false) }
        let task = Task { () -> Outcome in
            do {
                return .loaded(try await service.snapshot(root: root))
            } catch let error as GitError where error.kind == .notARepository {
                return .gone
            } catch {
                Log.host.error("status failed: \(String(describing: error), privacy: .public)")
                return .failed
            }
        }
        entries[root, default: Entry()].loading = task
        let outcome = await task.value
        entries[root]?.loading = nil
        let old = entries[root]?.snapshot
        switch outcome {
        case .loaded(let new):
            entries[root]?.snapshot = new
            // 目印のファイルを見るだけなので git は起動しない。途中の操作だけが変わったときも、
            // 拡張にメニューの状況を取り直させるため「変わった」として扱う。
            let oldOperation = entries[root]?.ongoingOperation
            let newOperation = Self.menuOperation(RepositoryState.detect(root: root))
            entries[root]?.ongoingOperation = newOperation
            startMonitor(for: root)
            evictIfNeeded(keeping: root)
            return (new, new != old || newOperation != oldOperation)
        case .gone:
            entries[root]?.snapshot = nil
            return (nil, old != nil)
        case .failed:
            return (old, false)
        }
    }

    /// 中核の状態を、拡張へ渡すメニューの欄の値にする。
    private static func menuOperation(_ state: RepositoryState) -> MenuOngoingOperation? {
        switch state {
        case .normal: return nil
        case .merging: return .merge
        case .rebasing: return .rebase
        case .applyingPatches: return .applyingPatches
        case .cherryPicking: return .cherryPick
        case .reverting: return .revert
        case .bisecting: return .bisect
        }
    }

    /// 操作の直後など、ファイル監視を待たずに読み直す。
    func refreshNow(_ root: String) async {
        await refresh(root, since: Date())
    }

    private func refresh(_ root: String, since eventTime: Date) async {
        guard entries[root] != nil else { return }
        entries[root]?.pendingSince = nil
        // 進行中の読み込みは変更前の内容かもしれないので、終わるのを待ってから読み直す。
        if let running = entries[root]?.loading { _ = await running.value }
        let result = await load(root)
        let milliseconds = Int(Date().timeIntervalSince(eventTime) * 1000)
        Log.host.notice("refreshed in \(milliseconds, privacy: .public) ms (changed: \(result.changed, privacy: .public))")
        guard result.changed else { return }
        if result.snapshot == nil {
            // リポジトリでなくなった。監視をやめて忘れる。
            entries[root]?.monitor?.stop()
            entries[root] = nil
        }
        DistributedNotificationCenter.default().postNotificationName(
            IPCConfig.repositoryDidChange, object: root, userInfo: nil, deliverImmediately: true
        )
    }

    // MARK: - ファイル監視

    private func startMonitor(for root: String) {
        guard entries[root]?.monitor == nil else { return }
        entries[root]?.monitor = FSEventsMonitor(path: root) { [weak self] paths in
            guard FSEventFilter.needsRefresh(eventPaths: paths, root: root) else { return }
            Task { await self?.fileSystemChanged(root) }
        }
        Log.path("watching:", root)
    }

    private func fileSystemChanged(_ root: String) {
        guard entries[root] != nil else { return }
        let now = Date()
        let since = entries[root]?.pendingSince ?? now
        entries[root]?.pendingSince = since
        // 待ちすぎているときは予約済みの読み直しをそのまま走らせる。
        if now.timeIntervalSince(since) > Self.maxWait, entries[root]?.debounce != nil { return }
        entries[root]?.debounce?.cancel()
        entries[root]?.debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.debounceNanoseconds)
            guard !Task.isCancelled else { return }
            await self?.debounceFired(root, since: since)
        }
    }

    private func debounceFired(_ root: String, since: Date) async {
        entries[root]?.debounce = nil
        await refresh(root, since: since)
    }

    private func evictIfNeeded(keeping current: String) {
        while entries.count > Self.maxRepositories {
            let candidate = entries
                .filter { $0.key != current && $0.value.observers == 0 }
                .min { $0.value.lastAccess < $1.value.lastAccess }
            guard let candidate else { return }
            candidate.value.monitor?.stop()
            candidate.value.debounce?.cancel()
            entries[candidate.key] = nil
        }
    }
}
