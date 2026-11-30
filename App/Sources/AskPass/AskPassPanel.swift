import AppKit
import TerrapinCore

/// askpass の質問に答えてもらう小さな窓（NSAlert）。
/// 入力された答えは呼び出し元へ返すだけで、ログ・ファイル・環境変数には残さない。
enum AskPassPanel {
    /// 窓を出して答えを待つ（メインスレッドで呼ぶ）。
    /// - Returns: askpass が標準出力に書く答え。キャンセルなら nil。
    static func run(_ dialog: AskPassDialog) -> String? {
        let alert = NSAlert()
        alert.messageText = dialog.title
        alert.alertStyle = dialog.style == .confirmation ? .warning : .informational

        var informative = dialog.message
        if let hint = dialog.helperHint { informative += "\n\n" + hint }
        alert.informativeText = informative

        alert.addButton(withTitle: dialog.okTitle)
        if dialog.style != .notice {
            alert.addButton(withTitle: dialog.cancelTitle)
        }

        let field: NSTextField?
        switch dialog.style {
        case .secureField:
            field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        case .textField:
            field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        case .confirmation, .notice:
            field = nil
        }
        if let field {
            field.setAccessibilityIdentifier("askpass-field")
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
        } else if let fingerprint = dialog.fingerprint {
            let label = NSTextField(labelWithString: tr("指紋: \(fingerprint)"))
            label.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            label.isSelectable = true
            label.sizeToFit()
            alert.accessoryView = label
        }

        // 常駐側はメニューバーだけのアプリなので、前面に出さないと窓が他のアプリの後ろに隠れる。
        NSApp.activate(ignoringOtherApps: true)
        let accepted = alert.runModal() == .alertFirstButtonReturn
        let text = field?.stringValue ?? ""
        // 窓を閉じたあとも部品に答えが残らないようにする。
        field?.stringValue = ""
        return dialog.answer(accepted: accepted, text: text)
    }
}

/// 常駐側で、届いた質問を 1 つずつ順に出す（同時に複数の操作が認証を求めても、窓が重ならないようにする）。
final class AskPassPresenter {
    private struct Pending {
        let dialog: AskPassDialog
        let completion: (String?) -> Void
    }

    private var queue: [Pending] = []
    private var isPresenting = false

    /// メインスレッドで呼ぶ。`completion` もメインスレッドで呼ばれる。
    func ask(_ dialog: AskPassDialog, completion: @escaping (String?) -> Void) {
        queue.append(Pending(dialog: dialog, completion: completion))
        presentNextIfIdle()
    }

    private func presentNextIfIdle() {
        guard !isPresenting, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        isPresenting = true
        let answer = AskPassPanel.run(next.dialog)
        isPresenting = false
        next.completion(answer)
        // 窓を出している間に届いた質問は、今の窓を閉じてから出す。
        DispatchQueue.main.async { [weak self] in self?.presentNextIfIdle() }
    }
}
