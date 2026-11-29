import Cocoa
import FinderSync
import os
import TerrapinIPC

/// Finder 拡張の本体。バッジ表示と右クリックメニューだけを受け持ち、重い処理はすべて Host に任せる。
final class FinderSync: FIFinderSync {
    private let log = Logger(subsystem: IPCConfig.logSubsystem, category: "extension")
    private let client: HostClient?
    private let cache = BadgeCache()

    /// まだ Host に問い合わせていないパス。`queue` の上でだけ触る。
    private let queue = DispatchQueue(label: "com.seventh-well.terrapin.findersync.batch")
    private var pending: [String: URL] = [:]
    private var flushScheduled = false
    private var folderRetryCount = 0

    override init() {
        client = IPCConfig.machServiceName().map { HostClient(serviceName: $0) }
        super.init()
        log.notice("extension launched")
        registerBadgeImages()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(watchedFoldersDidChange), name: IPCConfig.watchedFoldersDidChange, object: nil
        )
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
        log.debug("begin observing")
    }

    override func endObservingDirectory(at url: URL) {
        log.debug("end observing")
    }

    override func requestBadgeIdentifier(for url: URL) {
        let key = PathKey.normalize(url)
        if let badge = cache.badge(for: key) {
            FIFinderSyncController.default().setBadgeIdentifier(badge, for: url)
            return
        }
        // 手元に無いものはまとめて問い合わせる。ここでは待たない（Finder を止めないため）。
        queue.async {
            self.pending[key] = url
            guard !self.flushScheduled else { return }
            self.flushScheduled = true
            self.queue.asyncAfter(deadline: .now() + .milliseconds(50)) { self.flushPending() }
        }
    }

    private func flushPending() {
        let batch = pending
        pending = [:]
        flushScheduled = false
        guard !batch.isEmpty, let client else { return }
        let proxy = client.proxy { [log] error in
            log.error("badge request failed: \(String(describing: error), privacy: .public)")
        }
        for (key, url) in batch {
            proxy?.requestDummyBadge(for: key) { [weak self] badge in
                self?.cache.set(badge, for: key)
                DispatchQueue.main.async {
                    FIFinderSyncController.default().setBadgeIdentifier(badge, for: url)
                }
            }
        }
        log.notice("badges requested: \(batch.count, privacy: .public)")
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
