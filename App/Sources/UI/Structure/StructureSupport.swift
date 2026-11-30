import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// サブモジュール・ワークツリー・Git LFS の画面で共通に使うもの。
enum StructureText {
    /// エラーを画面に出す文字列にする。git の出力はそのまま見せる。
    static func describe(_ error: Error) -> String {
        if let structure = error as? StructureError {
            switch structure {
            case .submoduleNameUnknown(let path):
                return tr("「\(path)」の名前が .gitmodules に見つからないため、.git/modules の後始末ができません。")
            case .unsafeModulesPath(let path):
                return tr("安全と確かめられない場所のため、削除しませんでした: \(path)")
            case .unsupportedPath(let path):
                return tr("このパスは扱えません: \(path)")
            case .unexpectedOutput(let text):
                return tr("git の出力を読み取れませんでした: \(text)")
            }
        }
        if let parse = error as? LFSParseError {
            return tr("git lfs の出力を読み取れませんでした: \(parse.reason)")
        }
        return DailyErrorText.describe(error)
    }

    /// 短いハッシュ。無いときは「—」。
    static func shortHash(_ hash: String?) -> String {
        guard let hash, !hash.isEmpty else { return "—" }
        return RefNames.shortHash(hash)
    }

    /// バイト数を「1.2 MB」のような表記にする。
    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// 確認・入力の小さな窓（`RefPrompts` で足りないもの）。メインスレッドから呼ぶこと。
enum StructurePrompts {
    /// チェックボックスつきの確認。
    /// - Returns: 実行してよいか（`confirmed`）と、チェックボックスの状態（`checked`）。
    static func confirm(
        title: String, message: String, actionTitle: String, checkboxTitle: String, checkboxInitial: Bool
    ) -> (confirmed: Bool, checked: Bool) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: actionTitle)
        alert.addButton(withTitle: tr("キャンセル"))
        let checkbox = NSButton(checkboxWithTitle: checkboxTitle, target: nil, action: nil)
        checkbox.state = checkboxInitial ? .on : .off
        alert.accessoryView = checkbox
        let confirmed = alert.runModal() == .alertFirstButtonReturn
        return (confirmed, checkbox.state == .on)
    }

    /// 失敗したときの git の出力を見せて、強制して実行し直すかを聞く。
    /// - Returns: 強制して実行するなら true。
    static func askForce(title: String, output: String, explanation: String, actionTitle: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = explanation + "\n\n" + output
        alert.addButton(withTitle: actionTitle)
        alert.addButton(withTitle: tr("キャンセル"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Finder でその場所を見せる。
    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// 行に付ける小さな印（「メイン」「ロック中」など）。
struct StructureMark: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.15)))
    }
}

/// 時間のかかる操作の実行中に出す表示。
struct StructureRunningLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

/// 一覧の上の列見出し。
struct StructureColumnTitle: View {
    let text: String
    var width: CGFloat?

    var body: some View {
        if let width {
            Text(text).frame(width: width, alignment: .leading)
        } else {
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 操作のあとの案内（コミットが必要なことなど）とエラーをまとめて出す帯。
struct StructureMessageBar: View {
    let errorText: String?
    let hint: String?

    var body: some View {
        if errorText != nil || hint != nil {
            VStack(spacing: 0) {
                Divider()
                if let errorText {
                    RefErrorBox(text: errorText, hint: hint)
                } else if let hint {
                    Label(hint, systemImage: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("structure-hint")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
            }
        }
    }
}
