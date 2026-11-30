import Foundation

/// 差分を出すときの、空白の違いの扱い。
public enum DiffWhitespace: String, CaseIterable, Equatable, Hashable, Sendable {
    /// 空白の違いも変更として出す（git の既定）。
    case exact
    /// 行末の空白の違いを無視する（`--ignore-space-at-eol`）。
    case ignoreAtEndOfLine
    /// 行末の改行コードの違い（CRLF と LF）だけを無視する（`--ignore-cr-at-eol`）。
    case ignoreCRAtEndOfLine
    /// 空白の量の違いを無視する（`-b`）。空白が 1 つか 2 つかは区別せず、空白の有無は区別する。
    case ignoreAmount
    /// 空白の違いをすべて無視する（`-w`）。
    case ignoreAll

    /// git に渡すオプション。
    public var arguments: [String] {
        switch self {
        case .exact: return []
        case .ignoreAtEndOfLine: return ["--ignore-space-at-eol"]
        case .ignoreCRAtEndOfLine: return ["--ignore-cr-at-eol"]
        case .ignoreAmount: return ["-b"]
        case .ignoreAll: return ["-w"]
        }
    }

    /// 画面に出す名前。
    public var title: String {
        switch self {
        case .exact: return tr("空白も比べる")
        case .ignoreAtEndOfLine: return tr("行末の空白を無視（--ignore-space-at-eol）")
        case .ignoreCRAtEndOfLine: return tr("改行コードの違いを無視（--ignore-cr-at-eol）")
        case .ignoreAmount: return tr("空白の量の違いを無視（-b）")
        case .ignoreAll: return tr("空白の違いを無視（-w）")
        }
    }
}

/// 差分の出し方。既定値（`.standard`）は、オプションを何も付けない今までの出し方と同じ。
public struct DiffOptions: Equatable, Hashable, Sendable {
    public var whitespace: DiffWhitespace
    /// 変更の前後に出す文脈の行数。nil のときは git に任せる（`diff.context` の設定、なければ 3 行）。
    /// 0 以上にする（負の数を入れると停止する）。
    public var contextLines: Int? {
        didSet { precondition((contextLines ?? 0) >= 0, tr("文脈の行数は 0 以上にする")) }
    }

    /// 画面で選べる文脈の行数。
    public static let contextLineChoices = [0, 1, 3, 5, 10, 25, 100]

    public static let standard = DiffOptions()

    /// - Parameter contextLines: 0 以上。負の数は渡さないこと（渡すと停止する）。
    public init(whitespace: DiffWhitespace = .exact, contextLines: Int? = nil) {
        precondition((contextLines ?? 0) >= 0, tr("文脈の行数は 0 以上にする"))
        self.whitespace = whitespace
        self.contextLines = contextLines
    }

    /// git に渡すオプション。既定値では空。
    public var arguments: [String] {
        var result = whitespace.arguments
        if let contextLines { result.append("--unified=\(contextLines)") }
        return result
    }

    /// 空白の違いを無視しているか。
    public var ignoresWhitespace: Bool { whitespace != .exact }
}
