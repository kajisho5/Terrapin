import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// ブランチ・タグ・リモートの画面で共通に使う、確認と入力の小さな窓。
enum RefPrompts {
    /// 取り消せない操作の前の確認。
    /// - Returns: 実行してよければ true。
    static func confirm(title: String, message: String, actionTitle: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: actionTitle)
        alert.addButton(withTitle: tr("キャンセル"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// 1 行の文字を入力してもらう。
    /// - Returns: 入力された文字（前後の空白は除く）。キャンセルなら nil。
    static func askText(title: String, message: String, initial: String, actionTitle: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: actionTitle)
        alert.addButton(withTitle: tr("キャンセル"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespaces)
    }

    /// 候補の中から 1 つ選んでもらう。
    /// - Returns: 選ばれた候補。キャンセルなら nil。
    static func choose(title: String, message: String, options: [String], initial: String?, actionTitle: String) -> String? {
        guard !options.isEmpty else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: actionTitle)
        alert.addButton(withTitle: tr("キャンセル"))
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26), pullsDown: false)
        popup.addItems(withTitles: options)
        if let initial, options.contains(initial) { popup.selectItem(withTitle: initial) }
        alert.accessoryView = popup
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return popup.titleOfSelectedItem
    }
}

/// 未コミットの変更（未追跡を含む）があるか。切り替えに失敗したときの案内を出すかどうかに使う。
/// 調べられなかったときは false（案内を出さないだけで、git の出力はそのまま見せる）。
func refsRepositoryHasLocalChanges(root: String, runner: GitRunner) async -> Bool {
    do {
        let status = try await runner.run(StatusService.statusArguments, in: root, readOnly: true)
        let report = try StatusParser.parse(status.stdout)
        return report.entries.contains { $0.state != .ignored }
    } catch {
        return false
    }
}

/// 画面の上に置く見出し（Pull などの進行画面と同じ形）。
struct RefDialogHeader: View {
    let title: String
    let explanation: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
            Text(explanation)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// git の出力などのエラーを、選択・コピーできる形で見せる。
struct RefErrorBox: View {
    let text: String
    var hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let hint {
                Label(hint, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
            ScrollView {
                Text(text)
                    .font(Theme.monospaced)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("error-text")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 90)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

/// 入力欄の下に出す、だめな理由。
struct RefValidationText: View {
    let text: String?

    var body: some View {
        Text(text ?? " ")
            .font(.system(size: 11))
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
