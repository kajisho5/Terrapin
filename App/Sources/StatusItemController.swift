import AppKit
import TerrapinCore
import TerrapinIPC

/// メニューバーのアイコン。最近操作したリポジトリと、そのよく使う操作を並べる。
/// 新しいバージョンが見つかっていれば、先頭にその知らせを出す（窓は出さない）。
final class StatusItemController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let updates: UpdateNotifier
    private let onShowSettings: () -> Void
    private let onAction: (ActionRequest) -> Void

    /// リポジトリごとの下位メニューに出す操作。
    private static let repositoryActions: [(MenuAction, String)] = [
        (.commit, "Commit…"),
        (.sync, "Sync…"),
        (.log, "Show Log"),
        (.status, "Check for Modifications"),
        (.branchCleanup, "Clean Up Branches…"),
        (.undoLast, "Undo Last Operation…"),
    ]

    init(updates: UpdateNotifier, onShowSettings: @escaping () -> Void, onAction: @escaping (ActionRequest) -> Void) {
        self.updates = updates
        self.onShowSettings = onShowSettings
        self.onAction = onAction
        super.init()
        setIcon()
        let menu = NSMenu()
        menu.delegate = self
        rebuild(menu)
        item.menu = menu
    }

    /// メニューバーの画像（`Assets.xcassets` のテンプレート画像。アプリアイコンと同じ甲羅の絵を黒と透明だけにしたもの。
    /// `docs/design/icons/final-s2.mjs` で作る）。
    private static let iconName = "menubar-terrapin"

    private func setIcon() {
        guard let image = NSImage(named: Self.iconName) else {
            // 画像が無いのはビルドの不備。押せる項目が消えないよう名前を出し、ログに残す。
            Log.host.error("menu bar image is missing: \(Self.iconName, privacy: .public)")
            item.button?.title = "Terrapin"
            return
        }
        // Asset の指定に加えて、ここでもテンプレートとして扱わせる（ライト・ダーク・選択中で色を変えてもらうため）。
        image.isTemplate = true
        image.accessibilityDescription = "Terrapin"
        item.button?.image = image
    }

    /// 開くたびに作り直す（最近の一覧が変わる・フォルダが消えることがあるため）。
    /// ファイルの有無を見るだけで git は起動しないので、開くのを待たせない。
    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuild(menu)
    }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        if let update = updates.available {
            let notice = menu.addItem(
                withTitle: tr("新しいバージョン \(update.version) があります"), action: #selector(openReleasePage), keyEquivalent: ""
            )
            notice.target = self
            notice.toolTip = update.pageURL.absoluteString
            notice.identifier = NSUserInterfaceItemIdentifier("status-update-available")
            let ignore = menu.addItem(withTitle: tr("このバージョンは知らせない"), action: #selector(ignoreUpdate), keyEquivalent: "")
            ignore.target = self
            ignore.identifier = NSUserInterfaceItemIdentifier("status-update-ignore")
            menu.addItem(.separator())
        }
        let recent = RecentRepositories(paths: Preferences.recentRepositories)
        let roots = recent.available { FileManager.default.fileExists(atPath: $0 + "/.git") }
        if !roots.isEmpty {
            let header = NSMenuItem(title: tr("最近のリポジトリ"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for (root, title) in zip(roots, RecentRepositories.titles(for: roots)) {
                let repository = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                repository.toolTip = root
                repository.submenu = submenu(for: root)
                menu.addItem(repository)
            }
        }
        if !recent.paths.isEmpty {
            let clear = menu.addItem(withTitle: tr("最近の項目を消去"), action: #selector(clearRecent), keyEquivalent: "")
            clear.target = self
            menu.addItem(.separator())
        }
        let settings = menu.addItem(withTitle: tr("設定…"), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: tr("Terrapin を終了"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func submenu(for root: String) -> NSMenu {
        let menu = NSMenu()
        for (action, title) in Self.repositoryActions {
            let entry = menu.addItem(withTitle: title, action: #selector(runAction(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = action.tag
            entry.representedObject = root
        }
        menu.addItem(.separator())
        let reveal = menu.addItem(withTitle: tr("Finder で表示"), action: #selector(revealInFinder(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = root
        let terminal = menu.addItem(withTitle: tr("ターミナルで開く"), action: #selector(openInTerminal(_:)), keyEquivalent: "")
        terminal.target = self
        terminal.representedObject = root
        return menu
    }

    /// ターミナル（Terminal.app）に、リポジトリのフォルダを渡して開く（そのフォルダで新しいウインドウが開く）。
    @objc private func openInTerminal(_ sender: NSMenuItem) {
        guard let root = sender.representedObject as? String else {
            Log.host.error("status menu item has no repository to open in terminal")
            return
        }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            Log.host.error("Terminal.app was not found")
            DailyAlert.notify(title: tr("ターミナルが見つかりません"), message: tr("Terminal.app を見つけられませんでした。"))
            return
        }
        let folder = URL(fileURLWithPath: root, isDirectory: true)
        NSWorkspace.shared.open([folder], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            Log.host.error("could not open repository in terminal")
            DispatchQueue.main.async {
                DailyAlert.notify(title: tr("ターミナルで開けませんでした"), message: "\(root)\n\n\(error.localizedDescription)")
            }
        }
    }

    @objc private func runAction(_ sender: NSMenuItem) {
        guard let root = sender.representedObject as? String, let action = MenuAction(tag: sender.tag) else {
            Log.host.error("status menu item has no repository or action (tag \(sender.tag, privacy: .public))")
            return
        }
        onAction(ActionRequest(name: action.rawValue, targetPath: root, selectedPaths: []))
    }

    @objc private func revealInFinder(_ sender: NSMenuItem) {
        guard let root = sender.representedObject as? String else {
            Log.host.error("status menu item has no repository to reveal")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: root)])
    }

    @objc private func clearRecent() {
        Preferences.recentRepositories = []
        Log.host.notice("recent repositories cleared")
    }

    @objc private func openReleasePage() {
        updates.openReleasePage()
    }

    @objc private func ignoreUpdate() {
        updates.ignoreAvailableVersion()
    }

    @objc private func showSettings() {
        onShowSettings()
    }
}
