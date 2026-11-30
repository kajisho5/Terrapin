import Foundation

/// コミットメッセージの後始末（git の `--cleanup` と同じ考え方）。
///
/// アプリはメッセージを `git commit -F <ファイル>` で渡す。`-F` でエディタを開かないとき、git の既定の
/// 後始末は `whitespace`（空白の整理だけ）で、`#` で始まるコメント行は**消されずにそのまま残る**。
/// 一方、ひな形（`commit.template`）のコメント行は、ターミナルの `git commit`（エディタを開く）なら
/// 既定の `strip` で消える。ひな形を入れたときにその動きへ合わせるための関数をここに置く。
public enum CommitMessageCleanup {
    /// `core.commentChar` が `auto` のとき、git が順に試す文字（git の `adjust_comment_line_char` と同じ並び）。
    static let autoCommentCandidates: [Character] = ["#", ";", "@", "!", "$", "%", "^", "&", "|", ":"]

    /// git 設定のうち、後始末に関わる値。
    public struct Settings: Equatable, Sendable {
        /// `commit.cleanup`。未設定なら nil。
        public var cleanup: String?
        /// `core.commentChar` / `core.commentString`（後から読んだほう）。未設定なら nil（git の既定は `#`）。
        public var comment: String?

        public init(cleanup: String? = nil, comment: String? = nil) {
            self.cleanup = cleanup
            self.comment = comment
        }

        /// `git config --list` の項目から読む。同じキーが複数あれば後ろのもの（git が後から読むもの）を使う。
        public init(entries: [GitConfigEntry]) {
            let cleanup = entries.last { $0.key.lowercased() == "commit.cleanup" }?.value
            let comment = entries.last {
                let key = $0.key.lowercased()
                return key == "core.commentchar" || key == "core.commentstring"
            }?.value
            self.init(cleanup: cleanup, comment: comment)
        }

        /// アプリがコメント行を消す必要があるか。
        /// `commit.cleanup` が未設定か `default` なら、`-F` での git の後始末は `whitespace` になり、
        /// コメント行が残ってしまう。利用者が `strip`・`whitespace`・`verbatim`・`scissors` を指定していれば、
        /// その指定どおりに git が扱うので、アプリは手を出さない。
        public var appStripsComments: Bool {
            guard let cleanup = cleanup?.lowercased() else { return true }
            return cleanup == "default"
        }

        /// コミットのときに消えるコメント行の印（書式チェックでコメント行を数えないため）。消えないなら nil。
        /// git 自身が消す（`commit.cleanup=strip`）か、ひな形から書き始めてアプリが消すときに印を返す。
        public func removedCommentPrefix(message: String, fromTemplate: Bool) -> String? {
            let gitStrips = cleanup?.lowercased() == "strip"
            guard gitStrips || (fromTemplate && appStripsComments) else { return nil }
            return CommitMessageCleanup.commentPrefix(configured: comment, message: message)
        }
    }

    /// コメント行の印。`configured` が nil なら `#`。`auto` なら、メッセージのどの行の先頭にも使われていない
    /// 最初の候補（git と同じ選び方）。候補がすべて使われているときは nil（git はこのときコミットを止める）。
    public static func commentPrefix(configured: String?, message: String) -> String? {
        guard let configured, !configured.isEmpty else { return "#" }
        guard configured.lowercased() == "auto" else { return configured }
        let firsts = Set(lines(of: message).compactMap(\.first))
        return autoCommentCandidates.first { !firsts.contains($0) }.map(String.init)
    }

    /// git の `whitespace` と同じ整理: 各行の末尾の空白を消し、続く空行を 1 つにまとめ、先頭と末尾の空行を消す。
    /// 中身があれば末尾に改行を 1 つ付ける。
    public static func whitespace(_ text: String) -> String {
        clean(text, commentPrefix: nil)
    }

    /// git の `strip` と同じ整理: `whitespace` に加えて、`commentPrefix` で始まる行を消す。
    public static func strip(_ text: String, commentPrefix: String) -> String {
        clean(text, commentPrefix: commentPrefix)
    }

    /// `git commit -F` に渡す前の整理。ひな形から書き始めたメッセージで、git がコメント行を残してしまう設定のときだけ、
    /// コメント行を消す。それ以外は元の文面のまま（後始末は git に任せる）。
    /// - Throws: `core.commentChar` が `auto` で、使える印が無いとき `CommitMessageCleanupError.noCommentCharacter`。
    public static func prepareForFileCommit(_ message: String, fromTemplate: Bool, settings: Settings) throws -> String {
        guard fromTemplate, settings.appStripsComments else { return message }
        guard let prefix = commentPrefix(configured: settings.comment, message: message) else {
            throw CommitMessageCleanupError.noCommentCharacter
        }
        return strip(message, commentPrefix: prefix)
    }

    private static func clean(_ text: String, commentPrefix: String?) -> String {
        var kept: [String] = []
        var pendingBlank = false
        for raw in lines(of: text) {
            if let commentPrefix, raw.hasPrefix(commentPrefix) { continue }
            let line = trimmingTrailingWhitespace(raw)
            if line.isEmpty {
                pendingBlank = !kept.isEmpty
                continue
            }
            if pendingBlank { kept.append("") }
            pendingBlank = false
            kept.append(line)
        }
        return kept.isEmpty ? "" : kept.joined(separator: "\n") + "\n"
    }

    /// 行に分ける。`\r\n` も 1 つの改行として扱う（Swift では 1 文字なので、`\n` だけでは分けられない）。
    static func lines(of text: String) -> [Substring] {
        text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
    }

    static func trimmingTrailingWhitespace(_ line: Substring) -> String {
        var result = line
        while let last = result.last, last.isWhitespace { result.removeLast() }
        return String(result)
    }
}

public enum CommitMessageCleanupError: Error, Equatable, Sendable {
    /// `core.commentChar` が `auto` なのに、コメントの印に使える文字が残っていない。
    case noCommentCharacter

    public var message: String {
        switch self {
        case .noCommentCharacter:
            return tr("core.commentChar が auto ですが、コメント行の印に使える文字がありません（すべての候補が行の先頭に使われています）。")
        }
    }
}
