import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Blame 画面の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class BlameWindowModel {
    /// どのコミットのどのファイルを調べているか。
    struct Target: Equatable {
        var revision: String?
        var path: String
    }

    private(set) var lines: [BlameLine] = []
    private(set) var rows: [BlameRow] = []
    private(set) var isLoading = true
    private(set) var errorText: String?
    private(set) var selectedIndex: Int?
    /// Shift を押しながらクリックして選んだ範囲の、もう片方の端。1 行だけ選んでいるときは nil。
    private(set) var selectionAnchor: Int?
    /// 「選んだ行の履歴」の範囲を調べている途中か。
    private(set) var isPreparingLineHistory = false
    /// 「選んだ行の履歴」を開けなかった理由。行を選び直すと消える。
    private(set) var lineHistoryNotice: String?
    private(set) var target: Target
    private(set) var backStack: [Target] = []
    private(set) var ignoreWhitespace = false
    private(set) var detectMoved = false
    /// 部分クローンのリポジトリで出す案内（足りない中身を取るために通信が起きること）。そうでなければ nil。
    private(set) var partialCloneNotice: String?

    let root: String
    private let runner: GitRunner
    private let service: BlameService
    private let logService: LogService
    private var generation = 0

    /// - Parameters:
    ///   - path: リポジトリの最上位からの相対パス。
    ///   - revision: 調べるコミット（ハッシュ・ブランチ名・タグ名）。nil は作業ツリーのファイル。
    ///     指定したときは、作業ツリーに無いファイルでもそのコミットの中身で調べる。
    init(root: String, runner: GitRunner, path: String, revision: String? = nil) {
        self.root = root
        self.runner = runner
        self.service = BlameService(runner: runner)
        self.logService = LogService(runner: runner)
        self.target = Target(revision: revision, path: path)
    }

    var selectedLine: BlameLine? {
        guard let selectedIndex, selectedIndex < lines.count else { return nil }
        return lines[selectedIndex]
    }

    var canBlameParent: Bool {
        guard let line = selectedLine else { return false }
        return !isLoading && BlameDisplay.parentRevision(of: line) != nil
    }

    var canGoBack: Bool { !isLoading && !backStack.isEmpty }

    /// 選んでいる行の位置の範囲（`lines` の添字）。何も選んでいなければ nil。
    var selectedIndexRange: ClosedRange<Int>? {
        guard let selectedIndex, selectedIndex < lines.count else { return nil }
        guard let anchor = selectionAnchor, anchor < lines.count else { return selectedIndex...selectedIndex }
        return min(anchor, selectedIndex)...max(anchor, selectedIndex)
    }

    /// 選んでいる行の範囲（調べているファイルでの行番号）。
    var selectedLineRange: LogLineRange? {
        guard let range = selectedIndexRange else { return nil }
        return LogLineRange(start: lines[range.lowerBound].lineNumber, end: lines[range.upperBound].lineNumber)
    }

    var canShowLineHistory: Bool { !isLoading && !isPreparingLineHistory && selectedLineRange != nil }

    var revisionText: String {
        guard let revision = target.revision else { return tr("作業ツリー") }
        let short = String(revision.prefix(8))
        return revision.hasSuffix("^") ? short + "^" : short
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        await loadPartialCloneNotice()
        _ = await reload()
    }

    /// 部分クローンかどうかを読む（設定を読むだけで通信しない）。読めなければ案内を出さないだけにする。
    /// Blame の読み込みより先に出す（通信で待つ間に、理由が見えるように）。
    @MainActor
    private func loadPartialCloneNotice() async {
        do {
            partialCloneNotice = try await PartialCloneService(runner: runner).state(root: root).readingNotice
        } catch {
            partialCloneNotice = nil
            Log.host.error("reading partial clone state failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// 現在の `target` と切り替えで読み直す。読めたら true。失敗したときは、いまの表示を残してエラーを出す。
    @MainActor
    private func reload() async -> Bool {
        generation += 1
        let current = generation
        isLoading = true
        errorText = nil
        let options = BlameOptions(
            revision: target.revision, ignoreWhitespace: ignoreWhitespace, detectMovedLines: detectMoved
        )
        var succeeded = false
        do {
            let result = try await service.blame(root: root, path: target.path, options: options)
            if current == generation {
                lines = result
                rows = BlameDisplay.rows(result)
                selectedIndex = nil
                selectionAnchor = nil
                lineHistoryNotice = nil
                succeeded = true
            }
        } catch {
            if current == generation { errorText = ToolsText.describe(error) }
        }
        if current == generation { isLoading = false }
        return succeeded
    }

    // MARK: - 操作

    /// 行を選ぶ。
    /// - Parameter extending: Shift を押しながらのクリックか。前に選んだ行からここまでを範囲にする。
    func select(_ index: Int, extending: Bool = false) {
        if extending, let current = selectedIndex {
            // 範囲の起点は、最初に選んだ行のまま動かさない（続けて Shift クリックすると、終わりの側だけが動く）。
            if selectionAnchor == nil { selectionAnchor = current }
            if selectionAnchor == index { selectionAnchor = nil }
        } else {
            selectionAnchor = nil
        }
        selectedIndex = index
        lineHistoryNotice = nil
    }

    /// 「選んだ行の履歴」（`git log -L`）で開く履歴の指定を作る。開けないときは理由を出して nil。
    ///
    /// 行番号は起点のコミットのファイルでの番号で渡す。コミットを調べているときは、そのコミットを起点にする。
    /// 作業ツリーを調べているときは HEAD が起点なので、コミットしていない変更のぶんだけずれた行番号を HEAD の行番号に直す。
    @MainActor
    func lineHistoryTarget() async -> (path: String, revision: String?, range: LogLineRange)? {
        guard !isPreparingLineHistory, let range = selectedLineRange else { return nil }
        lineHistoryNotice = nil
        if let revision = target.revision {
            return (target.path, revision, range)
        }
        isPreparingLineHistory = true
        defer { isPreparingLineHistory = false }
        do {
            guard let committed = try await logService.committedLineRange(root: root, path: target.path, range: range) else {
                lineHistoryNotice = tr("選んだ行にコミットしていない変更があるため、履歴を辿れません。コミット済みの行だけを選んでください。")
                return nil
            }
            return (target.path, nil, committed)
        } catch {
            lineHistoryNotice = ToolsText.describe(error)
            return nil
        }
    }

    @MainActor
    func setIgnoreWhitespace(_ value: Bool) async {
        ignoreWhitespace = value
        _ = await reload()
    }

    @MainActor
    func setDetectMoved(_ value: Bool) async {
        detectMoved = value
        _ = await reload()
    }

    /// 選んだ行のコミットのひとつ前のコミットで、Blame し直す。
    @MainActor
    func blameParent() async {
        guard let line = selectedLine, let parent = BlameDisplay.parentRevision(of: line) else { return }
        let previous = target
        target = Target(revision: parent, path: line.originalPath)
        if await reload() {
            backStack.append(previous)
        } else {
            target = previous
        }
    }

    @MainActor
    func goBack() async {
        guard let previous = backStack.last else { return }
        let current = target
        target = previous
        if await reload() {
            backStack.removeLast()
        } else {
            target = current
        }
    }
}

struct BlameWindowView: View {
    @Bindable var model: BlameWindowModel
    /// 「このコミットの差分を見る」が押されたとき、コミットのハッシュを知らせる。
    let onShowCommit: (String) -> Void
    /// 「選んだ行の履歴」が押されたとき。パス、起点のコミット（nil は現在のブランチ）、行の範囲を知らせる。
    var onShowLineHistory: (String, String?, LogLineRange) -> Void = { _, _, _ in }

    var body: some View {
        VStack(spacing: 0) {
            BlameTopBar(model: model)
            Divider()
            if let notice = model.partialCloneNotice {
                PartialCloneNoticeBar(text: notice)
                    .accessibilityIdentifier("blame-partial-clone-notice")
                Divider()
            }
            BlameContent(model: model)
            Divider()
            BlameBottomBar(model: model, onShowCommit: onShowCommit, onShowLineHistory: onShowLineHistory)
        }
        .task { await model.load() }
    }
}

private struct BlameTopBar: View {
    @Bindable var model: BlameWindowModel

    var body: some View {
        HStack(spacing: 12) {
            Button("戻る") { Task { await model.goBack() } }
                .disabled(!model.canGoBack)
                .accessibilityIdentifier("blame-back")
            VStack(alignment: .leading, spacing: 2) {
                Text(model.target.path)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(tr("調べているコミット: \(model.revisionText)"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("blame-revision")
            }
            Spacer(minLength: 8)
            Toggle("空白の違いを無視", isOn: Binding(
                get: { model.ignoreWhitespace },
                set: { value in Task { await model.setIgnoreWhitespace(value) } }
            ))
            .toggleStyle(.checkbox)
            .disabled(model.isLoading)
            Toggle("行の移動を追跡", isOn: Binding(
                get: { model.detectMoved },
                set: { value in Task { await model.setDetectMoved(value) } }
            ))
            .toggleStyle(.checkbox)
            .disabled(model.isLoading)
            Button("この行のひとつ前のコミットで Blame し直す") { Task { await model.blameParent() } }
                .disabled(!model.canBlameParent)
                .accessibilityIdentifier("blame-parent")
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }
}

private struct BlameContent: View {
    @Bindable var model: BlameWindowModel

    var body: some View {
        if model.isLoading && model.lines.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.lines.isEmpty {
            Text(model.errorText ?? tr("このファイルには行がありません。"))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geometry in
                ScrollView([.vertical, .horizontal]) {
                    BlameRows(model: model)
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
}

private struct BlameRows: View {
    @Bindable var model: BlameWindowModel

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(model.rows, id: \.index) { row in
                BlameRowView(
                    line: model.lines[row.index], row: row,
                    isSelected: model.selectedIndexRange?.contains(row.index) ?? false,
                    // Shift を押しながらクリックすると、前に選んだ行からここまでを選ぶ（行の範囲の履歴に使う）。
                    onSelect: { model.select(row.index, extending: BlameRows.isShiftPressed) }
                )
            }
        }
    }
}

extension BlameRows {
    /// クリックのときに Shift を押していたか。クリックの出来事そのものの状態を先に見る（押した直後に離しても取りこぼさない）。
    fileprivate static var isShiftPressed: Bool {
        if let flags = NSApp.currentEvent?.modifierFlags, flags.contains(.shift) { return true }
        return NSEvent.modifierFlags.contains(.shift)
    }
}

private enum BlameStyle {
    static let rowHeight: CGFloat = 20
    static let hashWidth: CGFloat = 72
    static let authorWidth: CGFloat = 110
    static let dateWidth: CGFloat = 78
    static let numberWidth: CGFloat = 46

    static var gutterWidth: CGFloat { hashWidth + authorWidth + dateWidth + 16 + 8 }

    static func background(selected: Bool, shade: Int) -> Color {
        if selected { return Color.accentColor.opacity(0.22) }
        if shade == 1 { return Color(nsColor: .quaternaryLabelColor).opacity(0.18) }
        return Color.clear
    }
}

private struct BlameRowView: View {
    let line: BlameLine
    let row: BlameRow
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            BlameGutter(line: line, showsHeader: row.showsHeader)
                .frame(width: BlameStyle.gutterWidth, alignment: .leading)
            Text(String(line.lineNumber))
                .font(Theme.monospaced)
                .foregroundStyle(.tertiary)
                .frame(width: BlameStyle.numberWidth - 8, alignment: .trailing)
                .padding(.trailing, 8)
            Text(line.text.replacingOccurrences(of: "\t", with: "    "))
                .font(Theme.monospaced)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 12)
        }
        .frame(minHeight: BlameStyle.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BlameStyle.background(selected: isSelected, shade: row.shade))
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .help(BlameDisplay.tooltip(line))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("blame-row-\(line.lineNumber)")
    }
}

/// 行の左の余白。同じコミットが続くときは、最初の行にだけ出す。
private struct BlameGutter: View {
    let line: BlameLine
    let showsHeader: Bool

    var body: some View {
        if showsHeader {
            HStack(spacing: 8) {
                Text(BlameDisplay.shortHash(line))
                    .font(Theme.monospaced)
                    .foregroundStyle(line.isUncommitted ? Color.orange : Color.accentColor)
                    .frame(width: BlameStyle.hashWidth, alignment: .leading)
                    .accessibilityIdentifier("blame-hash-\(line.lineNumber)")
                Text(BlameDisplay.authorText(line))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: BlameStyle.authorWidth, alignment: .leading)
                    .accessibilityIdentifier("blame-author-\(line.lineNumber)")
                Text(line.isUncommitted ? "" : BlameDisplay.dateText(line.authorDate))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: BlameStyle.dateWidth, alignment: .leading)
            }
            .lineLimit(1)
            .padding(.leading, 8)
        } else {
            Color.clear
        }
    }
}

private struct BlameBottomBar: View {
    @Bindable var model: BlameWindowModel
    let onShowCommit: (String) -> Void
    let onShowLineHistory: (String, String?, LogLineRange) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let errorText = model.errorText, !model.lines.isEmpty {
                ToolsErrorBox(text: errorText)
            }
            if let line = model.selectedLine {
                BlameSelectionInfo(line: line, onShowCommit: onShowCommit)
            } else {
                Text("行をクリックすると、その行を最後に変えたコミットの情報が表示されます。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            lineHistoryRow
            if let notice = model.lineHistoryNotice {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("blame-line-history-notice")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 72)
        .background(Theme.panel)
    }
}

extension BlameBottomBar {
    /// 選んだ行の範囲と、その範囲の履歴（`git log -L`）を開くボタン。
    fileprivate var lineHistoryRow: some View {
        HStack(spacing: 10) {
            Button("選んだ行の履歴") {
                // 履歴の画面を開く処理（AppKit）まで続くので、メインスレッドで動かす。
                Task { @MainActor in
                    guard let target = await model.lineHistoryTarget() else { return }
                    onShowLineHistory(target.path, target.revision, target.range)
                }
            }
            .disabled(!model.canShowLineHistory)
            .help("選んだ行の範囲を変えたコミットだけを、履歴の画面で表示します（git log -L）。")
            .accessibilityIdentifier("blame-line-history")
            Text(lineSelectionText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .accessibilityIdentifier("blame-line-selection")
            Spacer(minLength: 0)
        }
    }

    private var lineSelectionText: String {
        guard let range = model.selectedLineRange else {
            return tr("Shift を押しながらクリックすると、行の範囲を選べます。")
        }
        if range.start == range.end {
            return tr("\(range.start) 行目を選んでいます。Shift を押しながらクリックすると、範囲を選べます。")
        }
        return tr("\(range.start)〜\(range.end) 行目を選んでいます。")
    }
}

private struct BlameSelectionInfo: View {
    let line: BlameLine
    let onShowCommit: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(line.isUncommitted ? tr("未コミット") : line.summary)
                    .font(.system(size: 13, weight: .semibold))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("blame-selection-summary")
                if line.isUncommitted {
                    Text("この行はまだコミットされていません（作業ツリーでの変更です）。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    Text(line.commit)
                        .font(Theme.monospaced)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("\(line.authorName) <\(line.authorEmail)>  \(LogDisplay.fullDate(line.authorDate))")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !line.isUncommitted {
                VStack(spacing: 6) {
                    Button("このコミットの差分を見る") { onShowCommit(line.commit) }
                    Button("ハッシュをコピー") { ToolsActions.copy(line.commit) }
                }
            }
        }
    }
}
