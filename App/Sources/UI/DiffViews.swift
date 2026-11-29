import SwiftUI
import TerrapinCore

enum DiffMode: String, CaseIterable, Identifiable {
    case unified = "Unified"
    case sideBySide = "Side by Side"

    var id: String { rawValue }
}

/// ハンクごとのチェック（含める／外す）。Commit 画面だけが渡す。
struct DiffHunkChecks {
    /// 添字（`FileDiff.hunks` の位置）のハンクを含めるか。
    let isIncluded: (Int) -> Bool
    let setIncluded: (Int, Bool) -> Void

    /// 行の並びの位置 → ハンクの添字。ハンクの見出しの行だけが入る。
    static func hunkIndexes(_ isHunk: [Bool]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        var next = 0
        for (offset, flag) in isHunk.enumerated() where flag {
            result[offset] = next
            next += 1
        }
        return result
    }
}

/// 1 ファイル分の差分表示。Commit 画面・履歴画面・単体の差分画面で共用する。
struct DiffContentView: View {
    let file: FileDiff?
    let mode: DiffMode
    /// 渡したときだけ、ハンクの見出しにチェックを出す。
    var hunkChecks: DiffHunkChecks? = nil
    /// ハンクが 1 つも無いときの文言。
    var emptyText: String = "内容の変更はありません。"

    var body: some View {
        if let file {
            if file.kind == .binary {
                placeholder("テキストではないファイルのため、差分を表示できません。")
            } else if file.hunks.isEmpty {
                placeholder(emptyText)
            } else {
                GeometryReader { geometry in
                    ScrollView([.vertical, .horizontal]) {
                        Group {
                            switch mode {
                            case .unified: UnifiedDiffRows(rows: DiffDisplay.unified(file), checks: hunkChecks)
                            case .sideBySide:
                                SideBySideDiffRows(rows: DiffDisplay.sideBySide(file), width: geometry.size.width, checks: hunkChecks)
                            }
                        }
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
                .accessibilityIdentifier("diff-content")
            }
        } else {
            placeholder("ファイルを選ぶと、ここに差分が表示されます。")
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .accessibilityIdentifier("diff-placeholder")
    }
}

private struct UnifiedDiffRows: View {
    let rows: [UnifiedDisplayRow]
    let checks: DiffHunkChecks?

    var body: some View {
        let indexes = DiffHunkChecks.hunkIndexes(rows.map { row -> Bool in
            if case .hunk = row { return true }
            return false
        })
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { offset, row in
                switch row {
                case .hunk(let title):
                    HunkHeader(title: title, numberColumns: 2, index: indexes[offset], checks: checks)
                case .line(let line):
                    HStack(spacing: 0) {
                        LineNumber(number: line.line.oldNumber)
                        LineNumber(number: line.line.newNumber)
                        DiffLineText(line: line, showMarker: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DiffStyle.background(line.line.kind))
                }
            }
        }
    }
}

private struct SideBySideDiffRows: View {
    let rows: [SideBySideDisplayRow]
    let width: CGFloat
    let checks: DiffHunkChecks?

    var body: some View {
        let half = max(width / 2, 320)
        let indexes = DiffHunkChecks.hunkIndexes(rows.map { row -> Bool in
            if case .hunk = row { return true }
            return false
        })
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { offset, row in
                switch row {
                case .hunk(let title):
                    HunkHeader(title: title, numberColumns: 1, index: indexes[offset], checks: checks)
                case .pair(let left, let right):
                    HStack(spacing: 0) {
                        side(left, number: left?.line.oldNumber).frame(width: half, alignment: .leading).clipped()
                        Theme.separator.frame(width: 1)
                        side(right, number: right?.line.newNumber).frame(width: half, alignment: .leading).clipped()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func side(_ line: DiffDisplayLine?, number: Int?) -> some View {
        if let line {
            HStack(spacing: 0) {
                LineNumber(number: number)
                DiffLineText(line: line, showMarker: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DiffStyle.background(line.line.kind))
        } else {
            // 相手のいない側。空であることが分かるよう薄い地にする。
            Color(nsColor: .quaternaryLabelColor).opacity(0.25)
                .frame(maxWidth: .infinity, minHeight: DiffStyle.rowHeight)
        }
    }
}

private struct HunkHeader: View {
    let title: String
    let numberColumns: Int
    var index: Int? = nil
    var checks: DiffHunkChecks? = nil

    var body: some View {
        if let checks, let index {
            // チェックは行番号の列に置き、見出しの位置はチェックなしのときとそろえる。
            HStack(spacing: 0) {
                Toggle("", isOn: Binding(get: { checks.isIncluded(index) }, set: { checks.setIncluded(index, $0) }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .controlSize(.small)
                    .help("このハンクをコミットに含める")
                    .accessibilityLabel("ハンク \(index + 1) を含める")
                    .accessibilityIdentifier("commit-hunk-\(index)")
                    .frame(width: DiffStyle.numberWidth)
                titleText
                    .padding(.leading, CGFloat(numberColumns - 1) * DiffStyle.numberWidth + 8)
            }
            .frame(maxWidth: .infinity, minHeight: DiffStyle.rowHeight, alignment: .leading)
            .background(Theme.hunkBackground)
        } else {
            titleText
                .padding(.leading, CGFloat(numberColumns) * DiffStyle.numberWidth + 8)
                .frame(maxWidth: .infinity, minHeight: DiffStyle.rowHeight, alignment: .leading)
                .background(Theme.hunkBackground)
        }
    }

    private var titleText: some View {
        Text(title)
            .font(Theme.monospaced)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

private struct LineNumber: View {
    let number: Int?

    var body: some View {
        Text(number.map(String.init) ?? "")
            .font(Theme.monospaced)
            .foregroundStyle(.tertiary)
            .frame(width: DiffStyle.numberWidth - 8, alignment: .trailing)
            .padding(.trailing, 8)
    }
}

private struct DiffLineText: View {
    let line: DiffDisplayLine
    let showMarker: Bool

    var body: some View {
        HStack(spacing: 0) {
            if showMarker {
                Text(marker)
                    .font(Theme.monospaced)
                    .foregroundStyle(DiffStyle.foreground(line.line.kind))
                    .frame(width: 16, alignment: .center)
            }
            Text(attributed)
                .font(Theme.monospaced)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.leading, showMarker ? 0 : 8)
                .padding(.trailing, 12)
        }
        .frame(minHeight: DiffStyle.rowHeight)
    }

    private var marker: String {
        switch line.line.kind {
        case .added: return "+"
        case .deleted: return "−"
        case .context: return " "
        }
    }

    private var attributed: AttributedString {
        // タブは幅が環境で変わるので、空白 4 つにそろえて表示する。強調範囲はタブを含まない行でだけ使う。
        let hasTab = line.line.text.contains("\t")
        var result = AttributedString(hasTab ? line.line.text.replacingOccurrences(of: "\t", with: "    ") : line.line.text)
        result.foregroundColor = DiffStyle.foreground(line.line.kind)
        if !hasTab, let range = line.highlight, range.upperBound <= result.characters.count {
            let start = result.index(result.startIndex, offsetByCharacters: range.lowerBound)
            let end = result.index(result.startIndex, offsetByCharacters: range.upperBound)
            result[start..<end].backgroundColor = Theme.inlineChange
        }
        return result
    }
}

private enum DiffStyle {
    static let rowHeight: CGFloat = 20
    static let numberWidth: CGFloat = 46

    static func background(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return Theme.addedBackground
        case .deleted: return Theme.removedBackground
        case .context: return .clear
        }
    }

    static func foreground(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return Theme.addedText
        case .deleted: return Theme.removedText
        case .context: return Color(nsColor: .textColor)
        }
    }
}

/// 差分の上に付ける帯（ファイル名と表示切替）。
struct DiffHeaderBar: View {
    let path: String?
    @Binding var mode: DiffMode

    var body: some View {
        HStack(spacing: 10) {
            Text(path ?? "")
                .font(Theme.monospaced)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            Picker("表示", selection: $mode) {
                ForEach(DiffMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Theme.panel)
    }
}
