import AppKit
import SwiftUI
import TerrapinCore

/// 課題番号の入力欄（リポジトリに `bugtraq.message` の設定があるときだけ出す）。
/// コミットのとき、`bugtraq.message` の `%BUGID%` に当てはめてメッセージの末尾（または先頭）に足す。
struct CommitIssueField: View {
    @Bindable var model: CommitWindowModel

    var body: some View {
        HStack(spacing: 8) {
            Text(model.issueLabel)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            TextField(model.bugtraq?.number == false ? tr("課題番号") : tr("例: 12, 34"), text: $model.issueText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .help(Self.help(model.bugtraq))
                .accessibilityIdentifier("commit-issue-field")
            if let problem = model.issueInputProblem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("commit-issue-problem")
            }
            Spacer(minLength: 0)
        }
    }

    private static func help(_ config: BugtraqConfig?) -> String {
        guard let format = config?.message else { return "" }
        let place = config?.append == false ? tr("先頭") : tr("末尾")
        return tr("コミットのとき、メッセージの\(place)に「\(format)」の形で足します")
    }
}

/// 入力欄の下の 1 行: 書式の注意・コミットできない理由・「課題を開く」・カーソルの行と桁。
struct CommitMessageFooter: View {
    @Bindable var model: CommitWindowModel

    var body: some View {
        let findings = model.lintFindings
        let links = model.issueLinks
        HStack(spacing: 10) {
            // Conventional Commits の書き出し。1 行目の先頭に入れる（既に種類が付いていれば置き換える）。
            Menu("種類") {
                ForEach(ConventionalCommitType.allCases, id: \.self) { type in
                    Button("\(type.rawValue): \(type.summary)") { model.applyCommitType(type) }
                }
            }
            .controlSize(.small)
            .fixedSize()
            .help("1 行目の先頭に feat: fix: などの種類を入れます（Conventional Commits）")
            .accessibilityIdentifier("commit-type-menu")
            if let reason = model.messageBlockReason {
                Text(reason)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("commit-message-note")
            }
            if !findings.isEmpty {
                Label {
                    Text(findings.map(\.message).joined(separator: " "))
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .help(findings.map(\.message).joined(separator: "\n"))
                .accessibilityIdentifier("commit-message-lint")
            }
            if let problem = links.problem {
                Text(problem)
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(problem)
                    .accessibilityIdentifier("commit-issue-problem")
            }
            Spacer(minLength: 8)
            if !links.references.isEmpty {
                Menu("課題を開く") {
                    ForEach(links.references, id: \.id) { reference in
                        Button(tr("\(reference.id) を開く")) { model.openIssue(reference) }
                    }
                }
                .controlSize(.small)
                .fixedSize()
                .accessibilityIdentifier("commit-open-issue")
            }
            let position = model.cursorPosition
            Text(tr("\(position.line) 行・\(position.column) 桁"))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("commit-message-position")
        }
        .font(.system(size: 11))
        .frame(minHeight: 16)
    }
}

/// `bugtraq.warnifnoissue` のときの、課題番号が無いままコミットするかの確認。
enum CommitIssueConfirmation {
    /// - Returns: このままコミットするなら true。
    static func confirm() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("課題番号が入っていません")
        alert.informativeText = tr("このリポジトリの設定（bugtraq.warnifnoissue）では、コミットに課題番号を付けることになっています。このままコミットしますか？")
        alert.addButton(withTitle: tr("このままコミット"))
        alert.addButton(withTitle: tr("キャンセル"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// コミットメッセージの入力欄。カーソルの位置（行と桁の表示に使う）を知るため、NSTextView をそのまま使う。
/// 識別子 `commit-message`（UI テストが前提にしている）は中のテキスト欄に付ける。
struct CommitMessageTextView: NSViewRepresentable {
    @Binding var text: String
    /// カーソルの位置（UTF-16 単位）。
    @Binding var cursorOffset: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        if let textView = scroll.documentView as? NSTextView {
            textView.isRichText = false
            textView.allowsUndo = true
            textView.drawsBackground = false
            textView.font = NSFont.systemFont(ofSize: 13)
            textView.textContainerInset = NSSize(width: 6, height: 6)
            textView.string = text
            textView.delegate = context.coordinator
            textView.setAccessibilityIdentifier("commit-message")
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? NSTextView, textView.string != text else { return }
        // ひな形・最近のメッセージ・Amend などで外から入れ替えたとき。
        context.coordinator.isReplacing = true
        textView.string = text
        context.coordinator.isReplacing = false
        let location = textView.selectedRange().location
        // 画面の更新中に状態を書き換えないよう、次の周回で知らせる。
        DispatchQueue.main.async { context.coordinator.parent.cursorOffset = location }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CommitMessageTextView
        /// 外からの入れ替え中（そのあいだの選択の変化は、入れ替えのあとでまとめて知らせる）。
        var isReplacing = false

        init(_ parent: CommitMessageTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isReplacing, let textView = notification.object as? NSTextView else { return }
            parent.cursorOffset = textView.selectedRange().location
        }
    }
}
