import Foundation

/// 削除行と追加行の組で、行の中の変わった範囲。文字数（Character 単位）で数えた位置で表す。
public struct InlineChange: Equatable, Sendable {
    /// 削除行の本文のうち、変わった範囲。
    public let old: Range<Int>
    /// 追加行の本文のうち、変わった範囲。
    public let new: Range<Int>

    public init(old: Range<Int>, new: Range<Int>) {
        self.old = old
        self.new = new
    }

    /// 2 行がまったく同じ。
    public var isEmpty: Bool {
        old.isEmpty && new.isEmpty
    }
}

public enum InlineDiff {
    /// 共通の先頭と末尾を除いた残りを「変わった範囲」として返す。
    ///
    /// 見た目の 1 文字（Character）単位で比べるので、日本語、結合文字、絵文字の途中で切れることはない。
    /// 2 行が同じなら両方とも空の範囲、共通部分がなければ両方とも行全体になる。
    public static func changedRanges(old: String, new: String) -> InlineChange {
        let oldCharacters = Array(old)
        let newCharacters = Array(new)
        let shorter = min(oldCharacters.count, newCharacters.count)

        var prefix = 0
        while prefix < shorter, oldCharacters[prefix] == newCharacters[prefix] {
            prefix += 1
        }
        // 先頭として数えた文字を末尾でもう一度数えない（"aa" と "a" のような場合）。
        var suffix = 0
        while suffix < shorter - prefix,
              oldCharacters[oldCharacters.count - 1 - suffix] == newCharacters[newCharacters.count - 1 - suffix] {
            suffix += 1
        }
        return InlineChange(
            old: prefix..<(oldCharacters.count - suffix),
            new: prefix..<(newCharacters.count - suffix)
        )
    }
}
