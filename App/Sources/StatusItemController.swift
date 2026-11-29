import AppKit
import TerrapinCore
import TerrapinIPC

/// メニューバーのアイコン。最近操作したリポジトリと、そのよく使う操作を並べる。
final class StatusItemController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let onShowSettings: () -> Void
    private let onAction: (ActionRequest) -> Void

    /// リポジトリごとの下位メニューに出す操作。
    private static let repositoryActions: [(MenuAction, String)] = [
        (.commit, "Commit…"),
        (.sync, "Sync…"),
        (.log, "Show Log"),
        (.status, "Check for Modifications"),
    ]

    init(onShowSettings: @escaping () -> Void, onAction: @escaping (ActionRequest) -> Void) {
        self.onShowSettings = onShowSettings
        self.onAction = onAction
        super.init()
        item.button?.image = NSImage(systemSymbolName: "tortoise.fill", accessibilityDescription: "Terrapin")
        let menu = NSMenu()
        menu.delegate = self
        rebuild(menu)
        item.menu = menu
    }

    /// 開くたびに作り直す（最近の一覧が変わる・フォルダが消えることがあるため）。
    /// ファイルの有無を見るだけで git は起動しないので、開くのを待たせない。
    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuild(menu)
    }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        let recent = RecentRepositories(paths: Preferences.recentRepositories)
        let roots = recent.available { FileManager.default.fileExists(atPath: $0 + "/.git") }
        if !roots.isEmpty {
            let header = NSMenuItem(title: "最近のリポジトリ", action: nil, keyEquivalent: "")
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
            let clear = menu.addItem(withTitle: "最近の項目を消去", action: #selector(clearRecent), keyEquivalent: "")
            clear.target = self
            menu.addItem(.separator())
        }
        let settings = menu.addItem(withTitle: "設定…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Terrapin を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
        let reveal = menu.addItem(withTitle: "Finder で表示", action: #selector(revealInFinder(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = root
        return menu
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

    @objc private func showSettings() {
        onShowSettings()
    }
}
