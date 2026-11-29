import Foundation

/// Side by Side 表示の 1 段。左が旧、右が新。相手のない側は nil（空欄にする）。
public struct SideBySideRow: Equatable, Sendable {
    public let left: DiffLine?
    public let right: DiffLine?

    public init(left: DiffLine?, right: DiffLine?) {
        self.left = left
        self.right = right
    }
}

public enum SideBySide {
    /// ハンクの行を左右の対に並べ替える。
    ///
    /// 文脈行は左右に同じ行を置く。連続する削除とそれに続く追加は上から順に横に並べ、
    /// 数が合わないぶんは片側を空にする。
    public static func rows(for hunk: DiffHunk) -> [SideBySideRow] {
        var rows: [SideBySideRow] = []
        var deleted: [DiffLine] = []
        var added: [DiffLine] = []

        func flush() {
            for index in 0..<max(deleted.count, added.count) {
                rows.append(SideBySideRow(
                    left: index < deleted.count ? deleted[index] : nil,
                    right: index < added.count ? added[index] : nil
                ))
            }
            deleted.removeAll()
            added.removeAll()
        }

        for line in hunk.lines {
            switch line.kind {
            case .context:
                flush()
                rows.append(SideBySideRow(left: line, right: line))
            case .deleted:
                // 追加のあとに来た削除は別のかたまりなので、前の組をいったん確定する。
                if !added.isEmpty { flush() }
                deleted.append(line)
            case .added:
                added.append(line)
            }
        }
        flush()
        return rows
    }
}
