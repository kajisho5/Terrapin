import Cocoa
import FinderSync
import os
import TerrapinIPC

/// Finder 拡張の本体。バッジ表示と右クリックメニューだけを受け持ち、重い処理はすべて Host に任せる。
final class FinderSync: FIFinderSync {
    private static let maxKnownItems = 20_000

    private let log = Logger(subsystem: IPCConfig.logSubsystem, category: "extension")
    private let client: HostClient?
    private let cache = BadgeCache()

    /// 以下は `queue` の上でだけ触る。
    private let queue = DispatchQueue(label: "com.seventh-well.terrapin.findersync.batch")
    /// Finder から尋ねられたことのある項目。状態が変わったときに、ここから該当分を問い合わせ直す。
    private var known: [String: URL] = [:]
    /// まだ Host に問い合わせていない項目。
    private var pending: [String: URL] = [:]
    private var flushScheduled = false

    private var folderRetryCount = 0

    override init() {
        client = IPCConfig.machServiceName().map { HostClient(serviceName: $0) }
        super.init()
        log.notice("extension launched")
        registerBadgeImages()
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(watchedFoldersDidChange), name: IPCConfig.watchedFoldersDidChange, object: nil)
        center.addObserver(self, selector: #selector(repositoryDidChange(_:)), name: IPCConfig.repositoryDidChange, object: nil)
        checkConnection()
        refreshWatchedFolders()
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    // MARK: - 準備

    private func registerBadgeImages() {
        for state in BadgeState.allCases {
            guard let name = state.imageName else { continue }
            guard let image = NSImage(named: name) else {
                log.error("badge image is missing: \(name, privacy: .public)")
                continue
            }
            FIFinderSyncController.default().setBadgeImage(image, label: state.label, forBadgeIdentifier: state.badgeIdentifier)
        }
    }

    private func checkConnection() {
        guard let client else {
            log.error("XPCMachServiceName is missing in Info.plist")
            return
        }
        let proxy = client.proxy { [log] error in
            log.error("ping failed: \(String(describing: error), privacy: .public)")
        }
        proxy?.ping { [log] reply in
            log.notice("ping -> \(reply, privacy: .public)")
        }
    }

    @objc private func watchedFoldersDidChange() {
        folderRetryCount = 0
        refreshWatchedFolders()
    }

    private func refreshWatchedFolders() {
        let proxy = client?.proxy { [weak self] error in
            self?.log.error("watched folders request failed: \(String(describing: error), privacy: .public)")
            self?.retryWatchedFolders()
        }
        proxy?.requestWatchedFolders { [weak self] paths in
            DispatchQueue.main.async {
                guard let self else { return }
                self.folderRetryCount = 0
                self.cache.removeAll()
                self.queue.async { self.known.removeAll() }
                FIFinderSyncController.default().directoryURLs = Set(paths.map { URL(fileURLWithPath: $0, isDirectory: true) })
                self.log.notice("watched folders applied: \(paths.count, privacy: .public)")
            }
        }
    }

    /// Host の起動直後などで失敗したときに、間隔を空けて数回だけやり直す。
    private func retryWatchedFolders() {
        DispatchQueue.main.async {
            guard self.folderRetryCount < 3 else { return }
            self.folderRetryCount += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.refreshWatchedFolders() }
        }
    }

    // MARK: - バッジ

    override func beginObservingDirectory(at url: URL) {
        let proxy = client?.proxy { [log] error in
            log.error("begin observing failed: \(String(describing: error), privacy: .public)")
        }
        proxy?.beginObserving(directoryPath: PathKey.normalize(url))
    }

    override func endObservingDirectory(at url: URL) {
        let proxy = client?.proxy { [log] error in
            log.error("end observing failed: \(String(describing: error), privacy: .public)")
        }
        proxy?.endObserving(directoryPath: PathKey.normalize(url))
    }

    override func requestBadgeIdentifier(for url: URL) {
        let key = PathKey.normalize(url)
        let cached = cache.badge(for: key)
        if let cached {
            FIFinderSyncController.default().setBadgeIdentifier(cached, for: url)
        }
        // 手元に無いものはまとめて問い合わせる。ここでは待たない（Finder を止めないため）。
        queue.async {
            if self.known.count >= Self.maxKnownItems { self.known.removeAll() }
            self.known[key] = url
            guard cached == nil else { return }
            self.pending[key] = url
            self.scheduleFlush(after: .milliseconds(50))
        }
    }

    /// Host から「このリポジトリの状態が変わった」と知らされた。表示中の該当項目を問い合わせ直す。
    @objc private func repositoryDidChange(_ notification: Notification) {
        guard let root = notification.object as? String else { return }
        queue.async {
            let prefix = root + "/"
            let affected = self.known.filter { $0.key == root || $0.key.hasPrefix(prefix) }
            guard !affected.isEmpty else { return }
            self.pending.merge(affected) { _, new in new }
            self.scheduleFlush(after: .milliseconds(0))
        }
    }

    private func scheduleFlush(after delay: DispatchTimeInterval) {
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + delay) { self.flushPending() }
    }

    private func flushPending() {
        let batch = pending
        pending = [:]
        flushScheduled = false
        guard !batch.isEmpty, let client else { return }
        let proxy = client.proxy { [log] error in
            log.error("badge request failed: \(String(describing: error), privacy: .public)")
        }
        proxy?.requestStatuses(paths: Array(batch.keys)) { [weak self] badges in
            guard let self else { return }
            for (key, badge) in badges { self.cache.set(badge, for: key) }
            DispatchQueue.main.async {
                for (key, badge) in badges {
                    guard let url = batch[key] else { continue }
                    FIFinderSyncController.default().setBadgeIdentifier(badge, for: url)
                }
                self.log.notice("badges applied: \(badges.count, privacy: .public)")
            }
        }
    }

    // MARK: - 右クリックメニュー

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let menu = NSMenu(title: "")
        let item = menu.addItem(withTitle: "Terrapin PoC Action", action: #selector(pocAction(_:)), keyEquivalent: "")
        item.image = BadgeState.clean.imageName.flatMap { NSImage(named: $0) }
        return menu
    }

    @objc private func pocAction(_ sender: AnyObject?) {
        let controller = FIFinderSyncController.default()
        guard let target = controller.targetedURL() else {
            log.error("menu action without a target folder")
            return
        }
        let request = ActionRequest(
            name: "poc",
            targetPath: PathKey.normalize(target),
            selectedPaths: (controller.selectedItemURLs() ?? []).map { PathKey.normalize($0) }
        )
        log.notice("menu action: \(request.name, privacy: .public)")
        let proxy = client?.proxy { [weak self] error in
            self?.log.error("action failed over XPC: \(String(describing: error), privacy: .public)")
            self?.openHostByURL(request)
        }
        guard let proxy else {
            openHostByURL(request)
            return
        }
        proxy.triggerAction(name: request.name, targetPath: request.targetPath, selectedPaths: request.selectedPaths)
    }

    /// Host と通信できなかったときの保険。URL で Host を起こして用件を渡す。
    private func openHostByURL(_ request: ActionRequest) {
        guard let url = request.url else { return }
        DispatchQueue.main.async {
            let opened = NSWorkspace.shared.open(url)
            self.log.notice("fallback URL opened: \(opened, privacy: .public)")
        }
    }
}
