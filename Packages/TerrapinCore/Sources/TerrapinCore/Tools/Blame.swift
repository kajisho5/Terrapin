import Foundation

/// blame の結果の 1 行。
public struct BlameLine: Equatable, Sendable {
    /// 現在のファイルでの行番号（1 始まり）。
    public let lineNumber: Int
    /// 行の本文（改行は含まない）。
    public let text: String
    /// この行を最後に変えたコミット。まだコミットされていない行は 0 だけの文字列。
    public let commit: String
    public let authorName: String
    /// 山括弧は外してある。
    public let authorEmail: String
    public let authorDate: Date
    public let summary: String
    /// その行があったときのファイル名（リネームやコピーを辿ったときは、いまの名前と違う）。
    public let originalPath: String
    /// そのコミットの時点での行番号。
    public let originalLineNumber: Int
    /// 履歴の端（これより先は辿っていない）のコミットか。
    public let isBoundary: Bool

    /// まだコミットされていない行（作業ツリーでの変更）か。
    public var isUncommitted: Bool {
        !commit.isEmpty && commit.allSatisfy { $0 == "0" }
    }

    public init(
        lineNumber: Int, text: String, commit: String, authorName: String, authorEmail: String,
        authorDate: Date, summary: String, originalPath: String, originalLineNumber: Int, isBoundary: Bool = false
    ) {
        self.lineNumber = lineNumber
        self.text = text
        self.commit = commit
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.authorDate = authorDate
        self.summary = summary
        self.originalPath = originalPath
        self.originalLineNumber = originalLineNumber
        self.isBoundary = isBoundary
    }
}

public struct BlameParseError: Error, Equatable, Sendable {
    /// 読めなかった行（長いときは先頭だけ）。
    public let line: String
    public let reason: String

    public init(line: String, reason: String) {
        self.line = String(line.prefix(120))
        self.reason = reason
    }
}

/// `git blame --porcelain` / `--line-porcelain` の出力を読む。
public enum BlameParser {
    private struct Meta {
        var values: [String: String] = [:]
        var isBoundary = false
    }

    public static func parse(_ data: Data) throws -> [BlameLine] {
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        // 末尾の改行の後ろにできる空の要素を捨てる（本文の行は必ず先頭にタブが付くので、空の行は本物ではない）。
        if lines.last?.isEmpty == true { lines.removeLast() }

        // `--porcelain` は同じコミットの情報を最初の 1 回しか出さない。2 回目以降の見出しは
        // ハッシュと行番号だけなので、コミットごとに覚えておいて補う。`--line-porcelain` は毎回出るので上書きされる。
        var known: [String: Meta] = [:]
        var result: [BlameLine] = []
        var index = 0
        while index < lines.count {
            let headerText = decode(lines[index])
            index += 1
            let header = try parseHeader(headerText)

            var meta = Meta()
            var content: String?
            while index < lines.count {
                let raw = lines[index]
                index += 1
                if raw.first == 0x09 {
                    content = decode(raw.dropFirst())
                    break
                }
                let text = decode(raw)
                if text == "boundary" {
                    meta.isBoundary = true
                } else if let space = text.firstIndex(of: " ") {
                    meta.values[String(text[..<space])] = String(text[text.index(after: space)...])
                } else {
                    meta.values[text] = ""
                }
            }
            guard let body = content else {
                throw BlameParseError(line: headerText, reason: tr("本文の行がありません"))
            }

            var merged = known[header.hash] ?? Meta()
            for (key, value) in meta.values { merged.values[key] = value }
            if meta.isBoundary { merged.isBoundary = true }
            known[header.hash] = merged

            guard let author = merged.values["author"],
                  let mail = merged.values["author-mail"],
                  let time = merged.values["author-time"].flatMap(TimeInterval.init),
                  let summary = merged.values["summary"],
                  let filename = merged.values["filename"]
            else {
                throw BlameParseError(line: headerText, reason: tr("コミットの情報が足りません"))
            }
            result.append(BlameLine(
                lineNumber: header.finalLine, text: body, commit: header.hash,
                authorName: author, authorEmail: stripBrackets(mail),
                authorDate: Date(timeIntervalSince1970: time), summary: summary,
                originalPath: filename, originalLineNumber: header.originalLine,
                isBoundary: merged.isBoundary
            ))
        }
        return result
    }

    private static func parseHeader(_ text: String) throws -> (hash: String, originalLine: Int, finalLine: Int) {
        let parts = text.split(separator: " ")
        guard parts.count >= 3, parts.count <= 4,
              parts[0].count == 40 || parts[0].count == 64,
              parts[0].allSatisfy({ $0.isHexDigit }),
              let original = Int(parts[1]), let final = Int(parts[2])
        else {
            throw BlameParseError(line: text, reason: tr("見出しの行を読めません"))
        }
        return (String(parts[0]), original, final)
    }

    private static func stripBrackets(_ mail: String) -> String {
        var value = mail
        if value.hasPrefix("<") { value.removeFirst() }
        if value.hasSuffix(">") { value.removeLast() }
        return value
    }

    private static func decode<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        String(decoding: Array(bytes), as: UTF8.self)
    }
}

/// blame の取り方の指定。
public struct BlameOptions: Equatable, Sendable {
    /// この時点のファイルを調べる（コミット名・ブランチ名・タグ名）。nil は作業ツリー
    /// （コミットしていない変更も「まだコミットされていない行」として出る）。
    public var revision: String?
    /// 空白の違いだけの変更を無視する（`-w`）。
    public var ignoreWhitespace: Bool
    /// 同じファイル内で移動した行を元のコミットまで辿る（`-M`）。
    public var detectMovedLines: Bool
    /// 別のファイルからコピーされた行を元のコミットまで辿る（`-C`）。
    public var detectCopiedLines: Bool

    public init(
        revision: String? = nil, ignoreWhitespace: Bool = false,
        detectMovedLines: Bool = false, detectCopiedLines: Bool = false
    ) {
        self.revision = revision
        self.ignoreWhitespace = ignoreWhitespace
        self.detectMovedLines = detectMovedLines
        self.detectCopiedLines = detectCopiedLines
    }
}

public struct BlameService: Sendable {
    private let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// ファイルの各行について、最後に変えたコミットと作者を返す。
    /// - Parameter path: リポジトリの最上位からの相対パス。
    public func blame(root: String, path: String, options: BlameOptions = BlameOptions()) async throws -> [BlameLine] {
        _ = try ToolsSupport.requirePath(path, label: tr("ファイルのパス"))
        var arguments = ["blame", "--line-porcelain"]
        if options.ignoreWhitespace { arguments.append("-w") }
        if options.detectMovedLines { arguments.append("-M") }
        if options.detectCopiedLines { arguments.append("-C") }
        if let revision = options.revision {
            arguments.append(try ToolsSupport.requireRevision(revision, label: tr("コミット")))
        }
        arguments += ["--", path]
        let result = try await runner.run(arguments, in: root, readOnly: true)
        return try BlameParser.parse(result.stdout)
    }
}
