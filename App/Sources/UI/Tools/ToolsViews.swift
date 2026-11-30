import AppKit
import SwiftUI
import TerrapinCore

/// 調査・受け渡しの各画面で共通に使う文字の整形。
enum ToolsText {
    /// エラーを画面に出す文字にする。入力の誤りは日本語の文をそのまま、git の失敗は標準エラーを出す。
    static func describe(_ error: Error) -> String {
        if let input = error as? ToolsInputError { return input.message }
        return CommitWindowModel.describe(error)
    }
}

/// 調査・受け渡しの各画面で共通に使う操作。
enum ToolsActions {
    /// メールの共有画面が閉じるまで保持しておく。
    private static var activeSharing: NSSharingService?

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func reveal(_ paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// 取り消せない操作の前の確認。「続ける」が押されたら true。
    static func confirm(title: String, message: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: tr("キャンセル"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// 宛先を空のまま、ファイルを添付したメールの下書きを開く。送信はしない。開けなければ false。
    static func composeMail(attaching paths: [String]) -> Bool {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        guard let service = NSSharingService(named: .composeEmail) else { return false }
        guard service.canPerform(withItems: urls) else { return false }
        activeSharing = service
        service.perform(withItems: urls)
        return true
    }

    /// 1 つのコミットの情報を読む。見つからなければ nil。
    static func lookupCommit(root: String, runner: GitRunner, revision: String) async throws -> Commit? {
        let query = LogQuery(scope: .ref(revision), maxCount: 1)
        return try await LogService(runner: runner).commits(root: root, query: query).first
    }
}

/// 画面の上に出す見出し。
struct ToolsHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// エラーの文字。選択・コピーできる。
struct ToolsErrorBox: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(Theme.monospaced)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 96)
    }
}

/// コミット 1 件の情報（完全なハッシュ、作者、日時、メッセージ）。
struct CommitInfoCard: View {
    let commit: Commit
    let large: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(commit.subject)
                .font(.system(size: large ? 16 : 13, weight: .semibold))
                .textSelection(.enabled)
            Text(commit.hash)
                .font(Theme.monospaced)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text("\(commit.authorName) <\(commit.authorEmail)>  \(LogDisplay.fullDate(commit.authorDate))")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if !commit.body.isEmpty {
                Text(commit.body)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
