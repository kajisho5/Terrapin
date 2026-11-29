import Foundation

/// 差分の 1 行。
public struct DiffLine: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case context
        case added
        case deleted
    }

    public let kind: Kind
    /// 旧ファイルでの行番号（1 始まり）。追加行は nil。
    public let oldNumber: Int?
    /// 新ファイルでの行番号（1 始まり）。削除行は nil。
    public let newNumber: Int?
    /// 先頭の記号（空白・`+`・`-`）と行末の改行を除いた本文。CRLF のファイルでは末尾に `\r` が残る。
    public let text: String
    /// この行がファイルの最後で、改行で終わっていない（git の「\ No newline at end of file」）。
    public let noNewlineAtEnd: Bool

    public init(kind: Kind, oldNumber: Int?, newNumber: Int?, text: String, noNewlineAtEnd: Bool = false) {
        self.kind = kind
        self.oldNumber = oldNumber
        self.newNumber = newNumber
        self.text = text
        self.noNewlineAtEnd = noNewlineAtEnd
    }
}

/// 差分のひとかたまり（`@@ -a,b +c,d @@ 見出し` とそれに続く行）。
public struct DiffHunk: Equatable, Sendable {
    public let oldStart: Int
    public let oldCount: Int
    public let newStart: Int
    public let newCount: Int
    /// `@@ ... @@` の後ろに git が付ける見出し（関数名など）。無ければ空文字。
    public let heading: String
    public let lines: [DiffLine]

    public init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, heading: String = "", lines: [DiffLine]) {
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.heading = heading
        self.lines = lines
    }
}

/// ファイル 1 件ぶんの差分。
public struct FileDiff: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case modified
        case added
        case deleted
        case renamed
        /// 中身を行として見せられないもの。追加・削除・リネームのどれであっても、バイナリならこれになる
        /// （どれに当たるかは `oldPath` / `newPath` で分かる）。
        case binary
    }

    /// 変更前のパス（リポジトリの最上位からの相対）。新しく追加されたファイルは nil。
    public let oldPath: String?
    /// 変更後のパス。削除されたファイルは nil。
    public let newPath: String?
    public let kind: Kind
    /// バイナリ、中身の変更がないリネーム、空のファイルでは空。
    public let hunks: [DiffHunk]

    public init(oldPath: String?, newPath: String?, kind: Kind, hunks: [DiffHunk] = []) {
        self.oldPath = oldPath
        self.newPath = newPath
        self.kind = kind
        self.hunks = hunks
    }

    /// 一覧に出すパス。変更後のパスがあればそれ、削除なら変更前のパス。
    public var path: String {
        newPath ?? oldPath ?? ""
    }
}
