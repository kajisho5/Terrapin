import Foundation

/// 競合の塊 1 つをどう解決するか。
public enum MergeChoice: Equatable, Hashable, Sendable, CaseIterable {
    /// まだ選んでいない。
    case unresolved
    /// 自分側（ours）の行を使う。
    case ours
    /// 相手側（theirs）の行を使う。
    case theirs
    /// 自分側の行のあとに相手側の行を続ける。
    case oursThenTheirs
    /// 相手側の行のあとに自分側の行を続ける。
    case theirsThenOurs
}

/// 改行コード。
public enum MergeLineEnding: Equatable, Sendable {
    case lf
    case crlf

    public var text: String {
        switch self {
        case .lf: return "\n"
        case .crlf: return "\r\n"
        }
    }
}

/// 競合の塊。各行は改行コードを含んだまま持つ（ファイルの最後の行だけは改行を含まないことがある）。
public struct MergeConflictBlock: Equatable, Sendable {
    public var ours: [String]
    public var base: [String]
    public var theirs: [String]

    public init(ours: [String], base: [String], theirs: [String]) {
        self.ours = ours
        self.base = base
        self.theirs = theirs
    }
}

/// 3 者マージの結果の一部分。
public enum MergeSegment: Equatable, Sendable {
    /// 両方の側で同じになった（または片方だけが変えて自動で取り込めた）行。
    case common([String])
    /// 競合の塊。
    case conflict(MergeConflictBlock)
}

/// `git merge-file --diff3` の出力を、共通の部分と競合の塊の並びにしたもの。
public struct MergeDocument: Equatable, Sendable {
    public let segments: [MergeSegment]
    /// 競合の印の長さ（中身に出てこない長さを選んである）。
    public let markerSize: Int
    /// ファイルで主に使われている改行コード（両方を続けるときや、印を入れるときに使う）。
    public let lineEnding: MergeLineEnding

    public init(segments: [MergeSegment], markerSize: Int, lineEnding: MergeLineEnding) {
        self.segments = segments
        self.markerSize = markerSize
        self.lineEnding = lineEnding
    }

    /// 競合の塊を出てくる順に並べたもの。
    public var conflicts: [MergeConflictBlock] {
        segments.compactMap { segment in
            if case .conflict(let block) = segment { return block }
            return nil
        }
    }

    public var conflictCount: Int { conflicts.count }

    /// どれも選んでいない状態の選択の並び。
    public var initialChoices: [MergeChoice] { Array(repeating: .unresolved, count: conflictCount) }
}

/// 解析・組み立てで起きる問題。
public enum MergeDocumentError: Error, Equatable, Sendable {
    /// 選択の数が競合の数と合わない。
    case choiceCountMismatch(expected: Int, actual: Int)
    /// `git merge-file` の出力の印の並びが崩れている。`reason` は開発者向けの説明。
    case malformedMergeOutput(reason: String)
}

/// 3 者マージの結果の解析と組み立て（git を呼ばない純粋なロジック）。
public enum MergeText {
    /// git の既定の印の長さ。
    public static let defaultMarkerSize = 7
    static let markerCharacters: [UInt8] = [UInt8(ascii: "<"), UInt8(ascii: "|"), UInt8(ascii: "="), UInt8(ascii: ">")]

    // MARK: - 行の扱い

    /// 改行コードを含んだまま行に分ける。最後の行が改行で終わっていればその後ろに空の行は作らない。
    public static func splitLines(_ text: String) -> [String] {
        var lines: [String] = []
        let utf8 = text.utf8
        var start = utf8.startIndex
        var index = utf8.startIndex
        while index != utf8.endIndex {
            let next = utf8.index(after: index)
            if utf8[index] == UInt8(ascii: "\n") {
                lines.append(String(text[start..<next]))
                start = next
            }
            index = next
        }
        if start != utf8.endIndex {
            lines.append(String(text[start..<utf8.endIndex]))
        }
        return lines
    }

    /// 行の末尾の改行コード（`\r\n`・`\n`・なし）を除いた中身。
    public static func content(of line: String) -> String {
        removingTerminator(line)
    }

    /// 行が改行コードで終わっているか。
    public static func hasTerminator(_ line: String) -> Bool {
        line.utf8.last == UInt8(ascii: "\n")
    }

    private static func terminatorLength(_ bytes: [UInt8]) -> Int {
        guard bytes.last == UInt8(ascii: "\n") else { return 0 }
        if bytes.count >= 2 && bytes[bytes.count - 2] == UInt8(ascii: "\r") { return 2 }
        return 1
    }

    private static func removingTerminator(_ line: String) -> String {
        let bytes = Array(line.utf8)
        return String(decoding: bytes[0..<(bytes.count - terminatorLength(bytes))], as: UTF8.self)
    }

    /// 主に使われている改行コード。`\r\n` の行の方が多ければ CRLF。
    public static func dominantLineEnding(_ texts: [String]) -> MergeLineEnding {
        var crlf = 0
        var lf = 0
        for text in texts {
            for line in splitLines(text) where hasTerminator(line) {
                if line.utf8.dropLast().last == UInt8(ascii: "\r") { crlf += 1 } else { lf += 1 }
            }
        }
        return crlf > lf ? .crlf : .lf
    }

    // MARK: - 印の長さ

    /// 中身のどの行の先頭にも出てこない長さの印を選ぶ（git の既定の 7 以上）。
    ///
    /// 印に使う文字（`<` `|` `=` `>`）が行の先頭に続く長さの最大より 1 長くする。
    public static func markerSize(for texts: [String]) -> Int {
        var longest = 0
        for text in texts {
            for line in splitLines(text) {
                let bytes = Array(line.utf8)
                guard let first = bytes.first, markerCharacters.contains(first) else { continue }
                var run = 0
                while run < bytes.count && bytes[run] == first { run += 1 }
                longest = max(longest, run)
            }
        }
        return max(defaultMarkerSize, longest + 1)
    }

    // MARK: - 解析

    private enum MarkerKind {
        case start, base, separator, end
    }

    /// 行がちょうど `size` 個の印の文字で始まる印の行か。`=` は印だけ、ほかは印のあとに空白とラベルが続いてもよい。
    private static func marker(_ line: String, size: Int) -> MarkerKind? {
        let bytes = Array(removingTerminator(line).utf8)
        guard bytes.count >= size, let first = bytes.first else { return nil }
        let kind: MarkerKind
        switch first {
        case UInt8(ascii: "<"): kind = .start
        case UInt8(ascii: "|"): kind = .base
        case UInt8(ascii: "="): kind = .separator
        case UInt8(ascii: ">"): kind = .end
        default: return nil
        }
        for index in 0..<size where bytes[index] != first { return nil }
        if bytes.count == size { return kind }
        if kind == .separator { return nil }
        return bytes[size] == UInt8(ascii: " ") ? kind : nil
    }

    /// 各側のファイルが改行で終わっているか（`git merge-file` は印の前に改行を足すので、戻すために使う）。
    public struct TrailingNewlines: Equatable, Sendable {
        public var ours: Bool
        public var base: Bool
        public var theirs: Bool

        public init(ours: Bool, base: Bool, theirs: Bool) {
            self.ours = ours
            self.base = base
            self.theirs = theirs
        }

        public static let all = TrailingNewlines(ours: true, base: true, theirs: true)
    }

    /// `git merge-file --diff3` の出力を解析する。
    ///
    /// - Parameters:
    ///   - output: 印つきの結果。
    ///   - markerSize: マージのときに指定した印の長さ。
    ///   - trailingNewlines: 各側のファイルが改行で終わっているか。ファイルの末尾の競合で、改行の無い側の最後の行から、
    ///     git が足した改行を取り除く。
    ///   - lineEnding: 解析した結果に持たせる改行コード。
    /// - Throws: 印の並びが崩れていれば `MergeDocumentError.malformedMergeOutput`。
    public static func parse(
        _ output: String, markerSize: Int, trailingNewlines: TrailingNewlines = .all, lineEnding: MergeLineEnding = .lf
    ) throws -> MergeDocument {
        enum State { case common, ours, base, theirs }
        var segments: [MergeSegment] = []
        var common: [String] = []
        var block = MergeConflictBlock(ours: [], base: [], theirs: [])
        var state = State.common

        for (number, line) in splitLines(output).enumerated() {
            let kind = marker(line, size: markerSize)
            switch state {
            case .common:
                if kind == .start {
                    if !common.isEmpty { segments.append(.common(common)) }
                    common = []
                    block = MergeConflictBlock(ours: [], base: [], theirs: [])
                    state = .ours
                } else if kind == nil {
                    common.append(line)
                } else {
                    throw MergeDocumentError.malformedMergeOutput(reason: "line \(number + 1): marker outside a conflict")
                }
            case .ours:
                switch kind {
                case .base: state = .base
                case .separator: state = .theirs
                case nil: block.ours.append(line)
                default:
                    throw MergeDocumentError.malformedMergeOutput(reason: "line \(number + 1): unexpected marker in ours")
                }
            case .base:
                switch kind {
                case .separator: state = .theirs
                case nil: block.base.append(line)
                default:
                    throw MergeDocumentError.malformedMergeOutput(reason: "line \(number + 1): unexpected marker in base")
                }
            case .theirs:
                switch kind {
                case .end:
                    segments.append(.conflict(block))
                    state = .common
                case nil: block.theirs.append(line)
                default:
                    throw MergeDocumentError.malformedMergeOutput(reason: "line \(number + 1): unexpected marker in theirs")
                }
            }
        }
        guard state == .common else {
            throw MergeDocumentError.malformedMergeOutput(reason: "conflict not closed at end of output")
        }
        if !common.isEmpty { segments.append(.common(common)) }

        // ファイルの末尾の競合では、改行で終わらない側の最後の行に git が改行を足しているので戻す。
        if case .conflict(var last)? = segments.last {
            if !trailingNewlines.ours { last.ours = droppingFinalTerminator(last.ours) }
            if !trailingNewlines.base { last.base = droppingFinalTerminator(last.base) }
            if !trailingNewlines.theirs { last.theirs = droppingFinalTerminator(last.theirs) }
            segments[segments.count - 1] = .conflict(last)
        }
        return MergeDocument(segments: segments, markerSize: markerSize, lineEnding: lineEnding)
    }

    private static func droppingFinalTerminator(_ lines: [String]) -> [String] {
        guard let last = lines.last else { return lines }
        var result = lines
        result[result.count - 1] = removingTerminator(last)
        return result
    }

    // MARK: - 組み立て

    /// 選んだ側の行。両方を続けるとき、前の側の最後の行が改行で終わっていなければ改行を足してつなぐ。
    public static func lines(for block: MergeConflictBlock, choice: MergeChoice, lineEnding: MergeLineEnding) -> [String]? {
        switch choice {
        case .unresolved: return nil
        case .ours: return block.ours
        case .theirs: return block.theirs
        case .oursThenTheirs: return joined(block.ours, block.theirs, lineEnding: lineEnding)
        case .theirsThenOurs: return joined(block.theirs, block.ours, lineEnding: lineEnding)
        }
    }

    private static func joined(_ first: [String], _ second: [String], lineEnding: MergeLineEnding) -> [String] {
        guard var head = first.last, !second.isEmpty else { return first + second }
        var result = first
        if !hasTerminator(head) {
            head += lineEnding.text
            result[result.count - 1] = head
        }
        return result + second
    }

    /// 選択から結果の文字列を組み立てる。未解決の塊は `--diff3` の形の印つきで残す（手で直すとき用）。
    /// - Throws: 選択の数が競合の数と合わなければ `MergeDocumentError.choiceCountMismatch`。
    public static func compose(_ document: MergeDocument, choices: [MergeChoice]) throws -> String {
        guard choices.count == document.conflictCount else {
            throw MergeDocumentError.choiceCountMismatch(expected: document.conflictCount, actual: choices.count)
        }
        var result = ""
        var conflictIndex = 0
        for segment in document.segments {
            switch segment {
            case .common(let lines):
                result += lines.joined()
            case .conflict(let block):
                let choice = choices[conflictIndex]
                conflictIndex += 1
                if let chosen = lines(for: block, choice: choice, lineEnding: document.lineEnding) {
                    result += chosen.joined()
                } else {
                    result += markedLines(block, markerSize: document.markerSize, lineEnding: document.lineEnding).joined()
                }
            }
        }
        return result
    }

    /// 未解決の塊を、印つきの行にする。
    static func markedLines(_ block: MergeConflictBlock, markerSize: Int, lineEnding: MergeLineEnding) -> [String] {
        let newline = lineEnding.text
        func marker(_ character: Character, _ label: String?) -> String {
            String(repeating: String(character), count: markerSize) + (label.map { " " + $0 } ?? "") + newline
        }
        func closed(_ lines: [String]) -> [String] {
            guard let last = lines.last, !hasTerminator(last) else { return lines }
            var result = lines
            result[result.count - 1] = last + newline
            return result
        }
        var lines: [String] = [marker("<", "ours")]
        lines.append(contentsOf: closed(block.ours))
        lines.append(marker("|", "base"))
        lines.append(contentsOf: closed(block.base))
        lines.append(marker("=", nil))
        lines.append(contentsOf: closed(block.theirs))
        lines.append(marker(">", "theirs"))
        return lines
    }

    /// まだ選んでいない競合の数。
    public static func unresolvedCount(_ choices: [MergeChoice]) -> Int {
        choices.filter { $0 == .unresolved }.count
    }

    /// 競合の印が残っている行の番号（1 から）。手で直した結果や、作業ツリーのファイルに印が残っていないかを確かめるために使う。
    ///
    /// 印の形は `parse` と同じ決まり（`marker(_:size:)`）で見る。ちょうど `markerSize` 個の印の文字で始まり、
    /// `=` は印だけの行、ほかは印のあとが行末か空白。git の `diff --check` と同じく長さは `conflict-marker-size`
    /// （既定 7）に合わせる。
    ///
    /// 開始（`<<<<<<<`）と終わり（`>>>>>>>`）は 1 行だけでも数える。祖先（`|||||||`）と区切り（`=======`）は、
    /// 開始のあと（終わりの前）にあるときだけ数える。文書の見出しの下線や罫線（`=======` だけの行）で止めないため。
    public static func conflictMarkerLines(in text: String, markerSize: Int = defaultMarkerSize) -> [Int] {
        var numbers: [Int] = []
        var isOpen = false
        for (index, line) in splitLines(text).enumerated() {
            switch marker(line, size: markerSize) {
            case .start:
                numbers.append(index + 1)
                isOpen = true
            case .end:
                numbers.append(index + 1)
                isOpen = false
            case .base, .separator:
                if isOpen { numbers.append(index + 1) }
            case nil:
                continue
            }
        }
        return numbers
    }
}
