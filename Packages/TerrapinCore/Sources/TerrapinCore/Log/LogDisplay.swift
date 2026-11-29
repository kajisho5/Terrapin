import Foundation

/// 履歴画面で表示範囲として選べるもの。
public enum LogScopeChoice: Hashable, Sendable {
    /// 現在のブランチ（HEAD）。
    case current
    /// すべてのブランチ。
    case all
    /// 特定のブランチ（ローカル・リモートの短い名前）。
    case branch(String)

    public var queryScope: LogQuery.Scope {
        switch self {
        case .current: return .head
        case .all: return .all
        case .branch(let name): return .ref(name)
        }
    }
}

/// 履歴画面を、あるファイルまたはフォルダの履歴に絞るときの指定。
public struct LogPathFilter: Hashable, Sendable {
    /// リポジトリの最上位からの相対パス。
    public let path: String
    /// フォルダか。ファイルのときだけリネーム前まで辿る（`--follow` は 1 つのファイルにしか使えない）。
    public let isFolder: Bool

    public init(path: String, isFolder: Bool) {
        self.path = path
        self.isFolder = isFolder
    }
}

/// 履歴画面の検索の対象。
public enum LogSearchField: String, CaseIterable, Hashable, Sendable {
    case message
    case author
}

/// 参照ラベルの見た目の種類（色分け用）。
public enum RefLabelStyle: Equatable, Sendable {
    case head
    case currentBranch
    case localBranch
    case remoteBranch
    case tag
    case other
}

/// 履歴画面の表示用の計算（画面に依存しない純粋な関数）。
public enum LogDisplay {
    // MARK: - 日時

    /// 一覧に出す日時。今日なら時刻だけ、今年なら月日と時刻、それ以外は年月日。
    /// - Parameters:
    ///   - now: 「今」。テストで固定できるように引数で受け取る。
    ///   - locale: 月日・年月日の書き方を決めるロケール。時刻はロケールによらず「HH:mm」。
    public static func listDate(_ date: Date, now: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let time = fixedFormat(date, pattern: "HH:mm", timeZone: timeZone)
        if calendar.isDate(date, inSameDayAs: now) {
            return time
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return format(date, template: "MMMd", locale: locale, timeZone: timeZone) + " " + time
        }
        return format(date, template: "yMMMd", locale: locale, timeZone: timeZone)
    }

    /// 詳細欄に出す日時（年月日と秒までの時刻）。
    public static func fullDate(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        format(date, template: "yMMMd", locale: locale, timeZone: timeZone) + " "
            + fixedFormat(date, pattern: "HH:mm:ss", timeZone: timeZone)
    }

    /// ロケールに左右されない書式（時刻はどのロケールでも 2 桁の 24 時間制にそろえる）。
    private static func fixedFormat(_ date: Date, pattern: String, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    private static func format(_ date: Date, template: String, locale: Locale, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    // MARK: - 参照ラベル

    /// 参照ラベルの並び順。HEAD → 現在のブランチ → ローカル → リモート → タグ → その他。
    /// 同じ種類の中では元の順（git が返した順）を保つ。
    public static func orderedRefs(_ refs: [CommitRef]) -> [CommitRef] {
        refs.enumerated()
            .sorted { lhs, rhs in
                let left = rank(style(lhs.element))
                let right = rank(style(rhs.element))
                return left != right ? left < right : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    public static func style(_ ref: CommitRef) -> RefLabelStyle {
        switch ref.kind {
        case .head: return .head
        case .localBranch: return ref.isCurrent ? .currentBranch : .localBranch
        case .remoteBranch: return .remoteBranch
        case .tag: return .tag
        case .other: return .other
        }
    }

    private static func rank(_ style: RefLabelStyle) -> Int {
        switch style {
        case .head: return 0
        case .currentBranch: return 1
        case .localBranch: return 2
        case .remoteBranch: return 3
        case .tag: return 4
        case .other: return 5
        }
    }

    // MARK: - 枝分かれ図

    /// 図の列全体の幅。`columnCount` 列ぶん（最低 1 列）に左右の余白を足し、`maxWidth` で切る。
    public static func graphWidth(columnCount: Int, columnWidth: Double, padding: Double, maxWidth: Double) -> Double {
        let natural = Double(max(columnCount, 1)) * columnWidth + padding * 2
        return min(natural, maxWidth)
    }

    /// レーン番号から色の番号（0 ..< paletteCount）を決める。
    public static func colorIndex(lane: Int, paletteCount: Int) -> Int {
        guard paletteCount > 0 else { return 0 }
        let remainder = lane % paletteCount
        return remainder < 0 ? remainder + paletteCount : remainder
    }

    // MARK: - 変更ファイル

    /// 変更ファイルの状態の印（git の `--name-status` と同じ 1 文字）。
    public static func statusMark(_ status: ChangedFile.Status) -> String {
        switch status {
        case .added: return "A"
        case .modified: return "M"
        case .deleted: return "D"
        case .renamed: return "R"
        case .copied: return "C"
        case .typeChanged: return "T"
        }
    }

    // MARK: - 問い合わせ

    /// 画面の状態から `LogQuery` を作る。検索語は前後の空白を除き、空なら絞り込まない。
    /// - Parameter pathFilter: 履歴を絞るファイルまたはフォルダ。nil はリポジトリ全体。
    public static func query(
        scope: LogScopeChoice, searchText: String, searchField: LogSearchField, pageSize: Int, skip: Int,
        pathFilter: LogPathFilter? = nil
    ) -> LogQuery {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var query = LogQuery(scope: scope.queryScope, maxCount: pageSize, skip: skip)
        if let pathFilter {
            query.path = pathFilter.path
            query.followsRenames = !pathFilter.isFolder
        }
        if !trimmed.isEmpty {
            switch searchField {
            case .message: query.messageSearch = trimmed
            case .author: query.authorSearch = trimmed
            }
        }
        return query
    }

    /// 表示範囲の選択肢（現在のブランチ・すべて・ブランチ一覧）に無い参照で開いたときの、選択肢に足す名前。
    /// タグ・ハッシュ・一覧に無い参照のときに短い名前を返し、選択肢にあるものは nil。
    /// 選択肢はブランチの完全な名前で並べるので、短い名前（`main`）で開いたときも足す側になる。
    /// - Parameter branches: 表示範囲の選択肢に並べているブランチ。
    public static func extraScopeTitle(_ scope: LogScopeChoice, branches: BranchList) -> String? {
        guard case .branch(let name) = scope else { return nil }
        let listed = branches.local + branches.remote
        if listed.contains(where: { $0.fullName == name }) { return nil }
        return shortRevision(name)
    }

    /// 参照やコミットの、画面に出す短い名前。`refs/heads/`・`refs/remotes/`・`refs/tags/` を外し、
    /// 完全なハッシュは先頭 8 文字にする。それ以外（`HEAD~2` など）はそのまま。
    public static func shortRevision(_ name: String) -> String {
        for prefix in ["refs/heads/", "refs/remotes/", "refs/tags/"] where name.hasPrefix(prefix) {
            return String(name.dropFirst(prefix.count))
        }
        let isFullHash = (name.count == 40 || name.count == 64) && name.allSatisfy(\.isHexDigit)
        return isFullHash ? String(name.prefix(8)) : name
    }

    /// 検索で絞り込んでいるか（このときは親が抜けるので図を出さない）。
    public static func isFiltering(searchText: String) -> Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 読み込んだ続きのページを後ろにつなぐ。読み込みのあいだに履歴が動いて同じコミットがまた来たら、2 回目は捨てる。
    public static func appendingPage(_ existing: [Commit], _ page: [Commit]) -> [Commit] {
        var seen = Set(existing.map(\.hash))
        var result = existing
        for commit in page where seen.insert(commit.hash).inserted {
            result.append(commit)
        }
        return result
    }

    /// 一覧の `index` 行目が見えたときに続きを読むべきか。
    /// - Parameters:
    ///   - hasMore: 前回のページが満杯だった（まだ続きがありそう）か。
    ///   - threshold: 末尾から何行手前で読み始めるか。
    public static func shouldLoadMore(visibleIndex index: Int, count: Int, hasMore: Bool, threshold: Int = 20) -> Bool {
        hasMore && count > 0 && index >= count - threshold
    }

    /// 詳細欄に出すメッセージ全文（件名と本文を空行でつなぐ）。
    public static func fullMessage(_ commit: Commit) -> String {
        commit.body.isEmpty ? commit.subject : commit.subject + "\n\n" + commit.body
    }
}
