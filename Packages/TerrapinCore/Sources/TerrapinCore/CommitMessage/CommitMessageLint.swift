import Foundation

/// コミットメッセージの書式の確かめ（件名の長さと、件名の次の空行）。コミットを止めるためのものではなく、注意を出すだけ。
public enum CommitMessageLint {
    /// 件名（1 行目）の長さの目安の既定値。
    public static let defaultSubjectLimit = 72

    public enum Finding: Equatable, Sendable {
        /// 件名が長すぎる。`line` は入力欄での行番号（1 から）、`length` は文字数。
        case subjectTooLong(line: Int, length: Int, limit: Int)
        /// 件名の次の行が空行でない。`line` はその行の入力欄での行番号（1 から）。
        case missingBlankLine(line: Int)

        /// 画面に出す文。
        public var message: String {
            switch self {
            case .subjectTooLong(let line, let length, let limit):
                return tr("\(line) 行目（件名）が \(length) 文字です。\(limit) 文字までが目安です。")
            case .missingBlankLine(let line):
                return tr("\(line) 行目は空行にすると、件名と本文が分かれます。")
            }
        }
    }

    /// 書式を確かめる。
    /// - Parameters:
    ///   - commentPrefix: コミットのときに消えるコメント行の印。消えない（git がそのまま残す）なら nil。
    ///     コメント行は数えないが、行番号は入力欄のまま数える。
    /// - Returns: 見つかった注意（件名の長さ、空行の順）。メッセージが空なら空。
    /// git と同じく、先頭の空行は飛ばし、行末の空白は数えない。文字数は見た目の 1 文字（Character）ごとに 1。
    public static func check(_ message: String, subjectLimit: Int = defaultSubjectLimit, commentPrefix: String? = nil) -> [Finding] {
        let lines = CommitMessageCleanup.lines(of: message)
        var meaningful: [(number: Int, text: String)] = []
        for (index, raw) in lines.enumerated() {
            if let commentPrefix, raw.hasPrefix(commentPrefix) { continue }
            let text = CommitMessageCleanup.trimmingTrailingWhitespace(raw)
            if meaningful.isEmpty && text.isEmpty { continue }   // 先頭の空行
            meaningful.append((index + 1, text))
            if meaningful.count == 2 { break }
        }
        guard let subject = meaningful.first else { return [] }
        var findings: [Finding] = []
        if subject.text.count > subjectLimit {
            findings.append(.subjectTooLong(line: subject.number, length: subject.text.count, limit: subjectLimit))
        }
        if meaningful.count > 1, !meaningful[1].text.isEmpty {
            findings.append(.missingBlankLine(line: meaningful[1].number))
        }
        return findings
    }

    /// 入力欄での位置（1 から数える行と桁）。`utf16Offset` は AppKit の選択位置（UTF-16 単位）。
    /// 桁は見た目の 1 文字（Character）ごとに 1 つ進む。文字の途中を指すときはその文字の前、範囲外は末尾として扱う。
    public static func position(in text: String, utf16Offset: Int) -> (line: Int, column: Int) {
        var line = 1
        var column = 1
        var consumed = 0
        for character in text {
            let width = character.utf16.count
            if consumed + width > utf16Offset { break }
            consumed += width
            if character == "\n" || character == "\r\n" || character == "\r" {
                line += 1
                column = 1
            } else {
                column += 1
            }
        }
        return (line, column)
    }
}
