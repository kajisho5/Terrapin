import AppKit
import SwiftUI
import TerrapinCore

/// 履歴の表の寸法。見出しと行で同じ値を使う。
enum LogLayout {
    static let rowHeight: CGFloat = 24
    static let graphColumnWidth: CGFloat = 12
    static let graphPadding: CGFloat = 6
    static let graphMaxWidth: CGFloat = 160
    static let authorWidth: CGFloat = 140
    static let dateWidth: CGFloat = 120
    static let hashWidth: CGFloat = 76
    static let issueWidth: CGFloat = 90
    /// 図を出さないときの左の余白。
    static let leadingInset: CGFloat = 10

    static func graphWidth(columnCount: Int) -> CGFloat {
        CGFloat(LogDisplay.graphWidth(
            columnCount: columnCount, columnWidth: Double(graphColumnWidth), padding: Double(graphPadding),
            maxWidth: Double(graphMaxWidth)
        ))
    }
}

/// 枝分かれ図と参照ラベルの色。
enum LogColors {
    /// レーンの色。macOS 標準の色なので、ライト・ダークのどちらでも見える明るさに切り替わる。
    /// 黄は HEAD の印だけに使うので、線には使わない（7 番目は Theme の茶）。
    static let lanes: [Color] = [
        Color(nsColor: .systemBlue),
        Color(nsColor: .systemOrange),
        Color(nsColor: .systemGreen),
        Color(nsColor: .systemPink),
        Color(nsColor: .systemPurple),
        Color(nsColor: .systemTeal),
        Theme.graphLaneBrown,
        Color(nsColor: .systemRed),
    ]

    static func lane(_ lane: Int) -> Color {
        lanes[LogDisplay.colorIndex(lane: lane, paletteCount: lanes.count)]
    }

    static func ref(_ style: RefLabelStyle) -> Color {
        switch style {
        case .head: return Theme.head
        case .currentBranch: return Color(nsColor: .systemGreen)
        case .localBranch: return Color(nsColor: .systemGreen)
        case .remoteBranch: return Color(nsColor: .systemPurple)
        case .tag: return Color(nsColor: .systemOrange)
        case .other: return Color(nsColor: .systemGray)
        }
    }
}

/// 表の見出し。
struct LogColumnHeader: View {
    let graphWidth: CGFloat
    /// 出す列（作者・日時・ハッシュ・課題番号）。
    var columns = LogColumnVisibility()
    /// 課題番号の列を出すか（bugtraq の設定があるときだけ true にする）。
    var showsIssue = false

    var body: some View {
        HStack(spacing: 0) {
            GraphColumnTitle(width: graphWidth)
            Text("メッセージ")
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsIssue {
                Text(LogColumn.issue.title)
                    .frame(width: LogLayout.issueWidth, alignment: .leading)
                    .accessibilityIdentifier("log-column-issue")
            }
            if columns.isShown(.author) {
                Text(LogColumn.author.title)
                    .frame(width: LogLayout.authorWidth, alignment: .leading)
                    .accessibilityIdentifier("log-column-author")
            }
            if columns.isShown(.date) {
                Text(LogColumn.date.title)
                    .frame(width: LogLayout.dateWidth, alignment: .leading)
                    .accessibilityIdentifier("log-column-date")
            }
            if columns.isShown(.hash) {
                Text(LogColumn.hash.title)
                    .frame(width: LogLayout.hashWidth, alignment: .leading)
                    .accessibilityIdentifier("log-column-hash")
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(height: 22)
        .background(Theme.panel)
    }
}

/// 表の見出しのうち、図の列の見出し。線が 1〜2 本の図の列は 24〜36 しか無く、英語の「Graph」（11pt で約 31）を
/// 入れると隣の「Message」とくっついて見える。左右に 4 ずつの間を取って収まるときだけ文字を出し、収まらなければ
/// 枝分かれの記号（約 12）、それも収まらなければ何も出さない。日本語の「図」（約 11 + 8）は、線が 1 本の列（24）にも収まる。
struct GraphColumnTitle: View {
    let width: CGFloat

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(tr("図"))
                .padding(.horizontal, 4)
            Image(systemName: "arrow.triangle.branch")
                .padding(.horizontal, 4)
                .accessibilityLabel(tr("図"))
            Color.clear
                .frame(width: 0, height: 0)
        }
        .frame(width: width, alignment: .center)
    }
}

/// 履歴の 1 行。
struct LogRowView: View {
    let row: LogRow
    let graphWidth: CGFloat
    let isSelected: Bool
    /// 一覧にキーボードの焦点があるか（選択の色を強くする）。
    let isFocused: Bool
    /// ⌘ クリックで、比べる相手に選んだ行か（選択より弱い色で示す）。
    var isMarked = false
    var columns = LogColumnVisibility()
    var showsIssue = false

    var body: some View {
        HStack(spacing: 0) {
            graphCell
            // 参照ラベルが列より長いときも行全体を押し広げない（右の列がずれないよう、はみ出した分は切る）。
            LogMessageCell(subject: row.commit.subject, refs: row.refs, textColor: primaryColor)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
            if showsIssue {
                Text(LogDisplay.issueText(row.issues))
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: LogLayout.issueWidth, alignment: .leading)
                    .accessibilityIdentifier("log-row-issue-\(row.id)")
            }
            if columns.isShown(.author) {
                Text(row.commit.authorName)
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: LogLayout.authorWidth, alignment: .leading)
            }
            if columns.isShown(.date) {
                Text(row.dateText)
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                    .frame(width: LogLayout.dateWidth, alignment: .leading)
            }
            if columns.isShown(.hash) {
                hashCell
            }
        }
        .font(.system(size: 12))
        .frame(height: LogLayout.rowHeight)
        .background(background)
        .contentShape(Rectangle())
    }

    private var hashCell: some View {
        HStack(spacing: 3) {
            Text(row.commit.shortHash)
                .font(Theme.monospaced)
                .foregroundStyle(secondaryColor)
                .lineLimit(1)
            if isMarked {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(secondaryColor)
                    .help("比較の相手に選んでいます")
                    .accessibilityIdentifier("log-row-marked")
            }
        }
        .frame(width: LogLayout.hashWidth, alignment: .leading)
    }

    @ViewBuilder
    private var graphCell: some View {
        if let graph = row.graph {
            LogGraphCell(row: graph, width: graphWidth)
        } else {
            Color.clear.frame(width: graphWidth, height: LogLayout.rowHeight)
        }
    }

    private var emphasized: Bool { isSelected && isFocused }

    private var primaryColor: Color {
        emphasized ? Color(nsColor: .alternateSelectedControlTextColor) : Color(nsColor: .labelColor)
    }

    private var secondaryColor: Color {
        emphasized ? Color(nsColor: .alternateSelectedControlTextColor) : Color(nsColor: .secondaryLabelColor)
    }

    private var background: Color {
        if !isSelected {
            return isMarked ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : Color.clear
        }
        return isFocused
            ? Color(nsColor: .selectedContentBackgroundColor)
            : Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
    }
}

/// 件名と、その前に並べる参照ラベル。
struct LogMessageCell: View {
    let subject: String
    let refs: [CommitRef]
    let textColor: Color
    /// 件名に最低限残す幅。指定すると、参照ラベルが列に収まらないときにラベルの方を省略記号つきで縮める
    /// （リビジョングラフ。指定しなければ、ラベルは縮めず件名の方を省く）。
    var subjectMinWidth: CGFloat?

    var body: some View {
        HStack(spacing: 4) {
            if let subjectMinWidth {
                // HStack は優先度（layoutPriority）の高い子から幅を配り、そのとき低い子の最小の幅を先に取っておく。
                // ラベルを優先度 1、件名を最小幅つきの優先度 0 にして、件名に subjectMinWidth を残し、ラベルは残りに収める。
                HStack(spacing: 4) {
                    ForEach(Array(refs.enumerated()), id: \.offset) { _, ref in
                        RefLabel(ref: ref, shrinks: true)
                    }
                }
                .layoutPriority(1)
                Text(subject)
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: subjectMinWidth, maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(Array(refs.enumerated()), id: \.offset) { _, ref in
                    RefLabel(ref: ref)
                }
                Text(subject)
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.trailing, 8)
    }
}

/// ブランチ・タグ・HEAD の小さなラベル。
struct RefLabel: View {
    let ref: CommitRef
    /// 幅が足りないとき、名前を省略記号つきで縮める（縮めたときも全文はツールチップに出す）。
    var shrinks = false

    var body: some View {
        let style = LogDisplay.style(ref)
        let color = LogColors.ref(style)
        let strong = style == .head || style == .currentBranch
        // HEAD は黄の地に墨の文字（アイコン・ロゴと同じ約束）。明るい地でも形が分かるよう、縁も墨にする（ロゴの i の点と同じ）。
        let isHead = style == .head
        Text(ref.name)
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(isHead ? Theme.onHead : strong ? Color.white : color)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(strong ? color : color.opacity(0.16), in: RoundedRectangle(cornerRadius: 3))
            .overlay {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(isHead ? Theme.onHead.opacity(0.6) : color.opacity(0.6), lineWidth: 1)
            }
            .fixedSize(horizontal: !shrinks, vertical: true)
            .help(shrinks ? tr("\(ref.name)（\(helpText(style))）") : helpText(style))
    }

    private func helpText(_ style: RefLabelStyle) -> String {
        switch style {
        case .head: return tr("HEAD（今いる場所）")
        case .currentBranch: return tr("現在のブランチ")
        case .localBranch: return tr("ローカルブランチ", context: "1 つ")
        case .remoteBranch: return tr("リモートブランチ", context: "1 つ")
        case .tag: return tr("タグ", context: "1 つ")
        case .other: return tr("参照")
        }
    }
}

/// 枝分かれ図の 1 行。行の上端・丸の中心・下端をつないで描く。
struct LogGraphCell: View {
    let row: GraphRow
    /// 倍率を掛ける前の幅。
    let width: CGFloat
    /// 拡大縮小の倍率（リビジョングラフの拡大縮小）。線の太さ・丸・間隔をまとめて大きくする。
    var scale: CGFloat = 1

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: scale, y: scale)
            LogGraphPainter.draw(row, in: &context, size: CGSize(width: size.width / scale, height: size.height / scale))
        }
        .frame(width: width * scale, height: LogLayout.rowHeight * scale)
        .clipped()
    }
}

enum LogGraphPainter {
    static let lineWidth: CGFloat = 1.6
    static let dotRadius: CGFloat = 3.5

    static func x(_ column: Int) -> CGFloat {
        LogLayout.graphPadding + CGFloat(column) * LogLayout.graphColumnWidth + LogLayout.graphColumnWidth / 2
    }

    static func draw(_ row: GraphRow, in context: inout GraphicsContext, size: CGSize) {
        let middle = size.height / 2
        let bottom = size.height

        // 通り抜ける線（上端 → 下端）。
        for edge in row.passing {
            var path = Path()
            let from = CGPoint(x: x(edge.fromColumn), y: 0)
            let to = CGPoint(x: x(edge.toColumn), y: bottom)
            path.move(to: from)
            if edge.fromColumn == edge.toColumn {
                path.addLine(to: to)
            } else {
                path.addCurve(
                    to: to,
                    control1: CGPoint(x: from.x, y: middle),
                    control2: CGPoint(x: to.x, y: middle)
                )
            }
            context.stroke(path, with: .color(LogColors.lane(edge.lane)), lineWidth: lineWidth)
        }

        let center = CGPoint(x: x(row.column), y: middle)

        // 子から入ってくる線（上端 → 丸）。
        for edge in row.incoming {
            var path = Path()
            let from = CGPoint(x: x(edge.fromColumn), y: 0)
            path.move(to: from)
            if edge.fromColumn == row.column {
                path.addLine(to: center)
            } else {
                path.addQuadCurve(to: center, control: CGPoint(x: from.x, y: middle))
            }
            context.stroke(path, with: .color(LogColors.lane(edge.lane)), lineWidth: lineWidth)
        }

        // 親へ出ていく線（丸 → 下端）。
        for edge in row.outgoing {
            var path = Path()
            let to = CGPoint(x: x(edge.toColumn), y: bottom)
            path.move(to: center)
            if edge.toColumn == row.column {
                path.addLine(to: to)
            } else {
                path.addQuadCurve(to: to, control: CGPoint(x: to.x, y: middle))
            }
            context.stroke(path, with: .color(LogColors.lane(edge.lane)), lineWidth: lineWidth)
        }

        // コミットの丸。マージ（親が 2 つ以上）は中を抜いて見分けやすくする。
        let dot = CGRect(x: center.x - dotRadius, y: center.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
        let color = LogColors.lane(row.lane)
        if row.outgoing.count > 1 {
            context.fill(Path(ellipseIn: dot), with: .color(Color(nsColor: .textBackgroundColor)))
            context.stroke(Path(ellipseIn: dot), with: .color(color), lineWidth: lineWidth)
        } else {
            context.fill(Path(ellipseIn: dot), with: .color(color))
        }
    }
}
