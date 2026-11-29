import AppKit

/// メニューバーのアイコン。
final class StatusItemController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let onShowSettings: () -> Void

    init(onShowSettings: @escaping () -> Void) {
        self.onShowSettings = onShowSettings
        super.init()
        item.button?.image = NSImage(systemSymbolName: "tortoise.fill", accessibilityDescription: "Terrapin")
        let menu = NSMenu()
        let settings = menu.addItem(withTitle: "設定…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Terrapin を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
    }

    @objc private func showSettings() {
        onShowSettings()
    }
}
