import Foundation

/// Conventional Commits の書き出し（`feat:` `fix:` など）を、メッセージの 1 行目の先頭に入れる。
public enum ConventionalCommitType: String, CaseIterable, Sendable {
    case feat
    case fix
    case docs
    case refactor
    case test
    case chore

    /// 画面のメニューに出す説明。
    public var summary: String {
        switch self {
        case .feat: return tr("新しい機能")
        case .fix: return tr("不具合の修正")
        case .docs: return tr("文書だけの変更")
        case .refactor: return tr("動きを変えない整理")
        case .test: return tr("テストの追加・修正")
        case .chore: return tr("ビルドや雑務")
        }
    }

    /// 既に付いているものとして見分ける種類。メニューに出すものに、Conventional Commits でよく使うものを足す。
    static let recognizedTypes: Set<String> = Set(allCases.map(\.rawValue))
        .union(["build", "ci", "perf", "style", "revert"])

    /// 1 行目の先頭に `<種類>: ` を入れる。
    ///
    /// - 1 行目が既に `<種類>(<範囲>)!: ` の形（種類は `recognizedTypes`）なら、種類だけを置き換える。範囲と `!` は残す。
    /// - そうでなければ、1 行目の先頭に足す（1 行目の先頭の空白は除く）。
    /// - 2 行目以降はそのまま。
    public func apply(to message: String) -> String {
        let lineEnd = message.firstIndex(of: "\n") ?? message.endIndex
        let firstLine = String(message[..<lineEnd])
        let rest = String(message[lineEnd...])
        let subject: String
        var scope = ""
        if let existing = Self.existingPrefix(of: firstLine) {
            scope = existing.scopeAndBang
            subject = String(firstLine[existing.end...])
        } else {
            subject = String(firstLine.drop(while: { $0 == " " || $0 == "\t" }))
        }
        return rawValue + scope + ": " + subject + rest
    }

    /// 1 行目に付いている書き出しの、範囲と `!` の部分と、書き出しの終わり（`: ` のあと）。無ければ nil。
    static func existingPrefix(of line: String) -> (scopeAndBang: String, end: String.Index)? {
        var index = line.startIndex
        while index < line.endIndex, line[index].isASCII, line[index].isLetter { index = line.index(after: index) }
        let type = line[line.startIndex..<index].lowercased()
        guard recognizedTypes.contains(type) else { return nil }
        let scopeStart = index
        if index < line.endIndex, line[index] == "(" {
            guard let close = line[index...].firstIndex(of: ")") else { return nil }
            index = line.index(after: close)
        }
        if index < line.endIndex, line[index] == "!" { index = line.index(after: index) }
        guard index < line.endIndex, line[index] == ":" else { return nil }
        let scopeAndBang = String(line[scopeStart..<index])
        index = line.index(after: index)
        while index < line.endIndex, line[index] == " " || line[index] == "\t" { index = line.index(after: index) }
        return (scopeAndBang, index)
    }
}
