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
    var emptyText: String = tr("内容の変更はありません。")
    /// 空白を `·`、タブを `→` で薄く見せる（表示だけ。コピーする文字は変えない）。
    var showsWhitespace = false
    /// サブモジュールの差分で、間のコミットを数える。nil なら数えずに、記録の変化だけを見せる。
    var countSubmoduleCommits: ((SubmoduleChange) async throws -> SubmoduleCommitCount)? = nil

    var body: some View {
        if let file {
            // Commit 画面（ハンクのチェックを出すとき）は、選んで含める操作のためにテキストの差分のまま見せる。
            if hunkChecks == nil, let change = SubmoduleChange.detect(file) {
                SubmoduleChangeView(change: change, count: countSubmoduleCommits)
            } else if file.kind == .binary {
                placeholder(tr("テキストではないファイルのため、差分を表示できません。"))
            } else if file.hunks.isEmpty {
                placeholder(emptyText)
            } else {
                GeometryReader { geometry in
                    ScrollView([.vertical, .horizontal]) {
                        Group {
                            switch mode {
                            case .unified:
                                UnifiedDiffRows(rows: DiffDisplay.unified(file), checks: hunkChecks, showsWhitespace: showsWhitespace)
                            case .sideBySide:
                                SideBySideDiffRows(
                                    rows: DiffDisplay.sideBySide(file), width: geometry.size.width, checks: hunkChecks,
                                    showsWhitespace: showsWhitespace
                                )
                            }
                        }
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
                .accessibilityIdentifier("diff-content")
            }
        } else {
            placeholder(tr("ファイルを選ぶと、ここに差分が表示されます。"))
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

/// サブモジュールの差分。テキストの差分の代わりに、記録したコミットの変化と間のコミットの数を見せる。
private struct SubmoduleChangeView: View {
    let change: SubmoduleChange
    let count: ((SubmoduleChange) async throws -> SubmoduleCommitCount)?
    @State private var countText: String?
    @State private var countError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(change.summary, systemImage: "shippingbox")
                .font(.system(size: 13, weight: .semibold))
                .textSelection(.enabled)
                .accessibilityIdentifier("diff-submodule-summary")
            if let old = change.oldCommit, let new = change.newCommit, old != new {
                Text("\(old) → \(new)")
                    .font(Theme.monospaced)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if change.isDirty {
                Text("サブモジュールの中に、まだコミットしていない変更があります。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            if let countText, !countText.isEmpty {
                Text(countText)
                    .font(.system(size: 12))
                    .accessibilityIdentifier("diff-submodule-count")
            }
            if let countError {
                ErrorTextView(text: countError)
                    .frame(maxHeight: 120)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diff-submodule")
        .task(id: change) { await loadCount() }
    }

    @MainActor
    private func loadCount() async {
        countText = nil
        countError = nil
        guard let count else { return }
        do {
            countText = try await count(change).text
        } catch {
            countError = tr("間のコミットを数えられませんでした。\n") + LogWindowModel.message(for: error)
        }
    }
}

private struct UnifiedDiffRows: View {
    let rows: [UnifiedDisplayRow]
    let checks: DiffHunkChecks?
    let showsWhitespace: Bool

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
                        DiffLineText(
                            line: line, showMarker: true, showsWhitespace: showsWhitespace,
                            identifier: line.line.newNumber.map { "diff-line-new-\($0)" }
                                ?? line.line.oldNumber.map { "diff-line-old-\($0)" }
                        )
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
    let showsWhitespace: Bool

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
                DiffLineText(line: line, showMarker: false, showsWhitespace: showsWhitespace)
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
                    .accessibilityLabel(tr("ハンク \(index + 1) を含める"))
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
    var showsWhitespace = false
    /// 画面操作のテストで本文を見つけるための識別子（Unified の行だけに付ける）。
    var identifier: String? = nil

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
                .accessibilityIdentifier(identifier ?? "")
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
        // タブは幅が環境で変わるので、空白 4 つ（見せるときは「→」と空白 3 つ）にそろえて表示する。
        // 強調範囲はタブを含まない行でだけ使う（空白の印は 1 文字のままなので、範囲はずれない）。
        let hasTab = line.line.text.contains("\t")
        let rendered = WhitespaceMarks.render(line.line.text, visible: showsWhitespace)
        var result = AttributedString(rendered.text)
        result.foregroundColor = DiffStyle.foreground(line.line.kind)
        if !hasTab, let range = line.highlight, range.upperBound <= result.characters.count {
            result[characterRange(range, in: result)].backgroundColor = Theme.inlineChange
        }
        for mark in rendered.marks where mark.upperBound <= result.characters.count {
            result[characterRange(mark, in: result)].foregroundColor = Color(nsColor: .tertiaryLabelColor)
        }
        return result
    }

    private func characterRange(_ range: Range<Int>, in text: AttributedString) -> Range<AttributedString.Index> {
        let start = text.index(text.startIndex, offsetByCharacters: range.lowerBound)
        let end = text.index(text.startIndex, offsetByCharacters: range.upperBound)
        return start..<end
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
