import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// リビジョングラフの 1 行（節点 1 つ）。表示に使う文字は先に作っておく。
struct RevisionGraphRow: Identifiable {
    let node: RevisionGraphNode
    let graph: GraphRow
    let refs: [CommitRef]
    let dateText: String

    var id: String { node.commit.hash }
}

/// リビジョングラフ画面（Revision Graph）の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class RevisionGraphWindowModel {
    private(set) var graph = RevisionGraph.empty
    private(set) var rows: [RevisionGraphRow] = []
    private(set) var selection = RevisionGraphSelection()
    private(set) var isLoading = true
    private(set) var errorText: String?
    private(set) var options = RevisionGraphOptions()
    /// 拡大縮小の段階。
    private(set) var zoom = RevisionGraphZoom.standard

    let root: String
    private let runner: GitRunner

    init(root: String, runner: GitRunner) {
        self.root = root
        self.runner = runner
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    /// 選んだ順の節点。
    var selectedNodes: [RevisionGraphNode] {
        selection.hashes.compactMap { graph.node($0) }
    }

    /// 2 つ選んでいるときの比べる向き（下＝古い側が base）。
    var comparison: (base: String, target: String)? {
        selection.comparison(in: graph)
    }

    var summaryText: String {
        tr("全 \(graph.totalCommitCount) 件のコミットのうち \(graph.nodes.count) 件を表示")
    }

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        do {
            let loaded = try await RevisionGraphService(runner: runner).load(root: root, options: options)
            let now = Date()
            graph = loaded
            rows = zip(loaded.nodes, loaded.layout.rows).map { node, row in
                RevisionGraphRow(
                    node: node, graph: row, refs: LogDisplay.orderedRefs(node.commit.refs),
                    dateText: LogDisplay.listDate(node.commit.authorDate, now: now)
                )
            }
            selection.keepOnly(in: loaded)
        } catch {
            errorText = CommitWindowModel.describe(error)
        }
        isLoading = false
    }

    @MainActor
    func setIncludeTags(_ value: Bool) async {
        options.includeTags = value
        await load()
    }

    @MainActor
    func setIncludeRemoteBranches(_ value: Bool) async {
        options.includeRemoteBranches = value
        await load()
    }

    /// クリックは 1 つだけを選び、⌘ クリックは選択に加える・外す（最大 2 つ）。
    func click(_ hash: String, extending: Bool) {
        if extending {
            selection.toggle(hash)
        } else {
            selection.select(hash)
        }
    }

    func clearSelection() {
        selection.clear()
    }

    func zoomIn() {
        zoom = zoom.zoomedIn()
    }

    func zoomOut() {
        zoom = zoom.zoomedOut()
    }

    /// 今の拡大縮小で、すべての節点を 1 枚の PNG にする。作れなければ nil。
    @MainActor
    func pngData() -> Data? {
        let scale = CGFloat(zoom.scale)
        let graphWidth = LogLayout.graphWidth(columnCount: graph.layout.columnCount)
        let content = VStack(spacing: 0) {
            ForEach(rows) { row in
                RevisionGraphRowView(row: row, graphWidth: graphWidth, isSelected: false, scale: scale)
            }
        }
        .frame(width: 900 * scale)
        .background(Color(nsColor: .textBackgroundColor))
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// 節点をログで開くときに渡す名前。ブランチ・タグがあればその名前、無ければハッシュ。
    func revisionName(for node: RevisionGraphNode) -> String {
        if let ref = LogDisplay.orderedRefs(node.commit.refs).first(where: { $0.kind != .head }) {
            switch ref.kind {
            case .localBranch: return "refs/heads/" + ref.name
            case .remoteBranch: return "refs/remotes/" + ref.name
            case .tag: return "refs/tags/" + ref.name
            case .head, .other: break
            }
        }
        return node.commit.hash
    }
}

/// リビジョングラフ画面。左に節点の図、右に選んだ節点の詳細と操作。
struct RevisionGraphWindowView: View {
    @Bindable var model: RevisionGraphWindowModel
    /// コミット 1 件の変更を見る。引数は完全なハッシュ。
    let onShowCommit: (String) -> Void
    /// 2 つの節点の差分を見る。base が古い側（図の下）、target が新しい側。どちらも完全なハッシュ。
    let onCompare: (_ base: String, _ target: String) -> Void
    /// ログを開く。引数は参照の完全な名前（refs/heads/main など）か、参照の無い節点はハッシュ。
    let onShowLog: (String) -> Void
    /// その時点のファイルを Repository Browser で見る。引数は完全なハッシュ。
    let onBrowse: (String) -> Void
    /// 節点のショートカットメニューの「ここへ Switch」。引数は完全なハッシュ。
    var onSwitch: (String) -> Void = { _ in }
    /// 節点のショートカットメニューの「ここからブランチを作成」。
    var onCreateBranch: (Commit) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            RevisionGraphToolbar(model: model)
            Divider()
            HSplitView {
                RevisionGraphPane(model: model, onSwitch: onSwitch, onCreateBranch: onCreateBranch)
                    .frame(minWidth: 380, idealWidth: 620)
                RevisionGraphDetailPane(
                    model: model, onShowCommit: onShowCommit, onCompare: onCompare, onShowLog: onShowLog,
                    onBrowse: onBrowse
                )
                .frame(minWidth: 260, idealWidth: 320)
            }
        }
        .task { await model.load() }
    }
}

/// 上の帯: 表示する参照の種類と読み直し。
private struct RevisionGraphToolbar: View {
    @Bindable var model: RevisionGraphWindowModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .foregroundStyle(.secondary)
            Toggle("タグ", isOn: Binding(
                get: { model.options.includeTags },
                set: { value in Task { await model.setIncludeTags(value) } }
            ))
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("revision-graph-include-tags")
            Toggle("リモートブランチ", isOn: Binding(
                get: { model.options.includeRemoteBranches },
                set: { value in Task { await model.setIncludeRemoteBranches(value) } }
            ))
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("revision-graph-include-remotes")
            Spacer(minLength: 8)
            zoomControls
            Button {
                saveImage()
            } label: {
                Image(systemName: "square.and.arrow.down")
            }
            .help("図を画像（PNG）として保存")
            .disabled(model.rows.isEmpty)
            .accessibilityIdentifier("revision-graph-save-image")
            if model.isLoading {
                ProgressView().controlSize(.small)
            }
            Text(model.summaryText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("revision-graph-summary")
            Button {
                Task { await model.load() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("図を読み直す（⌘R）")
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.isLoading)
            .accessibilityIdentifier("revision-graph-reload")
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.panel)
    }

    /// 拡大縮小（⌘− / ⌘+）と今の倍率。
    private var zoomControls: some View {
        HStack(spacing: 4) {
            Button {
                model.zoomOut()
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .help("縮小（⌘−）")
            .keyboardShortcut("-", modifiers: .command)
            .disabled(!model.zoom.canZoomOut)
            .accessibilityIdentifier("revision-graph-zoom-out")
            Text(model.zoom.percentText)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 38)
                .accessibilityIdentifier("revision-graph-zoom-level")
            Button {
                model.zoomIn()
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .help("拡大（⌘+）")
            .keyboardShortcut("+", modifiers: .command)
            .disabled(!model.zoom.canZoomIn)
            .accessibilityIdentifier("revision-graph-zoom-in")
        }
    }

    /// 保存先を選んで、図を PNG で書く。
    private func saveImage() {
        guard let data = model.pngData() else {
            HistoryAlerts.showError(title: tr("図を画像にできませんでした"), text: tr("画像の作成に失敗しました。"))
            return
        }
        guard let url = PanelChooser.chooseSaveLocation(
            suggestedName: "\(model.repositoryName)-revision-graph.png", title: tr("図を画像として保存")
        ) else { return }
        do {
            try data.write(to: url, options: .atomic)
            Log.host.notice("revision graph saved as image")
        } catch {
            HistoryAlerts.showError(title: tr("画像を保存できませんでした"), text: String(describing: error))
        }
    }
}

/// 左: 節点の並び。行の間に隙間を入れず、図の線が行の境目でつながるようにする（履歴画面と同じ描き方）。
private struct RevisionGraphPane: View {
    @Bindable var model: RevisionGraphWindowModel
    let onSwitch: (String) -> Void
    let onCreateBranch: (Commit) -> Void

    var body: some View {
        let graphWidth = LogLayout.graphWidth(columnCount: model.graph.layout.columnCount)
        VStack(spacing: 0) {
            RevisionGraphColumnHeader(graphWidth: graphWidth * CGFloat(model.zoom.scale), scale: CGFloat(model.zoom.scale))
            Divider()
            content(graphWidth: graphWidth)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder
    private func content(graphWidth: CGFloat) -> some View {
        if let errorText = model.errorText {
            ErrorTextView(text: errorText)
        } else if model.isLoading && model.rows.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.rows.isEmpty {
            Text("コミットはまだありません。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        RevisionGraphRowView(
                            row: row, graphWidth: graphWidth, isSelected: model.selection.contains(row.id),
                            scale: CGFloat(model.zoom.scale)
                        )
                        .onTapGesture {
                            // ⌘ を押しながらのクリックは、選択に加える（2 つ選んで比べるため）。
                            model.click(row.id, extending: NSEvent.modifierFlags.contains(.command))
                        }
                        .contextMenu {
                            Button("ここへ Switch...") { onSwitch(row.node.commit.hash) }
                                .accessibilityIdentifier("revision-graph-menu-switch")
                            Button("ここからブランチを作成...") { onCreateBranch(row.node.commit) }
                                .accessibilityIdentifier("revision-graph-menu-create-branch")
                        }
                    }
                }
            }
            .accessibilityIdentifier("revision-graph-list")
        }
    }
}

private struct RevisionGraphColumnHeader: View {
    /// 倍率を掛けたあとの図の幅。
    let graphWidth: CGFloat
    var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 0) {
            Text(graphWidth > 16 ? tr("図") : "")
                .frame(width: graphWidth, alignment: .center)
            Text("参照とメッセージ")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("省略")
                .frame(width: 64 * scale, alignment: .trailing)
                .padding(.trailing, 10)
            Text("日時")
                .frame(width: LogLayout.dateWidth * scale, alignment: .leading)
            Text("ハッシュ")
                .frame(width: LogLayout.hashWidth * scale, alignment: .leading)
        }
        .font(.system(size: 11 * scale, weight: .medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(height: 22)
        .background(Theme.panel)
    }
}

/// 節点の 1 行。図・参照ラベル・件名・親側までに省いたコミットの数・日時・ハッシュ。
private struct RevisionGraphRowView: View {
    let row: RevisionGraphRow
    /// 倍率を掛ける前の図の幅。
    let graphWidth: CGFloat
    let isSelected: Bool
    /// 拡大縮小の倍率。図の間隔と文字の大きさに掛ける。
    var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 0) {
            LogGraphCell(row: row.graph, width: graphWidth, scale: scale)
            // 参照ラベルが列より長いときも行全体を押し広げない（図・日時・ハッシュの列がずれないよう、はみ出した分は切る）。
            // ラベルは省略記号つきで縮め（全文はツールチップ）、件名には最低限の幅を残す。
            LogMessageCell(
                subject: row.node.commit.subject, refs: row.refs, textColor: primaryColor, subjectMinWidth: 120 * scale
            )
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
            Text(hiddenText)
                .foregroundStyle(secondaryColor)
                .monospacedDigit()
                .frame(width: 64 * scale, alignment: .trailing)
                .padding(.trailing, 10)
                .help("1 番目の親の側の節点までに省いたコミットの数")
            Text(row.dateText)
                .foregroundStyle(secondaryColor)
                .lineLimit(1)
                .frame(width: LogLayout.dateWidth * scale, alignment: .leading)
            Text(row.node.commit.shortHash)
                .font(.system(size: 12 * scale, design: .monospaced))
                .foregroundStyle(secondaryColor)
                .lineLimit(1)
                .frame(width: LogLayout.hashWidth * scale, alignment: .leading)
        }
        .font(.system(size: 12 * scale))
        .frame(height: LogLayout.rowHeight * scale)
        .background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("revision-graph-node-\(row.node.commit.shortHash)")
    }

    private var hiddenText: String {
        guard let hidden = row.node.edges.first?.hiddenCommitCount, hidden > 0 else { return "" }
        return tr("\(count: hidden) 件")
    }

    private var primaryColor: Color {
        isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color(nsColor: .labelColor)
    }

    private var secondaryColor: Color {
        isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color(nsColor: .secondaryLabelColor)
    }
}

/// 右: 選んだ節点の詳細と、差分・ログ・ファイルを見る操作。
private struct RevisionGraphDetailPane: View {
    @Bindable var model: RevisionGraphWindowModel
    let onShowCommit: (String) -> Void
    let onCompare: (String, String) -> Void
    let onShowLog: (String) -> Void
    let onBrowse: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let nodes = model.selectedNodes
                    if nodes.isEmpty {
                        Text("節点をクリックすると、ここに詳しい内容が出ます。⌘ を押しながらクリックすると 2 つまで選べ、2 つの間の差分を見られます。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(nodes) { node in
                        RevisionGraphNodeDetail(node: node, graph: model.graph)
                        if node.id != nodes.last?.id { Divider() }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            actions
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var actions: some View {
        let nodes = model.selectedNodes
        return HStack(spacing: 8) {
            if let pair = model.comparison {
                Button("2 つの差分を見る") { onCompare(pair.base, pair.target) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("revision-graph-compare")
            } else if let node = nodes.first, nodes.count == 1 {
                Button("このコミットの変更") { onShowCommit(node.commit.hash) }
                    .accessibilityIdentifier("revision-graph-show-commit")
                Button("ログを開く") { onShowLog(model.revisionName(for: node)) }
                    .accessibilityIdentifier("revision-graph-show-log")
                Button("ファイルを見る") { onBrowse(node.commit.hash) }
                    .accessibilityIdentifier("revision-graph-browse")
            }
            Spacer(minLength: 0)
            if !nodes.isEmpty {
                Button("選択を解除") { model.clearSelection() }
                    .accessibilityIdentifier("revision-graph-clear-selection")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}

/// 節点 1 つの詳細。コミットの情報、節点にした理由、親側の節点への辺。
private struct RevisionGraphNodeDetail: View {
    let node: RevisionGraphNode
    let graph: RevisionGraph

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !node.commit.refs.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(LogDisplay.orderedRefs(node.commit.refs).enumerated()), id: \.offset) { _, ref in
                        RefLabel(ref: ref)
                    }
                }
            }
            CommitInfoCard(commit: node.commit, large: false)
            Text(reasonText)
                .accessibilityIdentifier("revision-graph-node-reason")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            if !node.edges.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("親側の節点").font(.system(size: 11, weight: .semibold))
                    ForEach(node.edges, id: \.parent) { edge in
                        Text(edgeText(edge))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private var reasonText: String {
        let order: [RevisionGraphNode.Reason] = [.referenced, .branchPoint, .mergePoint, .root, .tip]
        let names = order.filter(node.reasons.contains).map { reason -> String in
            switch reason {
            case .referenced: return tr("参照あり")
            case .branchPoint: return tr("分岐点")
            case .mergePoint: return tr("合流点")
            case .root: return tr("最初のコミット")
            case .tip: return tr("先端")
            }
        }
        return tr("節点の理由: ") + names.joined(separator: tr("・"))
    }

    private func edgeText(_ edge: RevisionGraphEdge) -> String {
        let short = graph.node(edge.parent)?.commit.shortHash ?? String(edge.parent.prefix(8))
        return edge.hiddenCommitCount == 0 ? tr("\(short)（直接の親）") : tr("\(short)（途中 \(edge.hiddenCommitCount) 件を省略）")
    }
}
