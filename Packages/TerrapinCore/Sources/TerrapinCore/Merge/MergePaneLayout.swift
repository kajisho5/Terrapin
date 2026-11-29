import Foundation

/// マージエディタの上段（相手側・共通の元・自分側）に横に並べる 1 行。
public struct MergeAlignedRow: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// 3 つの側で同じに並べる行。
        case common
        /// 競合の塊の見出し。
        case header(conflict: Int)
        /// 競合の塊の中の行。短い側は nil になる。
        case conflict(conflict: Int)
    }

    /// 1 つの側の 1 行。
    public struct Cell: Equatable, Sendable {
        /// その側で数えた行番号（1 から）。
        public let number: Int
        /// 改行コードを除いた中身。
        public let text: String

        public init(number: Int, text: String) {
            self.number = number
            self.text = text
        }
    }

    public let kind: Kind
    public let theirs: Cell?
    public let base: Cell?
    public let ours: Cell?

    public init(kind: Kind, theirs: Cell?, base: Cell?, ours: Cell?) {
        self.kind = kind
        self.theirs = theirs
        self.base = base
        self.ours = ours
    }
}

extension MergeText {
    /// 上段の行の並び。共通の部分は 3 つの側に同じ行を並べ（`git merge-file` が自動で取り込めた行も含む）、
    /// 競合の塊は見出しのあとに、いちばん長い側の行数だけ並べる。どの側も空の塊は 1 行の空きを置く。
    /// 共通の元（base）の行は `--diff3` の出力の `|||||||` の部分から取る。
    /// - Parameter includeBase: 共通の元の面を出すか。false なら base は常に nil で、塊の行数は相手側と自分側の長いほうに合わせる
    ///   （共通の元の面を出さない 3 面の表示と同じ並び）。
    public static func alignedRows(_ document: MergeDocument, includeBase: Bool) -> [MergeAlignedRow] {
        var rows: [MergeAlignedRow] = []
        var theirsNumber = 0
        var baseNumber = 0
        var oursNumber = 0
        var conflict = 0
        func cell(_ lines: [String], _ offset: Int, _ number: inout Int) -> MergeAlignedRow.Cell? {
            guard lines.indices.contains(offset) else { return nil }
            number += 1
            return MergeAlignedRow.Cell(number: number, text: content(of: lines[offset]))
        }
        for segment in document.segments {
            switch segment {
            case .common(let lines):
                for offset in lines.indices {
                    rows.append(MergeAlignedRow(
                        kind: .common, theirs: cell(lines, offset, &theirsNumber),
                        base: includeBase ? cell(lines, offset, &baseNumber) : nil,
                        ours: cell(lines, offset, &oursNumber)
                    ))
                }
            case .conflict(let block):
                rows.append(MergeAlignedRow(kind: .header(conflict: conflict), theirs: nil, base: nil, ours: nil))
                let base = includeBase ? block.base : []
                for offset in 0..<max(block.theirs.count, base.count, block.ours.count, 1) {
                    rows.append(MergeAlignedRow(
                        kind: .conflict(conflict: conflict), theirs: cell(block.theirs, offset, &theirsNumber),
                        base: cell(base, offset, &baseNumber), ours: cell(block.ours, offset, &oursNumber)
                    ))
                }
                conflict += 1
            }
        }
        return rows
    }
}
