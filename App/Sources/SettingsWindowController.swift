import AppKit
import SwiftUI

final class SettingsWindowController: NSObject {
    private let model: SettingsModel
    private var window: NSWindow?
    private var observer: NSObjectProtocol?

    init(model: SettingsModel) {
        self.model = model
        super.init()
    }

    func show() {
        model.refresh()
        if window == nil {
            // 項目が増えて縦に長いので、小さい画面では中をスクロールできるようにする。
            let content = ScrollView { SettingsView(model: model) }
            let new = NSWindow(contentViewController: NSHostingController(rootView: content))
            new.setContentSize(DialogWindowManager.fitted(NSSize(width: 520, height: 720), minimum: nil))
            new.title = "Terrapin 設定"
            new.styleMask = [.titled, .closable, .miniaturizable]
            new.isReleasedWhenClosed = false
            new.center()
            window = new
            // システム設定から戻ってきたときに、拡張の有効・無効を読み直す。
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                self?.model.refresh()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
