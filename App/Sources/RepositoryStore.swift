import Foundation
import TerrapinCore
import TerrapinIPC

/// リポジトリごとの状態を持ち、ファイルの変更に合わせて読み直す。
actor RepositoryStore {
    private enum Outcome {
        /// `hasRemotePage` は、origin から Web のページの場所が分かるか。読めなかったときは nil（前の値を保つ）。
        case loaded(RepoSnapshot, hasRemotePage: Bool?)
        /// リポジトリでなくなった（.git が消えた等）。
        case gone
        /// 一時的な失敗（他の git がロック中など）。前の状態を保つ。
        case failed
        /// フォルダの持ち主が今の利用者と違うため、git が読み取りを断った（safe.directory）。
        /// 利用者が例外に足すまで読めないので、メニューに理由と直し方の入口を出す。
        case refusedByOwnership
    }

    private struct Entry {
        var snapshot: RepoSnapshot?
        /// 途中の操作（メニューの先頭に出す）。状態を読み直すたびに、`.git` の中の目印のファイルから決める。
        var ongoingOperation: MenuOngoingOperation?
        /// origin の URL から Web のページの場所が分かるか（メニューに「リモートのページを開く」を出すか）。
        /// 状態を読み直すたびに git の設定から読み、ここに覚える（メニューを開くたびには git を動かさない）。
        var hasRemotePage = false
        /// Finder が開いている、このリポジトリの中のフォルダの数（拡張の beginObserving / endObserving）。
        var observers = 0
        /// 最後に見られた時刻（問い合わせ、または Finder が閉じた時刻）。監視を止めるか（`MonitorIdlePolicy`）と、
        /// 30 件を超えたときに手放す順に使う。
        var lastAccess = Date()
        var monitor: FSEventsMonitor?
        var loading: Task<Outcome, Never>?
        var debounce: Task<Void, Never>?
        var pendingSince: Date?
        /// 見られなくなったリポジトリの監視を止めるかを、あとで確かめる予約。
        var idleCheck: Task<Void, Never>?
        /// 見られないまま時間がたったので、監視を止めて状態を捨てた。次に問い合わせられたときに読み直して監視を再開する。
        var isIdleStopped = false
        /// 最後の読み取りを、git が「持ち主が違う」と断った（safe.directory）。読めたら false に戻す。
        var hasOwnershipProblem = false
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
    /// 自動の読み取りで、リポジトリの設定にあるプログラムを動かさないための確かめ（信頼したリポジトリを除く）。
    private let configGuard = RepositoryConfigGuard()

    func configure(gitPath: String?, propagateUntracked: Bool, showIgnoredBadge: Bool, trustedRoots: Set<String>) async {
        await configGuard.setTrustedRoots(trustedRoots)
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
            includeIgnored: showIgnoredBadge, configGuard: configGuard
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
            ongoingOperation: entries[root]?.ongoingOperation,
            // 競合は優先度がいちばん高いので、最上位のバッジが競合なら、どこかに競合したファイルが残っている。
            hasConflicts: snapshot?.badge(forRelativePath: "") == .conflict,
            // 状態を読めていないときは nil のまま返す（コマンドラインの status が「読めていない」と区別するため）。
            changes: snapshot?.changeCounts,
            hasRemotePage: entries[root]?.hasRemotePage ?? false,
            // 持ち主が違うと git が何も読ませない。バッジは出せないので、メニューで理由と直し方の入口を出す。
            hasOwnershipProblem: entries[root]?.hasOwnershipProblem ?? false
        )
    }

    /// 信頼したリポジトリが変わった（設定画面「高速化」）。変わったリポジトリを、新しい扱いで読み直す。
    func setTrustedRoots(_ roots: Set<String>, changed root: String) async {
        await configGuard.setTrustedRoots(roots)
        if entries[root] != nil { await refresh(root, since: Date()) }
    }

    /// 状態を覚えているリポジトリの最上位（設定画面「高速化」の一覧に使う）。
    func knownRoots() -> [String] {
        Array(entries.keys)
    }

    func beginObserving(directory: String) async {
        guard let root = RepositoryLocator.findRoot(for: directory) else { return }
        entries[root, default: Entry()].observers += 1
        entries[root]?.idleCheck?.cancel()
        entries[root]?.idleCheck = nil
        _ = await snapshot(for: root)
    }

    /// Finder がフォルダを閉じた。どこからも開かれていなくなったら、`MonitorIdlePolicy.idleLimit` だけ待って監視を止める
    /// （すぐには止めない。フォルダを行き来するたびに読み直しが起きないように）。
    func endObserving(directory: String) {
        guard let root = RepositoryLocator.findRoot(for: directory), let count = entries[root]?.observers, count > 0 else { return }
        entries[root]?.observers = count - 1
        entries[root]?.lastAccess = Date()
        if count - 1 == 0 { scheduleIdleCheck(root, after: MonitorIdlePolicy.idleLimit) }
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
            case .loaded(let snapshot, _): return (snapshot, false)
            case .gone: return (nil, false)
            case .failed, .refusedByOwnership: return (entries[root]?.snapshot, false)
            }
        }
        guard let service else { return (entries[root]?.snapshot, false) }
        let task = Task { () -> Outcome in
            // origin の読み取りは、状態の読み取りと並べて走らせる（順に走らせると、保存からバッジの更新までが
            // git の起動 1 回ぶん遅くなる）。状態が読めなかったときは、結果を使わない。
            async let remotePage = Self.readHasRemotePage(root: root, runner: service.runner)
            do {
                let snapshot = try await service.snapshot(root: root)
                return .loaded(snapshot, hasRemotePage: await remotePage)
            } catch let error as GitError where error.kind == .notARepository {
                return .gone
            } catch {
                if SafeDirectory.detect(error) != nil {
                    Log.host.error("status refused: the folder is owned by another user (safe.directory)")
                    return .refusedByOwnership
                }
                Log.host.error("status failed: \(String(describing: error), privacy: .public)")
                return .failed
            }
        }
        entries[root, default: Entry()].loading = task
        let outcome = await task.value
        entries[root]?.loading = nil
        let old = entries[root]?.snapshot
        let hadOwnershipProblem = entries[root]?.hasOwnershipProblem ?? false
        switch outcome {
        case .loaded(let new, let hasRemotePage):
            let resumed = entries[root]?.isIdleStopped == true
            entries[root]?.isIdleStopped = false
            entries[root]?.hasOwnershipProblem = false
            entries[root]?.snapshot = new
            // 目印のファイルを見るだけなので git は起動しない。途中の操作だけが変わったときも、
            // 拡張にメニューの状況を取り直させるため「変わった」として扱う。
            let oldOperation = entries[root]?.ongoingOperation
            let newOperation = Self.menuOperation(RepositoryState.detect(root: root))
            entries[root]?.ongoingOperation = newOperation
            // リモートのページが分かるかだけが変わったときも、同じく「変わった」として扱う。
            let oldRemotePage = entries[root]?.hasRemotePage ?? false
            let newRemotePage = hasRemotePage ?? oldRemotePage
            entries[root]?.hasRemotePage = newRemotePage
            startMonitor(for: root)
            evictIfNeeded(keeping: root)
            if resumed {
                // 監視を止めていた間の変更は知らされていない。拡張が覚えているバッジとメニューの状況を取り直させる。
                DistributedNotificationCenter.default().postNotificationName(
                    IPCConfig.repositoryDidChange, object: root, userInfo: nil, deliverImmediately: true
                )
            }
            return (new, new != old || newOperation != oldOperation || newRemotePage != oldRemotePage || hadOwnershipProblem)
        case .refusedByOwnership:
            // 読めた状態は古いので捨てる。メニューの状況が変わるので、拡張に取り直させる。
            entries[root]?.snapshot = nil
            entries[root]?.ongoingOperation = nil
            entries[root]?.hasOwnershipProblem = true
            // origin も読めていない。前に読めた値でリモートの項目を出さないよう、分からない扱いに戻す。
            entries[root]?.hasRemotePage = false
            return (nil, !hadOwnershipProblem)
        case .gone:
            entries[root]?.snapshot = nil
            entries[root]?.hasOwnershipProblem = false
            // リポジトリでなくなったので、追跡ファイルの一覧も要らない。
            await trackedFileCache.invalidate(root: root)
            return (nil, old != nil)
        case .failed:
            return (old, false)
        }
    }

    /// origin の URL から Web のページの場所が分かるか。git の設定を読むだけで、通信はしない
    /// （`git remote get-url` は、リポジトリの設定に書かれたプログラムを動かさない）。読めなかったときは理由をログに残して nil。
    private static func readHasRemotePage(root: String, runner: GitRunner) async -> Bool? {
        do {
            return try await RemoteWebRepository.origin(root: root, runner: runner) != nil
        } catch {
            // リポジトリでない・持ち主が違うときは、状態の読み取りの側が理由をログに残す。ここでは重ねて書かない。
            if let gitError = error as? GitError, gitError.kind == .notARepository { return nil }
            if SafeDirectory.detect(error) != nil { return nil }
            Log.host.error("remote page lookup failed: \(String(describing: error), privacy: .public)")
            return nil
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
        // 監視を止めたリポジトリは読み直さない（どこからも見られていない。次に問い合わせられたときに読み直す）。
        guard let entry = entries[root], !entry.isIdleStopped else { return }
        entries[root]?.pendingSince = nil
        // 進行中の読み込みは変更前の内容かもしれないので、終わるのを待ってから読み直す。
        if let running = entries[root]?.loading { _ = await running.value }
        let result = await load(root)
        let milliseconds = Int(Date().timeIntervalSince(eventTime) * 1000)
        Log.host.notice("refreshed in \(milliseconds, privacy: .public) ms (changed: \(result.changed, privacy: .public))")
        guard result.changed else { return }
        if result.snapshot == nil, entries[root]?.hasOwnershipProblem != true {
            // リポジトリでなくなった。監視をやめて忘れる（持ち主の違いで断られたときは、理由を出すために覚えておく）。
            entries[root]?.monitor?.stop()
            entries[root]?.idleCheck?.cancel()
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
        // Finder で開かれずに問い合わせだけで読み込んだときも、見られないまま監視が続かないようにする。
        if entries[root]?.observers == 0 { scheduleIdleCheck(root, after: MonitorIdlePolicy.idleLimit) }
    }

    private func scheduleIdleCheck(_ root: String, after seconds: TimeInterval) {
        guard entries[root] != nil else { return }
        entries[root]?.idleCheck?.cancel()
        entries[root]?.idleCheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 1) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.idleCheckFired(root)
        }
    }

    private func idleCheckFired(_ root: String) {
        guard let entry = entries[root] else { return }
        entries[root]?.idleCheck = nil
        let decision = MonitorIdlePolicy.decide(
            observers: entry.observers, isWatching: entry.monitor != nil, isLoading: entry.loading != nil,
            lastSeen: entry.lastAccess, now: Date()
        )
        switch decision {
        case .keepWatching, .notWatching:
            return
        case .checkAgain(let seconds):
            scheduleIdleCheck(root, after: seconds)
        case .stop:
            // 監視を止め、古くなる状態も捨てる（バッジの問い合わせに古い状態を返さないため）。
            // 追跡ファイルの一覧は、索引が変わっていなければ次に読むときにそのまま使えるので残す。
            entries[root]?.monitor?.stop()
            entries[root]?.monitor = nil
            entries[root]?.debounce?.cancel()
            entries[root]?.debounce = nil
            entries[root]?.pendingSince = nil
            entries[root]?.snapshot = nil
            entries[root]?.ongoingOperation = nil
            entries[root]?.isIdleStopped = true
            Log.path("idle, monitor stopped:", root)
        }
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
            candidate.value.idleCheck?.cancel()
            let evicted = candidate.key
            entries[evicted] = nil
            // 手放したリポジトリの追跡ファイルの一覧（大きなリポジトリでは数十 MB）も捨てる。
            Task { [trackedFileCache] in await trackedFileCache.invalidate(root: evicted) }
        }
    }
}
