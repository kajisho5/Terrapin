import Foundation

/// 作者 1 人ぶんのコミット数（`git shortlog -sne` の 1 行）。
public struct AuthorCommitCount: Equatable, Sendable {
    public let name: String
    public let email: String
    public let count: Int

    public init(name: String, email: String, count: Int) {
        self.name = name
        self.email = email
        self.count = count
    }
}

/// 1 週間ぶんのコミット数。
public struct WeeklyCommitCount: Equatable, Sendable {
    /// その週の最初の日の 0 時（どの曜日から始まるかは渡したカレンダーが決める）。
    public let weekStart: Date
    public let count: Int

    public init(weekStart: Date, count: Int) {
        self.weekStart = weekStart
        self.count = count
    }
}

/// 履歴の統計の集計（画面に依存しない純粋な関数）。
public enum LogStats {
    /// `git shortlog -sne` の出力を読む。1 行は「空白 件数 タブ 名前 <メール>」。
    /// 並びは git が返した順（件数の多い順）のまま。
    public static func parseShortlog(_ data: Data) throws -> [AuthorCommitCount] {
        var counts: [AuthorCommitCount] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let count = Int(parts[0].trimmingCharacters(in: .whitespaces)) else {
                throw LogParseError(record: String(line))
            }
            let person = String(parts[1])
            // メールアドレスは最後の `<…>`。名前に `<` が入っていても、最後のものを使えば取り違えない。
            if person.hasSuffix(">"), let open = person.range(of: " <", options: .backwards) {
                let name = String(person[..<open.lowerBound])
                let email = String(person[open.upperBound..<person.index(before: person.endIndex)])
                counts.append(AuthorCommitCount(name: name, email: email, count: count))
            } else {
                counts.append(AuthorCommitCount(name: person, email: "", count: count))
            }
        }
        return counts
    }

    /// `git log --format=%at` の出力（1 行に 1 件の秒）を読む。
    public static func parseTimestamps(_ data: Data) throws -> [Date] {
        try String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true).map { line in
            guard let seconds = TimeInterval(line) else { throw LogParseError(record: String(line)) }
            return Date(timeIntervalSince1970: seconds)
        }
    }

    /// 日時を週ごとに数える。最初の週から最後の週まで、コミットの無い週も 0 件として並べる（古い順）。
    /// - Parameter calendar: 週の区切り（始まりの曜日）とタイムゾーンを決める。
    public static func weeklyCounts(_ dates: [Date], calendar: Calendar) -> [WeeklyCommitCount] {
        var buckets: [Date: Int] = [:]
        for date in dates {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { continue }
            buckets[start, default: 0] += 1
        }
        guard let first = buckets.keys.min(), let last = buckets.keys.max() else { return [] }
        var result: [WeeklyCommitCount] = []
        var week = first
        while week <= last {
            result.append(WeeklyCommitCount(weekStart: week, count: buckets[week] ?? 0))
            // 夏時間の切り替えがあっても週の始まりの 0 時にそろえる。
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: week),
                  let nextStart = calendar.dateInterval(of: .weekOfYear, for: next)?.start, nextStart > week
            else { break }
            week = nextStart
        }
        return result
    }

    /// 横棒の長さの割合（0...1）。いちばん多いものを 1 にする。
    public static func barFraction(_ count: Int, maximum: Int) -> Double {
        guard maximum > 0, count > 0 else { return 0 }
        return min(Double(count) / Double(maximum), 1)
    }
}

extension LogService {
    /// `git shortlog` に渡す引数の並び。範囲と絞り込みは `query` のもの（件数の上限と読み飛ばしは使わない）。
    public static func shortlogArguments(_ query: LogQuery) -> [String] {
        ["shortlog", "-sne"] + filterArguments(query) + revisionAndPathArguments(query, explicitHead: true)
    }

    /// 統計の週ごとの集計に使う、作者の日時だけの `git log`。
    public static func timestampArguments(_ query: LogQuery) -> [String] {
        ["log", "--format=%at"] + filterArguments(query) + revisionAndPathArguments(query)
    }

    /// 作者ごとのコミット数（多い順）。コミットがまだ無いときは空。
    public func authorCounts(root: String, query: LogQuery = LogQuery()) async throws -> [AuthorCommitCount] {
        do {
            let result = try await runner.run(Self.shortlogArguments(query), in: root, readOnly: true)
            return try LogStats.parseShortlog(result.stdout)
        } catch let error as GitError {
            if await hasNoCommits(root: root, scope: query.scope) { return [] }
            throw error
        }
    }

    /// 範囲の中のコミットの、作者の日時（新しい順）。コミットがまだ無いときは空。
    public func commitDates(root: String, query: LogQuery = LogQuery()) async throws -> [Date] {
        do {
            let result = try await runner.run(Self.timestampArguments(query), in: root, readOnly: true)
            return try LogStats.parseTimestamps(result.stdout)
        } catch let error as GitError {
            if await hasNoCommits(root: root, scope: query.scope) { return [] }
            throw error
        }
    }
}
