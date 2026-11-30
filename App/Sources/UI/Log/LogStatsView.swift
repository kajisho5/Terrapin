import Observation
import SwiftUI
import TerrapinCore

/// 統計の画面の状態。履歴画面で今出している範囲・条件のコミットを数える。
@Observable
final class LogStatsModel {
    private(set) var authors: [AuthorCommitCount] = []
    /// 新しい週が上。
    private(set) var weeks: [WeeklyCommitCount] = []
    private(set) var isLoading = false
    private(set) var errorText: String?

    let root: String
    /// 数えている範囲の説明（「現在のブランチ」など）。
    let conditionText: String
    private let query: LogQuery
    private let service: LogService
    @ObservationIgnored private var hasStarted = false

    init(root: String, runner: GitRunner, query: LogQuery, conditionText: String) {
        self.root = root
        self.query = query
        self.conditionText = conditionText
        self.service = LogService(runner: runner)
    }

    var totalCount: Int { authors.reduce(0) { $0 + $1.count } }
    var maxAuthorCount: Int { authors.map(\.count).max() ?? 0 }
    var maxWeekCount: Int { weeks.map(\.count).max() ?? 0 }

    @MainActor
    func startIfNeeded() async {
        guard !hasStarted else { return }
        hasStarted = true
        await load()
    }

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        do {
            let counted = try await service.authorCounts(root: root, query: query)
            let dates = try await service.commitDates(root: root, query: query)
            authors = counted
            weeks = LogStats.weeklyCounts(dates, calendar: .current).reversed()
        } catch {
            authors = []
            weeks = []
            errorText = LogWindowModel.message(for: error)
        }
        isLoading = false
    }
}

/// 統計の画面（履歴画面のボタンから開く）。作者ごと・週ごとのコミット数を横棒で出す。
struct LogStatsView: View {
    @Bindable var model: LogStatsModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 420, idealHeight: 560)
        .task { await model.startIfNeeded() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("統計")
                .font(.system(size: 14, weight: .semibold))
            Text(tr("\(model.conditionText)のコミットを数えています。"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        if let errorText = model.errorText {
            ErrorTextView(text: errorText)
        } else if model.isLoading && model.authors.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.authors.isEmpty {
            Text("数えるコミットがありません。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HSplitView {
                section(title: tr("作者ごと（\(model.authors.count) 人）")) {
                    ForEach(Array(model.authors.enumerated()), id: \.offset) { _, author in
                        LogStatsBarRow(
                            label: author.name, help: author.email.isEmpty ? author.name : author.name + " <" + author.email + ">",
                            count: author.count, maximum: model.maxAuthorCount
                        )
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("log-stats-author-\(author.name)")
                    }
                }
                .accessibilityIdentifier("log-stats-authors")
                .frame(minWidth: 260)
                section(title: tr("週ごと（\(model.weeks.count) 週）")) {
                    ForEach(model.weeks, id: \.weekStart) { week in
                        LogStatsBarRow(
                            label: tr("\(LogDisplay.dayText(week.weekStart)) の週"), help: nil,
                            count: week.count, maximum: model.maxWeekCount
                        )
                    }
                }
                .accessibilityIdentifier("log-stats-weeks")
                .frame(minWidth: 260)
            }
        }
    }

    private func section<Rows: View>(title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .background(Theme.panel)
            Divider()
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    rows()
                }
                .padding(.vertical, 4)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(tr("合計 \(model.totalCount) 件"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            if model.isLoading {
                ProgressView().controlSize(.small)
            }
            Button {
                Task { await model.load() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("数え直す")
            .disabled(model.isLoading)
            .accessibilityIdentifier("log-stats-reload")
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("log-stats-close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}

/// 名前・横棒・件数の 1 行。横棒は矩形をいちばん多いものに対する割合の長さで描く。
struct LogStatsBarRow: View {
    let label: String
    let help: String?
    let count: Int
    let maximum: Int

    static let labelWidth: CGFloat = 130
    static let barWidth: CGFloat = 150

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: Self.labelWidth, alignment: .leading)
                .help(help ?? label)
            // 列が狭いとき（シートの既定の幅）も件数が列の外へ押し出されないよう、横棒のほうを縮める。
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Theme.separator.opacity(0.35))
                    Rectangle()
                        .fill(Color(nsColor: .systemBlue))
                        .frame(width: geometry.size.width * CGFloat(LogStats.barFraction(count, maximum: maximum)))
                }
            }
            .frame(minWidth: 40, maxWidth: Self.barWidth)
            .frame(height: 10)
            Text("\(count)")
                .font(Theme.monospaced)
                .foregroundStyle(.secondary)
                .frame(minWidth: 32, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: 22)
    }
}
