import Foundation

/// 画面に 1 行として出す差分の行。行内で変わった範囲（文字数オフセット）つき。
public struct DiffDisplayLine: Equatable, Sendable {
    public let line: DiffLine
    /// 行内の強調する範囲（Character 単位）。強調しないときは nil。
    public let highlight: Range<Int>?

    public init(line: DiffLine, highlight: Range<Int>? = nil) {
        self.line = line
        self.highlight = highlight
    }
}

public enum UnifiedDisplayRow: Equatable, Sendable {
    case hunk(String)
    case line(DiffDisplayLine)
}

public enum SideBySideDisplayRow: Equatable, Sendable {
    case hunk(String)
    case pair(left: DiffDisplayLine?, right: DiffDisplayLine?)
}

/// 差分を画面用の行の並びに直す。
public enum DiffDisplay {
    public static func hunkTitle(_ hunk: DiffHunk) -> String {
        let range = "@@ -\(hunk.oldStart),\(hunk.oldCount) +\(hunk.newStart),\(hunk.newCount) @@"
        return hunk.heading.isEmpty ? range : range + " " + hunk.heading
    }

    public static func unified(_ file: FileDiff) -> [UnifiedDisplayRow] {
        var rows: [UnifiedDisplayRow] = []
        for hunk in file.hunks {
            rows.append(.hunk(hunkTitle(hunk)))
            let highlights = inlineHighlights(for: hunk.lines)
            for (index, line) in hunk.lines.enumerated() {
                rows.append(.line(DiffDisplayLine(line: line, highlight: highlights[index])))
            }
        }
        return rows
    }

    public static func sideBySide(_ file: FileDiff) -> [SideBySideDisplayRow] {
        var rows: [SideBySideDisplayRow] = []
        for hunk in file.hunks {
            rows.append(.hunk(hunkTitle(hunk)))
            for pair in SideBySide.rows(for: hunk) {
                var leftHighlight: Range<Int>?
                var rightHighlight: Range<Int>?
                if let left = pair.left, let right = pair.right, left.kind == .deleted, right.kind == .added {
                    (leftHighlight, rightHighlight) = usefulRanges(old: left.text, new: right.text)
                }
                rows.append(.pair(
                    left: pair.left.map { DiffDisplayLine(line: $0, highlight: leftHighlight) },
                    right: pair.right.map { DiffDisplayLine(line: $0, highlight: rightHighlight) }
                ))
            }
        }
        return rows
    }

    /// 「削除の並びの直後に追加の並び」があるとき、同じ順番どうしを対にして行内の変更範囲を求める。
    /// 戻り値は行の位置 → 強調範囲。
    static func inlineHighlights(for lines: [DiffLine]) -> [Int: Range<Int>] {
        var result: [Int: Range<Int>] = [:]
        var index = 0
        while index < lines.count {
            guard lines[index].kind == .deleted else {
                index += 1
                continue
            }
            let deletedStart = index
            while index < lines.count, lines[index].kind == .deleted { index += 1 }
            let addedStart = index
            while index < lines.count, lines[index].kind == .added { index += 1 }
            let pairCount = min(addedStart - deletedStart, index - addedStart)
            for offset in 0..<pairCount {
                let ranges = usefulRanges(old: lines[deletedStart + offset].text, new: lines[addedStart + offset].text)
                if let old = ranges.old { result[deletedStart + offset] = old }
                if let new = ranges.new { result[addedStart + offset] = new }
            }
        }
        return result
    }

    /// 行のほとんどが変わっている場合は強調しても意味がないので nil にする。
    private static func usefulRanges(old: String, new: String) -> (old: Range<Int>?, new: Range<Int>?) {
        let change = InlineDiff.changedRanges(old: old, new: new)
        if change.isEmpty { return (nil, nil) }
        // 共通部分がまったく無い（＝行全体が別物）なら強調しない。
        if change.old.count == old.count && change.new.count == new.count { return (nil, nil) }
        return (change.old.isEmpty ? nil : change.old, change.new.isEmpty ? nil : change.new)
    }
}
