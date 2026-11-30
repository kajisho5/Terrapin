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
    private(set) var target: Target
    private(set) var backStack: [Target] = []
    private(set) var ignoreWhitespace = false
    private(set) var detectMoved = false

    let root: String
    private let service: BlameService
    private var generation = 0

    /// - Parameters:
    ///   - path: リポジトリの最上位からの相対パス。
    ///   - revision: 調べるコミット（ハッシュ・ブランチ名・タグ名）。nil は作業ツリーのファイル。
    ///     指定したときは、作業ツリーに無いファイルでもそのコミットの中身で調べる。
    init(root: String, runner: GitRunner, path: String, revision: String? = nil) {
        self.root = root
        self.service = BlameService(runner: runner)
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

    var revisionText: String {
        guard let revision = target.revision else { return tr("作業ツリー") }
        let short = String(revision.prefix(8))
        return revision.hasSuffix("^") ? short + "^" : short
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        _ = await reload()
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
                succeeded = true
            }
        } catch {
            if current == generation { errorText = ToolsText.describe(error) }
        }
        if current == generation { isLoading = false }
        return succeeded
    }

    // MARK: - 操作

    func select(_ index: Int) {
        selectedIndex = index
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

    var body: some View {
        VStack(spacing: 0) {
            BlameTopBar(model: model)
            Divider()
            BlameContent(model: model)
            Divider()
            BlameBottomBar(model: model, onShowCommit: onShowCommit)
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
                    line: model.lines[row.index], row: row, isSelected: model.selectedIndex == row.index,
                    onSelect: { model.select(row.index) }
                )
            }
        }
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
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 72)
        .background(Theme.panel)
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
