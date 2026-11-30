import AppKit
import SwiftUI
import TerrapinCore

/// 日常操作の画面で共通に使う確認・通知のダイアログ。メインスレッドから呼ぶこと。
enum DailyAlert {
    /// 実行してよいかの確認。実行を選んだら true。
    static func confirm(title: String, message: String, actionTitle: String, isDestructive: Bool = true) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = isDestructive ? .warning : .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: actionTitle)
        alert.addButton(withTitle: tr("キャンセル"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// 知らせるだけのダイアログ。
    static func notify(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// 失敗したことを、git の出力つきで知らせる。
    static func showError(title: String, error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = DailyErrorText.describe(error)
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

/// エラーを画面に出す文字列にする。
enum DailyErrorText {
    static func describe(_ error: Error) -> String {
        if let input = error as? ToolsInputError { return input.message }
        if let safe = error as? SafeDirectoryError {
            switch safe {
            case .notASingleDirectory(let value):
                return tr("safe.directory に足せるのは、1 つのフォルダの絶対パスだけです: \(value)")
            case .unconfirmedPath(let path):
                return tr("git が案内したフォルダを確かめ直せなかったため、何も足していません: \(path)")
            }
        }
        if let operation = error as? RepositoryOperationError { return describe(operation) }
        if error is CancellationError { return tr("中止しました。") }
        return CommitWindowModel.describe(error)
    }

    private static func describe(_ error: RepositoryOperationError) -> String {
        switch error {
        case .noPathsSelected:
            return tr("対象のファイルが選ばれていません。")
        case .invalidArgument(let value):
            return tr("使えない指定です: \(value)")
        case .untrackedPathsCannotBeReverted(let paths):
            return tr("未追跡のファイルは取り消せません: ") + paths.joined(separator: ", ")
        case .alreadyInsideRepository(let path):
            return tr("すでに Git リポジトリの中です: \(path)")
        case .detachedHead:
            return tr("ブランチの上にいないため、この操作はできません。")
        case .remoteNotDetermined(let names):
            return tr("送り先のリモートを決められません: ") + names.joined(separator: ", ")
        case .untrackedPathsNeedIncludeUntracked(let paths):
            return tr("選んだものの中に、未追跡のファイルしか無いものがあります: ") + paths.joined(separator: ", ")
                + tr("\n退避するには「未追跡ファイルも含める」を選んでください。")
        }
    }
}

enum DailyFormat {
    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

/// 画面の上に出す題名と説明。
struct DailyHeader: View {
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

/// 選択・コピーできるエラー文。
struct DailyErrorBox: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(Theme.monospaced)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 120)
    }
}

/// 画面の下のボタン置き場。右寄せ。
struct DailyFooterBar<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 10) {
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .background(Theme.panel)
    }
}

/// 1 つのファイルの表示用の名前（フォルダ部分と名前に分ける）。
struct DailyPathText: View {
    let path: String
    var isDirectory = false

    var body: some View {
        (Text(directory).foregroundColor(.secondary) + Text(name + (isDirectory ? "/" : "")))
            .font(Theme.monospaced)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(path)
    }

    private var directory: String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[...slash])
    }

    private var name: String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }
}

/// git の出力を届いた順に見せる。新しい行が届くと一番下まで送る。
struct DailyLogView: View {
    struct Line: Identifiable, Equatable {
        let id: Int
        var text: String
    }

    let lines: [Line]
    let placeholder: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if lines.isEmpty {
                        Text(placeholder)
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(lines) { line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .textSelection(.enabled)
                            .id(line.id)
                    }
                }
                .font(Theme.monospaced)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .onChange(of: lines.count) {
                if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}
