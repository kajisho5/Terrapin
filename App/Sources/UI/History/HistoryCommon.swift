import AppKit
import SwiftUI
import TerrapinCore

/// 履歴を作り替える操作の画面で共通に使う文字と確認。
enum HistoryText {
    /// エラーを画面に出す文にする。`HistoryError` は日本語の説明にし、それ以外は Commit 画面と同じ扱い。
    static func describe(_ error: Error) -> String {
        if let history = error as? HistoryError {
            return HistoryDisplay.message(for: history)
        }
        return CommitWindowModel.describe(error)
    }
}

enum HistoryOngoing {
    /// 続行・中止できる途中の操作が残っているか（失敗のあとに「進行中の操作を開く」を出すため）。
    static func exists(_ operations: HistoryOperations) async -> Bool {
        guard let state = try? await operations.state() else { return false }
        return HistoryDisplay.ongoingOperation(state) != nil
    }
}

enum HistoryAlerts {
    /// 確認を出す。1 つ目のボタンが押されたら true。
    static func confirm(message: String, informative: String, confirmTitle: String, style: NSAlert.Style = .warning) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = message
        alert.informativeText = informative
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: tr("キャンセル"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// 失敗を知らせる。git の出力は選択・コピーできる欄に入れる。
    static func showError(title: String, text: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = tr("git の出力:")
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 420, height: 120)
        if let textView = scroll.documentView as? NSTextView {
            textView.string = text
            textView.isEditable = false
            textView.isSelectable = true
            textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        }
        alert.accessoryView = scroll
        alert.addButton(withTitle: tr("閉じる"))
        alert.runModal()
    }
}

/// 画面の上の見出し（操作の名前と説明）。
struct HistoryHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// git の失敗の出力を、選択・コピーできる形で見せる。
struct HistoryErrorBox: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(Theme.monospaced)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 90)
    }
}

/// 実行できない理由（入力の不足など）。
struct HistoryProblemText: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11))
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 完了の表示。
struct HistoryDoneText: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.system(size: 12))
            .foregroundStyle(.green)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 参照の名前の入力欄と、候補から選ぶメニュー。
struct RefChoiceField: View {
    @Binding var text: String
    let choices: [String]
    let placeholder: String
    /// 入力欄の識別子（画面操作のテストで使う）。
    var identifier = "ref-choice-field"
    /// 候補から選んだときに呼ばれる。
    var onChoose: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .font(Theme.monospaced)
                .accessibilityIdentifier(identifier)
            Menu("一覧から選ぶ") {
                if choices.isEmpty {
                    Text("候補がありません")
                }
                ForEach(choices, id: \.self) { name in
                    Button(name) {
                        text = name
                        onChoose()
                    }
                }
            }
            .fixedSize()
        }
    }
}

/// 複数行の入力欄（メッセージ用）。
struct HistoryTextEditor: View {
    @Binding var text: String
    let placeholder: String
    var height: CGFloat = 80

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(6)
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.separator, lineWidth: 1))
    }
}

/// 合わせる前の「競合しそうか」の 1 行（Merge・Cherry-pick・Revert・Rebase の画面）。
/// 競合しそうなときは押すと名前の一覧を開く。調べられなかったとき（nil や `.unavailable`）は何も出さない。
/// 識別子: 1 行は `<prefix>-conflict-preview`、名前の一覧は `<prefix>-conflict-preview-files`。
struct ConflictPreviewLine: View {
    let preview: MergePreview?
    /// 識別子の頭（例: "merge"）。
    let identifierPrefix: String
    /// 何コミットも順に当てる操作（Cherry-pick・Revert・Rebase）か。添える説明が変わる。
    let sequential: Bool
    @State private var showsFiles = false

    var body: some View {
        if let preview, let headline = preview.headline {
            switch preview {
            case .conflicts(let paths, _):
                conflicts(headline: headline, paths: paths)
            default:
                Label(headline, systemImage: "checkmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help(MergePreview.limitationNote(sequential: sequential))
                    .accessibilityIdentifier("\(identifierPrefix)-conflict-preview")
            }
        }
    }

    private func conflicts(headline: String, paths: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                showsFiles.toggle()
            } label: {
                Label(headline, systemImage: showsFiles ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help("押すと、競合しそうなファイルの名前を出します")
            .accessibilityIdentifier("\(identifierPrefix)-conflict-preview")
            if showsFiles {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(paths, id: \.self) { path in
                        Text(path)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    Text(MergePreview.limitationNote(sequential: sequential))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 18)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("\(identifierPrefix)-conflict-preview-files")
            }
        }
        // 相手が変わって中身が変わったら、一覧は閉じた状態から出し直す。
        .onChange(of: paths) { showsFiles = false }
    }
}

extension MergePreviewUnavailable {
    /// ログに残す短い説明（画面には出さない）。
    var logText: String {
        switch self {
        case .gitTooOld(let version, let needed): return "git \(version) is older than \(needed)"
        case .unknownGitVersion: return "unknown git version"
        case .unsupported: return "unsupported commit shape"
        case .failed(let exitCode): return "git exited with \(exitCode)"
        case .timedOut: return "timed out"
        case .cancelled: return "cancelled"
        }
    }
}

enum ConflictPreviewLog {
    /// 調べられなかった理由をログに残す（取り消しは普通のことなので残さない）。
    static func record(_ preview: MergePreview, screen: String) {
        guard case .unavailable(let reason) = preview, reason != .cancelled else { return }
        Log.host.notice("conflict preview unavailable (\(screen, privacy: .public)): \(reason.logText, privacy: .public)")
    }
}

/// 項目の小見出し。
struct HistorySectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}
