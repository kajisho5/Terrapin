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
    static let lanes: [Color] = [
        Color(nsColor: .systemBlue),
        Color(nsColor: .systemOrange),
        Color(nsColor: .systemGreen),
        Color(nsColor: .systemPink),
        Color(nsColor: .systemPurple),
        Color(nsColor: .systemTeal),
        Color(nsColor: .systemYellow),
        Color(nsColor: .systemRed),
    ]

    static func lane(_ lane: Int) -> Color {
        lanes[LogDisplay.colorIndex(lane: lane, paletteCount: lanes.count)]
    }

    static func ref(_ style: RefLabelStyle) -> Color {
        switch style {
        case .head: return Color(nsColor: .systemRed)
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

    var body: some View {
        HStack(spacing: 0) {
            Text(graphWidth > 16 ? "図" : "")
                .frame(width: graphWidth, alignment: .center)
            Text("メッセージ")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("作者")
                .frame(width: LogLayout.authorWidth, alignment: .leading)
            Text("日時")
                .frame(width: LogLayout.dateWidth, alignment: .leading)
            Text("ハッシュ")
                .frame(width: LogLayout.hashWidth, alignment: .leading)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(height: 22)
        .background(Theme.panel)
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

    var body: some View {
        HStack(spacing: 0) {
            graphCell
            LogMessageCell(subject: row.commit.subject, refs: row.refs, textColor: primaryColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.commit.authorName)
                .foregroundStyle(secondaryColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: LogLayout.authorWidth, alignment: .leading)
            Text(row.dateText)
                .foregroundStyle(secondaryColor)
                .lineLimit(1)
                .frame(width: LogLayout.dateWidth, alignment: .leading)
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
        .font(.system(size: 12))
        .frame(height: LogLayout.rowHeight)
        .background(background)
        .contentShape(Rectangle())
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

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(refs.enumerated()), id: \.offset) { _, ref in
                RefLabel(ref: ref)
            }
            Text(subject)
                .foregroundStyle(textColor)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.trailing, 8)
    }
}

/// ブランチ・タグ・HEAD の小さなラベル。
struct RefLabel: View {
    let ref: CommitRef

    var body: some View {
        let style = LogDisplay.style(ref)
        let color = LogColors.ref(style)
        let strong = style == .head || style == .currentBranch
        Text(ref.name)
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(strong ? Color.white : color)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(strong ? color : color.opacity(0.16), in: RoundedRectangle(cornerRadius: 3))
            .overlay {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(color.opacity(0.6), lineWidth: 1)
            }
            .fixedSize()
            .help(helpText(style))
    }

    private func helpText(_ style: RefLabelStyle) -> String {
        switch style {
        case .head: return "HEAD（今いる場所）"
        case .currentBranch: return "現在のブランチ"
        case .localBranch: return "ローカルブランチ"
        case .remoteBranch: return "リモートブランチ"
        case .tag: return "タグ"
        case .other: return "参照"
        }
    }
}

/// 枝分かれ図の 1 行。行の上端・丸の中心・下端をつないで描く。
struct LogGraphCell: View {
    let row: GraphRow
    let width: CGFloat

    var body: some View {
        Canvas { context, size in
            LogGraphPainter.draw(row, in: &context, size: size)
        }
        .frame(width: width, height: LogLayout.rowHeight)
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
