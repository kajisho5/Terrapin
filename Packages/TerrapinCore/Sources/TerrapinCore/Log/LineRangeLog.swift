import Foundation

/// ファイルの行の範囲（1 始まり、両端を含む）。`git log -L<開始>,<終了>:<ファイル>` に渡す。
public struct LogLineRange: Hashable, Sendable {
    public let start: Int
    public let end: Int

    /// 開始が 1 より小さい・終了が開始より前のときは nil。
    public init?(start: Int, end: Int) {
        guard start >= 1, end >= start else { return nil }
        self.start = start
        self.end = end
    }

    /// 行の数。
    public var count: Int { end - start + 1 }

    /// 画面に出す書き方（`12-20`。1 行だけなら `12`）。
    public var displayText: String {
        start == end ? String(start) : "\(start)-\(end)"
    }
}

/// 行の範囲の履歴の 1 ページ。
public struct LineRangeLogPage: Equatable, Sendable {
    public let commits: [Commit]
    /// コミットのハッシュ → そのコミットでの、範囲の中の変更だけのパッチ（`diff --git` から始まる文字）。
    /// git が何も出さなかったコミットは入らない。
    public let patches: [String: String]

    public init(commits: [Commit], patches: [String: String]) {
        self.commits = commits
        self.patches = patches
    }
}

/// `git log -L` の出力を読む。
///
/// `-L` はパッチを伴う（https://git-scm.com/docs/git-log 「Implies --patch」）。コミットの項目とパッチを取り違えないよう、
/// 書式の前後に NUL を置いて（`format`）、`-z` は付けずに読む。出力は「NUL 項目 NUL … 項目 NUL パッチ」の繰り返しになり、
/// NUL で切ると、先頭の 1 個（空）のあとは `LogParser.fieldCount` 個の項目とパッチ 1 個が 1 件になる。
/// メッセージにも作者名にも NUL は入れられず、パッチの中のバイナリのファイルは git が中身を出さないので、区切りと取り違えない。
public enum LineRangeLogParser {
    public static let format = "%x00" + LogParser.format + "%x00"

    /// `git log` に付ける出力まわりの引数（`LogParser.outputArguments` の代わり）。
    /// 色と外部の差分プログラムは、利用者の設定によらず使わせない（出力を読むため）。
    public static let outputArguments = ["--decorate=full", "--format=" + format, "--no-color", "--no-ext-diff"]

    public static func parse(_ data: Data) throws -> LineRangeLogPage {
        let chunks = data.split(separator: 0, omittingEmptySubsequences: false)
        // コミットが 1 件も無いときは何も出ない。
        if chunks.count == 1, isBlank(chunks[0]) { return LineRangeLogPage(commits: [], patches: [:]) }
        let recordSize = LogParser.fieldCount + 1
        guard let first = chunks.first, isBlank(first), (chunks.count - 1) % recordSize == 0 else {
            throw LogParseError(record: String(decoding: data.prefix(120), as: UTF8.self))
        }
        var header = Data()
        var patchTexts: [String] = []
        var index = 1
        while index < chunks.count {
            for field in chunks[index..<(index + LogParser.fieldCount)] {
                header.append(contentsOf: field)
                header.append(0)
            }
            patchTexts.append(String(decoding: chunks[index + LogParser.fieldCount], as: UTF8.self))
            index += recordSize
        }
        let commits = try LogParser.parse(header)
        guard commits.count == patchTexts.count else {
            throw LogParseError(record: String(decoding: data.prefix(120), as: UTF8.self))
        }
        var patches: [String: String] = [:]
        for (commit, text) in zip(commits, patchTexts) {
            // git は書式の行とパッチの間、コミットどうしの間に空行を置く。パッチの中身の行は必ず 1 文字以上あるので、前後の改行は捨ててよい。
            let trimmed = text.trimmingCharacters(in: .newlines)
            if !trimmed.isEmpty { patches[commit.hash] = trimmed + "\n" }
        }
        return LineRangeLogPage(commits: commits, patches: patches)
    }

    private static func isBlank(_ chunk: Data.SubSequence) -> Bool {
        chunk.allSatisfy { $0 == 0x0A || $0 == 0x0D }
    }
}

/// `git diff -U0` の 1 つの変更のかたまりの、行の位置と数。
public struct LineChangeSpan: Equatable, Sendable {
    public let oldStart: Int
    public let oldCount: Int
    public let newStart: Int
    public let newCount: Int

    public init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int) {
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
    }
}

/// 作業ツリーのファイルの行番号を、HEAD のファイルの行番号に直す。
///
/// `git log -L` の行番号は、起点のコミットのファイルでの番号（公式:「<start> and <end> … must exist in the starting revision」）。
/// 作業ツリーにコミットしていない変更があると、画面（作業ツリーの Blame）の行番号は HEAD とずれるので、そのまま渡すと別の行を辿る。
public enum LineRangeMapping {
    /// `git diff -U0` の出力から、`@@ -a,b +c,d @@` の行を拾う。数を省いた書き方（`-a`）は 1 行。
    public static func changeSpans(inDiff text: String) -> [LineChangeSpan] {
        var spans: [LineChangeSpan] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) where line.hasPrefix("@@ -") {
            let parts = line.dropFirst(4).split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count >= 2, parts[1].hasPrefix("+"),
                  let old = position(parts[0]), let new = position(parts[1].dropFirst())
            else { continue }
            spans.append(LineChangeSpan(oldStart: old.start, oldCount: old.count, newStart: new.start, newCount: new.count))
        }
        return spans
    }

    private static func position(_ text: Substring) -> (start: Int, count: Int)? {
        let numbers = text.split(separator: ",", omittingEmptySubsequences: false)
        guard let first = numbers.first, let start = Int(first) else { return nil }
        if numbers.count == 1 { return (start, 1) }
        guard numbers.count == 2, let count = Int(numbers[1]) else { return nil }
        return (start, count)
    }

    /// 作業ツリーでの範囲を、HEAD での範囲に直す。
    /// - Parameter spans: HEAD から作業ツリーへの変更（`git diff -U0 HEAD -- <ファイル>`）。上から順。
    /// - Returns: 範囲の中にコミットしていない変更（追加・書き換え・削除）があるときは nil（HEAD に同じ範囲が無い）。
    public static func committedRange(for range: LogLineRange, spans: [LineChangeSpan]) -> LogLineRange? {
        var offset = 0
        for span in spans {
            if span.newCount == 0 {
                // 削除だけ。作業ツリーでは `newStart` 行目のすぐ後ろで消えている。
                if span.newStart < range.start {
                    offset += span.oldCount
                } else if span.newStart < range.end {
                    return nil
                } else {
                    break
                }
            } else {
                let newEnd = span.newStart + span.newCount - 1
                if newEnd < range.start {
                    offset += span.oldCount - span.newCount
                } else if span.newStart > range.end {
                    break
                } else {
                    return nil
                }
            }
        }
        return LogLineRange(start: range.start + offset, end: range.end + offset)
    }
}

extension LogService {
    static func workingTreeChangeArguments(path: String) -> [String] {
        // `[` や `*` を含むファイル名を、パターンではなく名前そのものとして扱わせる。
        ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "-U0", "HEAD", "--", ":(literal)" + path]
    }

    /// 行の範囲の履歴の 1 ページ（コミットと、範囲の中の変更だけのパッチ）。`query.lineRange` と `query.path` が要る。
    /// コミットがまだ 1 件も無いときは、エラーにせず空を返す（`commits(root:query:)` と同じ）。
    public func lineRangePage(root: String, query: LogQuery) async throws -> LineRangeLogPage {
        let result: GitCommandResult
        do {
            result = try await runner.run(Self.logArguments(query), in: root, readOnly: true)
        } catch let error as GitError {
            if await hasNoCommits(root: root, scope: query.scope) { return LineRangeLogPage(commits: [], patches: [:]) }
            throw error
        }
        return try LineRangeLogParser.parse(result.stdout)
    }

    /// 作業ツリーのファイルで選んだ行の範囲を、HEAD での範囲に直す（`LineRangeMapping`）。
    /// - Returns: 範囲の中にコミットしていない変更があるときは nil。
    public func committedLineRange(root: String, path: String, range: LogLineRange) async throws -> LogLineRange? {
        let result = try await runner.run(Self.workingTreeChangeArguments(path: path), in: root, readOnly: true)
        let spans = LineRangeMapping.changeSpans(inDiff: String(decoding: result.stdout, as: UTF8.self))
        return LineRangeMapping.committedRange(for: range, spans: spans)
    }
}
