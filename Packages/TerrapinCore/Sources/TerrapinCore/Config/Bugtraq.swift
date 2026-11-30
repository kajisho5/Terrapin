import Foundation

/// メッセージ中で見つけた課題番号 1 件。
public struct BugtraqIssueReference: Equatable, Sendable {
    /// 課題番号の文字列。
    public let id: String
    /// メッセージ内の範囲。`Character` 単位（`Array(message)` の添字と同じ数え方）。
    public let range: Range<Int>
    /// 開く URL。`bugtraq.url` が未設定なら nil。アプリは課題管理システムへ通信せず、URL を作るだけ。
    public let url: URL?

    public init(id: String, range: Range<Int>, url: URL?) {
        self.id = id
        self.range = range
        self.url = url
    }
}

/// 課題管理システムとの連携設定（TortoiseGit / TortoiseSVN の bugtraq と同じキー）。
public struct BugtraqConfig: Equatable, Sendable {
    public static let placeholder = "%BUGID%"
    /// 正規表現の長さの上限。リポジトリが持ち込む設定なので、極端に長いものは設定の誤りとして拒否する。
    static let maximumPatternLength = 1000

    /// `bugtraq.url`。`%BUGID%` を課題番号に置き換えて開く。
    public var url: String?
    /// `bugtraq.message`。`%BUGID%` を含む書式（例: `Issue: %BUGID%`）。
    public var message: String?
    /// `bugtraq.label`。入力欄の名前。
    public var label: String?
    /// `bugtraq.number`。課題番号が数字だけか（既定 true）。
    public var number: Bool
    /// `bugtraq.append`。メッセージの末尾に足すか（既定 true。false なら先頭）。
    public var append: Bool
    /// `bugtraq.logregex`。1 行または改行区切りの 2 行。
    public var logRegex: String?
    /// `bugtraq.warnifnoissue`。課題番号が無いとき警告するか（既定 false）。
    public var warnIfNoIssue: Bool

    public init(
        url: String? = nil, message: String? = nil, label: String? = nil, number: Bool = true,
        append: Bool = true, logRegex: String? = nil, warnIfNoIssue: Bool = false
    ) {
        self.url = url
        self.message = message
        self.label = label
        self.number = number
        self.append = append
        self.logRegex = logRegex
        self.warnIfNoIssue = warnIfNoIssue
    }

    /// 課題番号の検出または入力欄を使える設定か。
    public var isEnabled: Bool { message != nil || logRegex != nil }

    /// git 設定とファイル（`.tgitconfig`）の項目から組み立てる。同じキーが両方にあれば git 設定を優先する。
    /// 同じキーが複数あれば後ろのもの（git が後から読むもの）を使う。
    /// - Throws: 真偽値として読めない値があるとき `GitConfigError.invalidValue`。
    public init(gitEntries: [GitConfigEntry], fileEntries: [GitConfigEntry]) throws {
        func find(_ name: String) -> (key: String, value: String?)? {
            let key = "bugtraq." + name
            if let entry = gitEntries.last(where: { $0.key.lowercased() == key }) { return (key, entry.value) }
            if let entry = fileEntries.last(where: { $0.key.lowercased() == key }) { return (key, entry.value) }
            return nil
        }
        func text(_ name: String) -> String? {
            guard let value = find(name)?.value, !value.isEmpty else { return nil }
            return value
        }
        func flag(_ name: String, default fallback: Bool) throws -> Bool {
            guard let found = find(name) else { return fallback }
            guard let parsed = GitConfigBool.parse(found.value) else {
                throw GitConfigError.invalidValue(key: found.key, reason: tr("真偽値として読めない: \(found.value ?? "")"))
            }
            return parsed
        }
        self.init(
            url: text("url"), message: text("message"), label: text("label"),
            number: try flag("number", default: true), append: try flag("append", default: true),
            logRegex: text("logregex"), warnIfNoIssue: try flag("warnifnoissue", default: false)
        )
    }

    // MARK: 検出

    /// メッセージ中の課題番号を探す。`bugtraq.logregex` と `bugtraq.message` の両方を使う。
    /// 範囲が重なったときは logregex の結果を優先し、結果は先頭からの順に並べる。
    /// 正規表現は行頭・行末（`^` `$`）を各行で判定する。
    /// - Throws: 正規表現や URL の設定が不正なとき（握りつぶさない）。
    public func detectIssues(in text: String) throws -> [BugtraqIssueReference] {
        let source = NSString(string: text)
        var accepted: [NSRange] = []
        var found: [(range: NSRange, id: String)] = []

        func accept(_ ranges: [NSRange]) {
            for range in ranges where !accepted.contains(where: { NSIntersectionRange($0, range).length > 0 || $0 == range }) {
                accepted.append(range)
                found.append((range, source.substring(with: range)))
            }
        }

        if let logRegex {
            accept(try logRegexRanges(logRegex, in: source))
        }
        if let message, message.contains(Self.placeholder) {
            accept(try messageRanges(template: message, in: source))
        }

        return try found.sorted { $0.range.location < $1.range.location }.map { item in
            guard let swiftRange = Range(item.range, in: text) else {
                throw GitConfigError.malformedOutput(tr("正規表現の範囲を文字の範囲に直せない"))
            }
            let lower = text.distance(from: text.startIndex, to: swiftRange.lowerBound)
            let upper = text.distance(from: text.startIndex, to: swiftRange.upperBound)
            return BugtraqIssueReference(id: item.id, range: lower..<upper, url: try issueURL(for: item.id))
        }
    }

    /// `bugtraq.url` の `%BUGID%` を課題番号に置き換えた URL。url が未設定なら nil。
    /// 番号は URL に安全な文字以外をパーセントエンコードする。リポジトリが持ち込む設定なので、
    /// http / https 以外（file: やアプリ独自のスキーム）は開かせずエラーにする。
    public func issueURL(for id: String) throws -> URL? {
        guard let template = url else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
        let text = template.replacingOccurrences(of: Self.placeholder, with: encoded)
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else {
            throw GitConfigError.invalidBugtraqURL(template)
        }
        return url
    }

    // MARK: 入力欄の番号をメッセージへ

    /// 入力欄の課題番号を `bugtraq.message` の書式にしてメッセージへ足す。
    /// `append` が true なら末尾（直前の改行を 1 つに整えて次の行へ）、false なら先頭の行に。
    /// - Throws: message が未設定、`bugtraq.number` が true なのに数字（とカンマ）以外、など。
    public func appendingIssue(_ issue: String, to commitMessage: String) throws -> String {
        guard let template = message, template.contains(Self.placeholder) else {
            throw GitConfigError.bugtraqMessageUnusable(tr("bugtraq.message が未設定、または \(Self.placeholder) を含まない"))
        }
        let id = issue.trimmingCharacters(in: .whitespaces)
        if id.isEmpty || id.contains("\n") || id.contains("\r") {
            throw GitConfigError.invalidIssueNumber(issue)
        }
        if number {
            let items = id.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard items.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy { ("0"..."9").contains($0) } }) else {
                throw GitConfigError.invalidIssueNumber(issue)
            }
        }
        let line = template.replacingOccurrences(of: Self.placeholder, with: id)
        if append {
            var body = commitMessage
            while body.hasSuffix("\n") || body.hasSuffix("\r\n") { body.removeLast() }
            return body.isEmpty ? line : body + "\n" + line
        }
        return commitMessage.isEmpty ? line : line + "\n" + commitMessage
    }

    /// Commit 画面に課題番号の入力欄を出すか（`bugtraq.message` に `%BUGID%` があるとき）。
    public var acceptsIssueInput: Bool { message?.contains(Self.placeholder) == true }

    /// コミットするメッセージ。入力欄の課題番号を `appendingIssue` で足す。
    /// 番号が空なら元のまま。同じ書式の行（`Issue: 12` など）が既にあれば足さない
    /// （Amend で直前のメッセージを使うときなどに、二重に付かないように）。
    /// - Throws: `appendingIssue` と同じ（番号の形が合わない、message が使えない）。
    public func messageForCommit(issue: String, message commitMessage: String) throws -> String {
        let id = issue.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { return commitMessage }
        let combined = try appendingIssue(id, to: commitMessage)
        // appendingIssue が通ったので message は %BUGID% を含む。
        let line = (message ?? "").replacingOccurrences(of: Self.placeholder, with: id)
        let existing = CommitMessageCleanup.lines(of: commitMessage).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if existing.contains(line.trimmingCharacters(in: .whitespaces)) { return commitMessage }
        return combined
    }

    /// コミットの前に「課題番号がありません」と確かめるべきか。
    /// `bugtraq.warnifnoissue` が真で、入力欄が空で、メッセージの中にも課題番号が見つからないとき true。
    /// - Throws: 正規表現や URL の設定が不正なとき（`detectIssues` と同じ）。
    public func shouldWarnMissingIssue(issue: String, message commitMessage: String) throws -> Bool {
        guard warnIfNoIssue, issue.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return try detectIssues(in: commitMessage).isEmpty
    }

    /// 入力欄の課題番号（カンマ区切りで複数可）を、開く URL つきで返す。空の項目は飛ばす。
    /// - Throws: `bugtraq.url` が不正なとき（`issueURL` と同じ）。
    public func issuesFromInput(_ issue: String) throws -> [BugtraqIssueReference] {
        var references: [BugtraqIssueReference] = []
        var offset = 0
        for piece in issue.split(separator: ",", omittingEmptySubsequences: false) {
            let length = piece.count
            defer { offset += length + 1 }
            let id = piece.trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty else { continue }
            references.append(BugtraqIssueReference(id: id, range: offset..<(offset + length), url: try issueURL(for: id)))
        }
        return references
    }

    // MARK: 内部

    /// logregex の 1 行目（または 2 行）から、課題番号の範囲を求める。
    /// 1 行だけのときは正規表現のグループ（無ければ一致全体）が番号。
    /// 2 行のときは 1 つ目で範囲を絞り、2 つ目の一致（グループがあればそれ）が番号。
    private func logRegexRanges(_ value: String, in source: NSString) throws -> [NSRange] {
        let lines = value.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        guard (1...2).contains(lines.count), lines.allSatisfy({ !$0.isEmpty }) else {
            throw GitConfigError.invalidBugtraqLogRegexLines(count: lines.count)
        }
        let first = try Self.compile(lines[0], key: "bugtraq.logregex")
        let whole = NSRange(location: 0, length: source.length)
        if lines.count == 1 {
            return first.matches(in: source as String, range: whole).flatMap(Self.idRanges)
        }
        let second = try Self.compile(lines[1], key: "bugtraq.logregex")
        var ranges: [NSRange] = []
        for outer in first.matches(in: source as String, range: whole) where outer.range.length > 0 {
            for inner in second.matches(in: source as String, range: outer.range) {
                ranges += Self.idRanges(inner)
            }
        }
        return ranges
    }

    /// `bugtraq.message`（`Issue: %BUGID%` など）の形に合う箇所から番号の範囲を求める。
    /// 番号はカンマ区切りで複数並んでよい。`number` が true なら数字だけ。
    private func messageRanges(template: String, in source: NSString) throws -> [NSRange] {
        let parts = template.components(separatedBy: Self.placeholder)
        let prefix = parts[0]
        let suffix = parts.dropFirst().joined(separator: Self.placeholder)
        let item = number ? #"\d+"# : #"[^\s,]+"#
        let pattern = NSRegularExpression.escapedPattern(for: prefix)
            + "(" + item + #"(?:\s*,\s*"# + item + ")*)"
            + NSRegularExpression.escapedPattern(for: suffix)
        let outer = try Self.compile(pattern, key: "bugtraq.message")
        let itemRegex = try Self.compile(item, key: "bugtraq.message")
        var ranges: [NSRange] = []
        for match in outer.matches(in: source as String, range: NSRange(location: 0, length: source.length)) {
            let group = match.range(at: 1)
            guard group.location != NSNotFound else { continue }
            for piece in itemRegex.matches(in: source as String, range: group) where piece.range.length > 0 {
                ranges.append(piece.range)
            }
        }
        return ranges
    }

    /// 一致 1 件から、番号にあたる範囲を取り出す。グループがあれば（参加したものだけ）各グループ、無ければ一致全体。
    private static func idRanges(_ match: NSTextCheckingResult) -> [NSRange] {
        if match.numberOfRanges <= 1 {
            return match.range.length > 0 ? [match.range] : []
        }
        return (1..<match.numberOfRanges).map { match.range(at: $0) }
            .filter { $0.location != NSNotFound && $0.length > 0 }
    }

    private static func compile(_ pattern: String, key: String) throws -> NSRegularExpression {
        guard pattern.count <= maximumPatternLength else {
            throw GitConfigError.invalidBugtraqRegex(key: key, pattern: String(pattern.prefix(80)) + "…", reason: tr("長すぎる（\(count: maximumPatternLength) 文字まで）"))
        }
        do {
            return try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        } catch {
            throw GitConfigError.invalidBugtraqRegex(key: key, pattern: pattern, reason: error.localizedDescription)
        }
    }
}

extension NSRegularExpression {
    fileprivate func matches(in string: String, range: NSRange) -> [NSTextCheckingResult] {
        matches(in: string, options: [], range: range)
    }
}

extension GitConfigService {
    /// リポジトリ直下の `.tgitconfig`（git 設定と同じ書式）と git 設定の両方から bugtraq の設定を読む。
    /// 両方にあるキーは git 設定を優先する。
    public func bugtraqConfig(repositoryRoot: String) async throws -> BugtraqConfig {
        let gitEntries = try await listAll(in: repositoryRoot).filter { $0.key.hasPrefix("bugtraq.") }

        var fileEntries: [GitConfigEntry] = []
        let filePath = (repositoryRoot as NSString).appendingPathComponent(".tgitconfig")
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: filePath, isDirectory: &isDirectory), !isDirectory.boolValue {
            // `-f` で指定したファイルは include を辿らない。
            let result = try await runner.run(
                ["config", "-f", filePath, "--list", "--show-origin", "--show-scope", "-z"],
                in: repositoryRoot, readOnly: true
            )
            fileEntries = try GitConfigEntry.parseList(result.stdout).filter { $0.key.hasPrefix("bugtraq.") }
        }
        return try BugtraqConfig(gitEntries: gitEntries, fileEntries: fileEntries)
    }
}
