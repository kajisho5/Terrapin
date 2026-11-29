import AppKit
import SwiftUI

/// 操作ごとの画面を開く。同じリポジトリの同じ画面は 1 つだけにし、別のリポジトリの画面は同時に開ける。
final class DialogWindowManager: NSObject, NSWindowDelegate {
    private var windows: [String: NSWindow] = [:]

    /// - Parameters:
    ///   - key: 画面を見分ける名前（例: "commit:/Users/sample/Dev/sample-shop"）。同じ名前の画面が開いていれば前面に出すだけ。
    ///   - content: 画面の中身。引数の close を呼ぶと画面を閉じる。
    func show<Content: View>(
        key: String, title: String, size: NSSize, minSize: NSSize? = nil,
        @ViewBuilder content: (_ close: @escaping () -> Void) -> Content
    ) {
        if let existing = windows[key] {
            bringToFront(existing)
            return
        }
        let window = EscapeClosableWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        let close: () -> Void = { [weak window] in window?.performClose(nil) }
        window.contentViewController = NSHostingController(rootView: content(close))
        window.setContentSize(size)
        if let minSize { window.contentMinSize = minSize }
        window.title = title
        window.identifier = NSUserInterfaceItemIdentifier(key)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        windows[key] = window
        bringToFront(window)
    }

    func close(key: String) {
        windows[key]?.performClose(nil)
    }

    private func bringToFront(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let key = window.identifier?.rawValue else { return }
        windows[key] = nil
    }
}

/// Esc で閉じられるウィンドウ。
private final class EscapeClosableWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}
