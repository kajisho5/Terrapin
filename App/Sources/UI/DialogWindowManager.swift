import AppKit
import SwiftUI

/// 操作ごとの画面を開く。同じリポジトリの同じ画面は 1 つだけにし、別のリポジトリの画面は同時に開ける。
final class DialogWindowManager: NSObject, NSWindowDelegate {
    private var windows: [String: NSWindow] = [:]
    /// 画面ごとの、中身の最小の大きさ。`windowWillResize` で縮みすぎを止めるのに使う。
    private var minimumContentSizes: [String: NSSize] = [:]
    /// 画面ごとの、閉じたときに呼ぶ処理（`show` の onClosed）。
    private var closeHandlers: [String: () -> Void] = [:]

    /// - Parameters:
    ///   - key: 画面を見分ける名前（例: "commit:/Users/sample/Dev/sample-shop"）。同じ名前の画面が開いていれば前面に出すだけ。
    ///   - onClosed: 画面が閉じたときに 1 回だけ呼ぶ（閉じるボタン・Esc・中身からの close のどれでも）。
    ///     同じ名前の画面がもう開いていれば、その画面が閉じたときに呼ぶ（前に渡したものと置き換える）。
    ///   - content: 画面の中身。引数の close を呼ぶと画面を閉じる。
    func show<Content: View>(
        key: String, title: String, size: NSSize, minSize: NSSize? = nil, onClosed: (() -> Void)? = nil,
        @ViewBuilder content: (_ close: @escaping () -> Void) -> Content
    ) {
        if let onClosed { closeHandlers[key] = onClosed }
        if let existing = windows[key] {
            bringToFront(existing)
            return
        }
        let size = Self.fitted(size, minimum: minSize)
        let window = EscapeClosableWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        let close: () -> Void = { [weak window] in window?.performClose(nil) }
        let hosting = NSHostingController(rootView: content(close))
        // 既定では中身の大きさに合わせてウィンドウが勝手に伸び縮みし、画面からはみ出すことがある。
        // 大きさはこちらで決めたもの（と利用者の操作）だけに従わせる。
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(size)
        if let minSize {
            window.contentMinSize = minSize
            // contentMinSize だけでは、窓の縁を引いたときに最小の大きさより縮むことがあった
            // （画面一覧の確認で、履歴の窓が幅 87 まで縮んだ。NSHostingController が窓の最小の大きさを
            // 書き換えている疑いがあるが、原因は確かめられていない）。縁を引く操作そのものでも止める。
            minimumContentSizes[key] = minSize
        }
        window.title = title
        window.identifier = NSUserInterfaceItemIdentifier(key)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        windows[key] = window
        bringToFront(window)
    }

    /// 画面（メニューバーと Dock を除いた範囲）からはみ出さない大きさにする。
    /// 小さい画面では、決めておいた大きさより縮める（ただし最小の大きさは下回らない）。
    static func fitted(_ size: NSSize, minimum: NSSize?) -> NSSize {
        guard let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size else { return size }
        // タイトルバーの分と、画面の端に少し余白を残す分。
        let margin: CGFloat = 48
        var width = min(size.width, visible.width - margin)
        var height = min(size.height, visible.height - margin)
        if let minimum {
            width = max(width, min(minimum.width, visible.width))
            height = max(height, min(minimum.height, visible.height))
        }
        return NSSize(width: width, height: height)
    }

    /// 開いている画面のタイトルを変える。開いていなければ何もしない。
    func setTitle(key: String, title: String) {
        windows[key]?.title = title
    }

    func close(key: String) {
        windows[key]?.performClose(nil)
    }

    /// その画面が開いていて、いちばん手前にあるか（アプリが前面で、その窓がキーウィンドウ）。閉じたあとは false。
    func isFrontmost(key: String) -> Bool {
        guard let window = windows[key] else { return false }
        return NSApp.isActive && window.isKeyWindow
    }

    /// 開いている画面を前面に出す。もう閉じていれば、アプリを前面に出すだけ。
    /// - Returns: 画面が開いていたか。
    @discardableResult
    func bringToFront(key: String) -> Bool {
        guard let window = windows[key] else {
            NSApp.activate(ignoringOtherApps: true)
            return false
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        bringToFront(window)
        return true
    }

    private func bringToFront(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard let key = sender.identifier?.rawValue, let minimum = minimumContentSizes[key] else { return frameSize }
        // 小さい画面では、最小の大きさが画面より大きいことがある。そのときは画面に収まるほうを優先する（`fitted` と同じ考え方）。
        let visible = (sender.screen ?? NSScreen.main)?.visibleFrame.size
        let content = NSSize(
            width: min(minimum.width, visible?.width ?? minimum.width),
            height: min(minimum.height, visible?.height ?? minimum.height)
        )
        let floor = sender.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
        return NSSize(width: max(frameSize.width, floor.width), height: max(frameSize.height, floor.height))
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let key = window.identifier?.rawValue else { return }
        windows[key] = nil
        minimumContentSizes[key] = nil
        closeHandlers.removeValue(forKey: key)?()
    }
}

/// Esc で閉じられるウィンドウ。
private final class EscapeClosableWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}
