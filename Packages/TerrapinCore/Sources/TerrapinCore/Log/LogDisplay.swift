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
    /// ファイルの中の、この行の範囲の履歴だけに絞る（`git log -L`）。nil はファイル全体。フォルダには使えない。
    public let lineRange: LogLineRange?

    public init(path: String, isFolder: Bool, lineRange: LogLineRange? = nil) {
        self.path = path
        self.isFolder = isFolder
        self.lineRange = isFolder ? nil : lineRange
    }

    /// 画面に出す書き方。行の範囲があれば `パス:12-20`。
    public var displayText: String {
        lineRange.map { path + ":" + $0.displayText } ?? path
    }
}

/// 履歴画面の検索の対象。
public enum LogSearchField: String, CaseIterable, Hashable, Sendable {
    case message
    case author
    /// コミットのハッシュ（短くてもよい）。そのコミット 1 件だけを出す。
    case hash
    /// 変更したファイルのパスの一部。
    case path
    /// 変更の中身: その文字の数が増えた・減ったコミット（`git log -S`）。行を動かしただけでは当たらない。
    case addedOrRemovedText
    /// 変更の中身: 追加・削除した行が正規表現に当たるコミット（`git log -G`）。文字の数が変わらなくても当たる。
    case changedLines

    /// 変更の中身（差分）を探すか。大きなリポジトリでは時間がかかる。
    public var searchesContent: Bool {
        self == .addedOrRemovedText || self == .changedLines
    }
}

/// 履歴画面の絞り込み（検索欄とは別に、組み合わせて使う）。
public struct LogFilter: Hashable, Sendable {
    /// 作者の名前かメールアドレスの一部。空なら絞り込まない。
    public var author: String
    /// この日（0 時から）以降。nil は絞り込みなし。
    public var startDay: Date?
    /// この日（23:59:59 まで）以前。nil は絞り込みなし。
    public var endDay: Date?
    public var hidesMerges: Bool
    public var firstParentOnly: Bool

    public init(
        author: String = "", startDay: Date? = nil, endDay: Date? = nil, hidesMerges: Bool = false,
        firstParentOnly: Bool = false
    ) {
        self.author = author
        self.startDay = startDay
        self.endDay = endDay
        self.hidesMerges = hidesMerges
        self.firstParentOnly = firstParentOnly
    }

    /// 何か 1 つでも絞り込んでいるか。
    public var isActive: Bool {
        !author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || startDay != nil || endDay != nil
            || hidesMerges || firstParentOnly
    }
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

    /// 日付だけ（年月日）。統計の週の見出しなどに使う。
    public static func dayText(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        format(date, template: "yMMMd", locale: locale, timeZone: timeZone)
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
    /// - Parameters:
    ///   - pathFilter: 履歴を絞るファイルまたはフォルダ。nil はリポジトリ全体。指定しているときは
    ///     「変更パス」の検索をしない（git にはパスの指定を両方とも満たすものに絞る方法が無いため。画面でも選ばせない）。
    ///   - filter: 作者・期間・マージ・最初の親の絞り込み。
    ///   - calendar: 期間の「日」の区切りを決める（テストで固定できるように引数で受け取る）。
    ///   - matching: メッセージ・作者の検索語の解釈。既定は文字どおり。
    ///   - ignoresCase: 大文字小文字を区別しないか。既定は区別しない。
    public static func query(
        scope: LogScopeChoice, searchText: String, searchField: LogSearchField, pageSize: Int, skip: Int,
        pathFilter: LogPathFilter? = nil, filter: LogFilter = LogFilter(), calendar: Calendar = .current,
        matching: LogSearchMatching = .fixedStrings, ignoresCase: Bool = true
    ) -> LogQuery {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var query = LogQuery(
            scope: scope.queryScope, maxCount: pageSize, skip: skip, searchMatching: matching, ignoresCase: ignoresCase
        )
        if let pathFilter {
            query.path = pathFilter.path
            query.followsRenames = !pathFilter.isFolder
            query.lineRange = pathFilter.lineRange
        }
        let tracesLines = query.lineRange != nil
        let author = filter.author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !author.isEmpty { query.authorSearch = author }
        let range = dayRange(start: filter.startDay, end: filter.endDay, calendar: calendar)
        query.since = range.since
        query.until = range.until
        query.excludesMerges = filter.hidesMerges
        query.firstParentOnly = filter.firstParentOnly
        if !trimmed.isEmpty {
            switch searchField {
            case .message:
                query.messageSearch = trimmed
            case .author:
                // 絞り込みの作者と両方あるときは、検索欄の文字を使う（git の --author は 1 つだけ渡す）。
                query.authorSearch = trimmed
            case .hash where tracesLines, .addedOrRemovedText where tracesLines, .changedLines where tracesLines:
                // 行の範囲の履歴では使えない検索（`isAvailable(_:pathFilter:)`）。画面でも選べなくしてある。
                break
            case .hash:
                // そのコミットを起点に、そのコミットだけを出す。表示範囲は使わない。
                query.scope = .ref(trimmed)
                query.noWalk = true
                // 履歴が動いても 1 件しか無いので、続きは読まない。
                query.skip = 0
            case .path:
                if pathFilter == nil { query.pathSearch = trimmed }
            case .addedOrRemovedText:
                query.contentSearch = trimmed
                query.contentSearchKind = .occurrences
            case .changedLines:
                query.contentSearch = trimmed
                query.contentSearchKind = .changedLines
            }
        }
        return query
    }

    /// その検索の対象を、この絞り込みの履歴で使えるか。
    /// - パスで絞った履歴では、変更パスの検索は使えない（git はパスの指定を「どれかに当たる」で組み合わせる）。
    /// - 行の範囲の履歴（`git log -L`）では、パスの指定を一緒に渡せず（公式:「You may not give any pathspec limiters」）、
    ///   起点のコミットに範囲の行が要るのでハッシュでの検索（起点を変える）も使えない。変更の中身の検索（`-S` / `-G`）との
    ///   組み合わせは Git 2.54 から（それより前では正しく絞られない）なので、使わせない。
    public static func isAvailable(_ field: LogSearchField, pathFilter: LogPathFilter?) -> Bool {
        guard let pathFilter else { return true }
        switch field {
        case .message, .author: return true
        case .path: return false
        case .hash, .addedOrRemovedText, .changedLines: return pathFilter.lineRange == nil
        }
    }

    /// 期間の開始日・終了日を、git に渡す日時にする。開始日はその日の 0 時、終了日はその日の最後の秒。
    /// 開始日が終了日より後なら、入れ替えずにそのまま渡す（git は何も返さない）。
    public static func dayRange(start: Date?, end: Date?, calendar: Calendar = .current) -> (since: Date?, until: Date?) {
        let since = start.map { calendar.startOfDay(for: $0) }
        let until = end.flatMap { day -> Date? in
            let startOfDay = calendar.startOfDay(for: day)
            return calendar.date(byAdding: .day, value: 1, to: startOfDay).map { $0.addingTimeInterval(-1) }
        }
        return (since, until)
    }

    /// 検索欄の文字が、検索の対象に対して使えない理由。使えるなら nil。
    public static func searchProblem(_ searchText: String, field: LogSearchField) -> String? {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard field == .hash, !trimmed.isEmpty else { return nil }
        if trimmed.count < 4 { return tr("ハッシュは 4 文字以上で入力してください。") }
        if !trimmed.allSatisfy({ $0.isHexDigit }) { return tr("ハッシュは 0〜9 と a〜f の文字で入力してください。") }
        return nil
    }

    /// 作者とコミッターが別の人か（名前かメールアドレスが違う）。
    public static func committerDiffers(_ commit: Commit, _ detail: CommitDetail) -> Bool {
        commit.authorName != detail.committerName || commit.authorEmail != detail.committerEmail
    }

    /// 作者の日時とコミットの日時が違うか（rebase や cherry-pick で作り直したコミットなど）。秒の単位で比べる。
    public static func commitDateDiffers(_ commit: Commit, _ detail: CommitDetail) -> Bool {
        Int64(commit.authorDate.timeIntervalSince1970) != Int64(detail.committerDate.timeIntervalSince1970)
    }

    /// 2 つ選んだコミットの比べ方。一覧の下にある（古い）ほうを元、上にある（新しい）ほうを先にする。
    /// - Parameters:
    ///   - first: 1 つ目のハッシュと、一覧での位置。
    ///   - second: 2 つ目のハッシュと、一覧での位置。
    public static func comparisonOrder(
        _ first: (hash: String, index: Int), _ second: (hash: String, index: Int)
    ) -> (base: String, target: String) {
        first.index > second.index ? (first.hash, second.hash) : (second.hash, first.hash)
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

    /// 表示範囲のメニューの見出しに出す、ブランチやタグの名前の長さの上限（半角の文字数。全角は 2 と数える）。
    /// 見出しは名前の幅に合わせて広がるので、長い名前で上の帯が窓からはみ出さないよう、ここで中間を省略する。
    /// 18 は、窓の最小の幅（640）で、見出しが約 180 ポイントに収まる長さ。
    public static let scopeTitleLimit = 18

    /// 表示範囲のメニューの見出しに出す名前。一覧にあるブランチはその短い名前、それ以外（タグ・ハッシュなど）は `shortRevision`。
    public static func scopeBranchTitle(_ fullName: String, branches: BranchList) -> String {
        (branches.local + branches.remote).first { $0.fullName == fullName }?.name ?? shortRevision(fullName)
    }

    /// 長い名前の中間を「…」に置き換えて、幅を `limit`（半角の文字数。全角は 2）以内にする。短ければそのまま返す。
    /// 先頭と末尾を同じくらい残す（ブランチ名は `feature/` などの分類と、末尾の言葉の両方で見分けるため）。
    public static func shortenedInMiddle(_ text: String, limit: Int) -> String {
        let widths = text.map(columns(of:))
        guard widths.reduce(0, +) > limit, limit >= 3 else { return text }
        // 「…」に 1 を使い、残りを先頭と末尾に分ける（奇数のときは先頭を 1 多くする）。
        let budget = limit - 1
        let characters = Array(text)
        var head = 0
        var used = 0
        while head < characters.count, used + widths[head] <= (budget + 1) / 2 {
            used += widths[head]
            head += 1
        }
        var tail = characters.count
        used = 0
        while tail > head, used + widths[tail - 1] <= budget / 2 {
            used += widths[tail - 1]
            tail -= 1
        }
        return String(characters[..<head]) + "…" + String(characters[tail...])
    }

    /// 文字の幅（半角を 1 として）。漢字・かな・ハングル・全角の記号・絵文字は 2。
    static func columns(of character: Character) -> Int {
        guard let value = character.unicodeScalars.first?.value else { return 1 }
        switch value {
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F,
             0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F300...0x1FAFF, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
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
