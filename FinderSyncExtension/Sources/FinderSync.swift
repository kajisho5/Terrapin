import Cocoa
import FinderSync
import os
import TerrapinIPC

/// Finder 拡張の本体。バッジ表示・ショートカットメニュー・ツールバー項目だけを受け持ち、重い処理はすべて Host に任せる。
final class FinderSync: FIFinderSync {
    private static let maxKnownItems = 20_000
    /// ツールバー項目の画像（`Assets.xcassets` のテンプレート画像。メニューバーと同じ甲羅の絵。`docs/design/icons/final-s2.mjs` で作る）。
    private static let toolbarImageName = "toolbar-terrapin"

    private let log = Logger(subsystem: IPCConfig.logSubsystem, category: "extension")
    private let client: HostClient?
    private let cache = BadgeCache()
    private let contexts = MenuContextCache()

    /// 以下は `queue` の上でだけ触る。
    private let queue = DispatchQueue(label: "com.seventh-well.terrapin.findersync.batch")
    /// Finder から尋ねられたことのある項目。状態が変わったときに、ここから該当分を問い合わせ直す。
    private var known: [String: URL] = [:]
    /// まだ Host に問い合わせていない項目。
    private var pending: [String: URL] = [:]
    private var flushScheduled = false
    /// Host が落ちたあとに、見ているフォルダを伝え直す間隔の決まり。
    private var reconnect = HostReconnectPolicy()

    private var folderRetryCount = 0

    /// ツールバー項目の画像。Finder が何度も尋ねてくるので一度だけ読む。
    private lazy var toolbarImage: NSImage = {
        guard let image = NSImage(named: Self.toolbarImageName) else {
            self.log.error("toolbar image is missing: \(Self.toolbarImageName, privacy: .public)")
            return NSImage(size: NSSize(width: 16, height: 16))
        }
        // Asset の指定に加えて、ここでもテンプレートとして扱わせる（ライト・ダークで色を変えてもらうため）。
        image.isTemplate = true
        return image
    }()

    override init() {
        client = IPCConfig.machServiceName().map { HostClient(serviceName: $0) }
        super.init()
        log.notice("extension launched")
        registerBadgeImages()
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(watchedFoldersDidChange), name: IPCConfig.watchedFoldersDidChange, object: nil)
        center.addObserver(self, selector: #selector(repositoryDidChange(_:)), name: IPCConfig.repositoryDidChange, object: nil)
        center.addObserver(self, selector: #selector(hostWillQuit), name: IPCConfig.hostWillQuit, object: nil)
        client?.setInterruptionHandler { [weak self] in self?.hostInterrupted() }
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

    // MARK: - Host が落ちたとき

    /// 使っていた接続の Host が終わった。起動し直した Host は何も覚えていないので、少し待ってから伝え直す。
    private func hostInterrupted() {
        queue.async {
            guard let delay = self.reconnect.interrupted(at: Date()) else {
                self.log.notice("host quit by the user; not resyncing")
                return
            }
            self.log.notice("host connection interrupted; resyncing in \(Int(delay), privacy: .public) s")
            self.queue.asyncAfter(deadline: .now() + delay) { self.resyncWithHost() }
        }
    }

    @objc private func hostWillQuit() {
        queue.async { self.reconnect.hostWillQuit(at: Date()) }
    }

    /// `queue` の上で呼ぶ。開いているフォルダの監視を頼み直し、その中で表示中の項目のバッジを問い合わせ直す。
    /// 何も開いていなければ何も送らない（送ると launchd が Host を起動するので、要るときまで待つ）。
    private func resyncWithHost() {
        guard reconnect.shouldResync(at: Date()) else {
            log.notice("host quit by the user; resync cancelled")
            return
        }
        let directories = contexts.allObservedDirectories()
        let items = HostResync.itemsToRequery(known: Array(known.keys), observedDirectories: directories)
        log.notice("resync with host: \(directories.count, privacy: .public) folders, \(items.count, privacy: .public) items")
        guard !directories.isEmpty, let client else { return }
        let proxy = client.proxy { [log] error in
            log.error("resync failed: \(String(describing: error), privacy: .public)")
        }
        for directory in directories {
            proxy?.beginObserving(directoryPath: directory)
            refreshMenuContext(for: directory)
        }
        for item in items { pending[item] = known[item] }
        scheduleFlush(after: .milliseconds(0))
    }

    // MARK: - バッジ

    override func beginObservingDirectory(at url: URL) {
        let proxy = client?.proxy { [log] error in
            log.error("begin observing failed: \(String(describing: error), privacy: .public)")
        }
        let key = PathKey.normalize(url)
        proxy?.beginObserving(directoryPath: key)
        contexts.observe(key)
        refreshMenuContext(for: key)
    }

    override func endObservingDirectory(at url: URL) {
        let proxy = client?.proxy { [log] error in
            log.error("end observing failed: \(String(describing: error), privacy: .public)")
        }
        let key = PathKey.normalize(url)
        proxy?.endObserving(directoryPath: key)
        contexts.forget(key)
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
        // ブランチ名や変更の有無が変わったかもしれないので、開いているフォルダの状況も取り直す。
        for directory in contexts.observedDirectories(under: root) { refreshMenuContext(for: directory) }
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

    // MARK: - ツールバー項目

    override var toolbarItemName: String { MenuModel.toolbarItemName }

    override var toolbarItemToolTip: String { MenuModel.toolbarToolTip }

    override var toolbarItemImage: NSImage { toolbarImage }

    // MARK: - ショートカットメニュー

    private func refreshMenuContext(for directory: String) {
        let proxy = client?.proxy { [log] error in
            log.error("menu context request failed: \(String(describing: error), privacy: .public)")
        }
        proxy?.queryMenuContext(directoryPath: directory) { [weak self] data in
            guard let self else { return }
            do {
                let context = try JSONDecoder().decode(MenuContext.self, from: data)
                self.contexts.set(context, for: directory)
                self.log.notice("menu context: inside=\(context.isInsideRepository, privacy: .public) branch=\(context.branch ?? "-", privacy: .public) changes=\(context.hasChanges, privacy: .public)")
                // 上の行は疎通確認が文字列で探しているので変えない。上流との差は別の行に出す。
                self.log.notice("menu context upstream: \(MenuModel.upstreamText(ahead: context.ahead, behind: context.behind) ?? "none", privacy: .public)")
            } catch {
                self.log.error("menu context decoding failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let controller = FIFinderSyncController.default()
        var context: MenuContext?
        if let target = controller.targetedURL() {
            let key = PathKey.normalize(target)
            context = contexts.context(for: key)
            // 覚えていない場所（サイドバーなど）は取りに行く。今回のメニューには間に合わないが、次回から出る。
            if context == nil { refreshMenuContext(for: key) }
        }
        if menuKind == .toolbarItemMenu {
            // 監視フォルダの外では対象が無い（targetedURL が nil）。そのときと、状況がまだ届いていないときは設定だけ。
            log.notice("toolbar menu: context=\(context != nil, privacy: .public) inside=\(context?.isInsideRepository ?? false, privacy: .public)")
            let menu = NSMenu(title: "")
            append(MenuModel.toolbarEntries(context: context), to: menu)
            return menu
        }
        var selection: [BadgeState] = []
        // 項目を選ばずに開いたときの、開いているフォルダ自身のバッジ（リモートのページの項目を出すかに使う）。
        var folder: BadgeState?
        if menuKind == .contextualMenuForItems {
            selection = (controller.selectedItemURLs() ?? []).map { url in
                cache.badge(for: PathKey.normalize(url)).flatMap(BadgeState.init(rawValue:)) ?? .none
            }
        } else if let target = controller.targetedURL() {
            folder = cache.badge(for: PathKey.normalize(target)).flatMap(BadgeState.init(rawValue:))
        }
        let menu = NSMenu(title: "")
        append(MenuModel.entries(context: context, selection: selection, folder: folder), to: menu)
        return menu
    }

    private func append(_ entries: [MenuEntry], to menu: NSMenu) {
        for entry in entries {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case .action(let action, let title):
                let item = menu.addItem(withTitle: title, action: #selector(menuAction(_:)), keyEquivalent: "")
                item.tag = action.tag
            case .submenu(let title, let children):
                let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                item.image = BadgeState.clean.imageName.flatMap { NSImage(named: $0) }
                let submenu = NSMenu(title: title)
                append(children, to: submenu)
                item.submenu = submenu
            case .info(let title):
                // 押せない行。action を付けず、無効にしておく。
                let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                item.isEnabled = false
            }
        }
    }

    @objc private func menuAction(_ sender: AnyObject?) {
        guard let item = sender as? NSMenuItem, let action = MenuAction(tag: item.tag) else {
            log.error("menu action with an unknown tag")
            return
        }
        let controller = FIFinderSyncController.default()
        let targetPath: String
        if let target = controller.targetedURL() {
            targetPath = PathKey.normalize(target)
        } else if action == .settings {
            // ツールバーから監視フォルダの外で押されたときは対象が無い。設定画面は対象を使わないので空のまま送る。
            targetPath = ""
        } else {
            log.error("menu action without a target folder")
            return
        }
        let request = ActionRequest(
            name: action.rawValue,
            targetPath: targetPath,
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
