import Foundation

/// 差分として読めなかったときの情報。
public struct DiffParseError: Error, Equatable, Sendable {
    /// 読めなかった行（入力が途中で終わっていたときは、読みかけだったハンクの見出し行）。
    public let line: String

    public init(line: String) {
        self.line = line
    }
}

/// `git diff` / `git show` の unified 形式の出力を読む。
///
/// 前提にしている実行時のオプション: `--no-color`、`--no-ext-diff`、パスの前置きは `a/` と `b/`、
/// `core.quotepath=false`（`GitRunner` が付ける）。マージの結合差分（`diff --cc`）は対象外で、エラーにする。
public enum DiffParser {
    public static func parse(_ text: String) throws -> [FileDiff] {
        try parse(Data(text.utf8))
    }

    /// - Throws: ハンクの見出しや中身が形式どおりでないとき `DiffParseError`。
    public static func parse(_ data: Data) throws -> [FileDiff] {
        // 行の先頭 1 バイトで種類を見分けるので、文字ではなくバイトの並びのまま行に分ける
        //（文字で扱うと、結合文字で始まる行の `+` や、CRLF の `\r` を取り違える）。
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        var files: [FileDiff] = []
        var current: FileBuilder?
        var index = 0

        while index < lines.count {
            let line = lines[index]
            index += 1

            if let rest = strip(line, "diff --git ") {
                if let current { files.append(current.build()) }
                current = FileBuilder(headerPaths: splitHeader(Array(rest)))
                continue
            }
            if hasPrefix(line, "diff --cc ") || hasPrefix(line, "diff --combined ") {
                throw DiffParseError(line: text(line))
            }
            // 最初の `diff --git` より前（`git show` のコミット情報など）は読み飛ばす。
            guard current != nil else { continue }

            if hasPrefix(line, "@@ ") {
                let hunk = try parseHunk(header: line, lines: lines, index: &index)
                current?.hunks.append(hunk)
            } else if let rest = strip(line, "--- ") {
                current?.sawOldFileLine = true
                current?.oldFileLine = filePath(Array(rest), prefix: "a/")
            } else if let rest = strip(line, "+++ ") {
                current?.sawNewFileLine = true
                current?.newFileLine = filePath(Array(rest), prefix: "b/")
            } else if let rest = strip(line, "rename from ") {
                current?.isRename = true
                current?.movedFrom = plainPath(Array(rest))
            } else if let rest = strip(line, "rename to ") {
                current?.isRename = true
                current?.movedTo = plainPath(Array(rest))
            } else if let rest = strip(line, "new file mode ") {
                current?.isNewFile = true
                current?.newMode = text(rest)
                current?.noteMode(rest)
            } else if let rest = strip(line, "deleted file mode ") {
                current?.isDeletedFile = true
                current?.oldMode = text(rest)
                current?.noteMode(rest)
            } else if let rest = strip(line, "old mode ") {
                current?.oldMode = text(rest)
                current?.noteMode(rest)
            } else if let rest = strip(line, "new mode ") {
                current?.newMode = text(rest)
                current?.noteMode(rest)
            } else if let rest = strip(line, "index ") {
                // `index <旧>..<新> <種類>`。種類はファイルの種類が変わらないときだけ付く。
                if let space = rest.lastIndex(of: UInt8(ascii: " ")) { current?.noteMode(rest[(space + 1)...]) }
            } else if hasPrefix(line, "Binary files ") || hasPrefix(line, "GIT binary patch") {
                current?.isBinary = true
            }
            // それ以外（`similarity index ...` など）は表示に使わないので読み飛ばす。
        }
        if let current { files.append(current.build()) }
        return files
    }

    // MARK: - ファイルの見出し

    private struct FileBuilder {
        /// `diff --git` 行から推定したパス。空白入りやリネームでは当てにならないので、最後の手段にする。
        let headerPaths: (old: String, new: String)?
        var sawOldFileLine = false
        var oldFileLine: String?     // `--- /dev/null` なら nil
        var sawNewFileLine = false
        var newFileLine: String?     // `+++ /dev/null` なら nil
        var movedFrom: String?
        var movedTo: String?
        var isRename = false
        var isNewFile = false
        var isDeletedFile = false
        var isBinary = false
        /// どちらかの側がサブモジュール（種類 160000）だった。
        var isSubmodule = false
        var oldMode: String?
        var newMode: String?
        var hunks: [DiffHunk] = []

        /// `new file mode` などに出るファイルの種類を見て、サブモジュールかどうかを覚える。
        mutating func noteMode(_ mode: Data) {
            if mode.elementsEqual("160000".utf8) { isSubmodule = true }
        }

        func build() -> FileDiff {
            let added = isNewFile || (sawOldFileLine && oldFileLine == nil)
            let deleted = isDeletedFile || (sawNewFileLine && newFileLine == nil)
            let oldPath = added ? nil : (oldFileLine ?? movedFrom ?? headerPaths?.old)
            let newPath = deleted ? nil : (newFileLine ?? movedTo ?? headerPaths?.new)
            let kind: FileDiff.Kind
            if isBinary {
                kind = .binary
            } else if added {
                kind = .added
            } else if deleted {
                kind = .deleted
            } else if isRename {
                kind = .renamed
            } else {
                kind = .modified
            }
            return FileDiff(
                oldPath: oldPath, newPath: newPath, kind: kind, hunks: hunks, isSubmodule: isSubmodule,
                oldMode: oldMode, newMode: newMode
            )
        }
    }

    /// `--- a/パス` / `+++ b/パス` の残り部分からパスを取り出す。`/dev/null` は nil。
    private static func filePath(_ rest: [UInt8], prefix: String) -> String? {
        var bytes = rest
        // 空白を含むパスには、git が行末にタブを 1 つ付ける。
        if bytes.last == 0x09 { bytes.removeLast() }
        if bytes == Array("/dev/null".utf8) { return nil }
        if let unquoted = unquote(bytes[...]) { bytes = unquoted.bytes }
        return normalize(dropPrefix(bytes, prefix))
    }

    /// `rename from パス` などの残り部分（前置きなし）からパスを取り出す。
    private static func plainPath(_ rest: [UInt8]) -> String {
        normalize(unquote(rest[...])?.bytes ?? rest)
    }

    /// `diff --git ` の後ろを旧パスと新パスに分ける。分けられなければ nil。
    private static func splitHeader(_ rest: [UInt8]) -> (old: String, new: String)? {
        let space = UInt8(ascii: " ")
        func paths(_ old: [UInt8], _ new: [UInt8]) -> (old: String, new: String) {
            (normalize(dropPrefix(old, "a/")), normalize(dropPrefix(new, "b/")))
        }
        // 1. 旧パスが引用されている: `"a/..." b/...` または `"a/..." "b/..."`
        if let first = unquote(rest[...]) {
            let remainder = rest[first.consumed...]
            guard remainder.first == space else { return nil }
            let second = remainder.dropFirst()
            return paths(first.bytes, unquote(second)?.bytes ?? Array(second))
        }
        // 2. 新パスだけが引用されている: `a/... "b/..."`
        if rest.last == UInt8(ascii: "\""), let start = firstIndex(of: Array(" \"b/".utf8), in: rest),
           let second = unquote(rest[(start + 1)...]), start + 1 + second.consumed == rest.count {
            return paths(Array(rest[..<start]), second.bytes)
        }
        // 3. リネームでなければ両側は同じパスなので、ちょうど半分で分かれる（パスに空白があっても確実）。
        if rest.count >= 5, rest.count % 2 == 1 {
            let half = (rest.count - 1) / 2
            let old = Array(rest[..<half])
            let new = Array(rest[(half + 1)...])
            if rest[half] == space, old.starts(with: "a/".utf8), new.starts(with: "b/".utf8),
               old.dropFirst(2) == new.dropFirst(2) {
                return paths(old, new)
            }
        }
        // 4. 最初の ` b/` で分ける。パスに ` b/` を含むリネームでは外れるが、その場合は
        //    `rename from` / `rename to` 行が必ずあり、そちらを優先して使う。
        if let start = firstIndex(of: Array(" b/".utf8), in: rest) {
            return paths(Array(rest[..<start]), Array(rest[(start + 1)...]))
        }
        return nil
    }

    // MARK: - ハンク

    /// 見出しの行数ぶんだけ中身を読む。行数で終わりを決めるので、本文が `diff --git` や `--- ` に見えても取り違えない。
    private static func parseHunk(header: Data, lines: [Data], index: inout Int) throws -> DiffHunk {
        let headerText = text(header)
        // `@@ -旧開始[,旧行数] +新開始[,新行数] @@[ 見出し]`
        guard let body = strip(header, "@@ -").map({ text($0) }), let close = body.range(of: " @@") else {
            throw DiffParseError(line: headerText)
        }
        let ranges = body[..<close.lowerBound].split(separator: " ")
        guard ranges.count == 2, ranges[1].hasPrefix("+"),
              let old = parseRange(ranges[0]), let new = parseRange(ranges[1].dropFirst()) else {
            throw DiffParseError(line: headerText)
        }
        var heading = String(body[close.upperBound...])
        if heading.unicodeScalars.first == " " { heading = String(String.UnicodeScalarView(heading.unicodeScalars.dropFirst())) }

        var result: [DiffLine] = []
        var oldNumber = old.start
        var newNumber = new.start
        var oldRemaining = old.count
        var newRemaining = new.count
        while oldRemaining > 0 || newRemaining > 0 {
            guard index < lines.count else { throw DiffParseError(line: headerText) }
            let line = lines[index]
            index += 1
            let content = text(line.dropFirst())
            // 行末の空白を落とす道具を通った差分では、空の文脈行が完全な空行になっていることがある。
            switch line.first ?? UInt8(ascii: " ") {
            case UInt8(ascii: " "):
                guard oldRemaining > 0, newRemaining > 0 else { throw DiffParseError(line: text(line)) }
                result.append(DiffLine(kind: .context, oldNumber: oldNumber, newNumber: newNumber, text: content))
                oldNumber += 1
                newNumber += 1
                oldRemaining -= 1
                newRemaining -= 1
            case UInt8(ascii: "-"):
                guard oldRemaining > 0 else { throw DiffParseError(line: text(line)) }
                result.append(DiffLine(kind: .deleted, oldNumber: oldNumber, newNumber: nil, text: content))
                oldNumber += 1
                oldRemaining -= 1
            case UInt8(ascii: "+"):
                guard newRemaining > 0 else { throw DiffParseError(line: text(line)) }
                result.append(DiffLine(kind: .added, oldNumber: nil, newNumber: newNumber, text: content))
                newNumber += 1
                newRemaining -= 1
            case UInt8(ascii: "\\"):
                try markNoNewline(&result, marker: line)
            default:
                throw DiffParseError(line: text(line))
            }
        }
        // 最後の行に付く「\ No newline at end of file」は、行数を数え終わったあとに来る。
        if index < lines.count, lines[index].first == UInt8(ascii: "\\") {
            try markNoNewline(&result, marker: lines[index])
            index += 1
        }
        return DiffHunk(
            oldStart: old.start, oldCount: old.count, newStart: new.start, newCount: new.count,
            heading: heading, lines: result
        )
    }

    /// 「\ No newline at end of file」は直前の行についての注記なので、行としては残さず直前の行に印を付ける。
    /// （文面は git の表示言語で変わるため、先頭の `\` だけで見分ける。）
    private static func markNoNewline(_ lines: inout [DiffLine], marker: Data) throws {
        guard let last = lines.popLast() else { throw DiffParseError(line: text(marker)) }
        lines.append(DiffLine(
            kind: last.kind, oldNumber: last.oldNumber, newNumber: last.newNumber, text: last.text, noNewlineAtEnd: true
        ))
    }

    /// `開始,行数` を読む。行数が省かれていたら 1。
    private static func parseRange(_ field: Substring) -> (start: Int, count: Int)? {
        let parts = field.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2, let start = Int(parts[0]), start >= 0 else { return nil }
        guard parts.count == 2 else { return (start, 1) }
        guard let count = Int(parts[1]), count >= 0 else { return nil }
        return (start, count)
    }

    // MARK: - バイト列の小道具

    private static func text<Bytes: Collection>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        String(decoding: bytes, as: UTF8.self)
    }

    private static func normalize(_ bytes: [UInt8]) -> String {
        text(bytes).precomposedStringWithCanonicalMapping
    }

    private static func hasPrefix(_ line: Data, _ prefix: String) -> Bool {
        line.starts(with: prefix.utf8)
    }

    /// 行が `prefix` で始まっていれば、その後ろを返す。
    private static func strip(_ line: Data, _ prefix: String) -> Data? {
        hasPrefix(line, prefix) ? line.dropFirst(prefix.utf8.count) : nil
    }

    private static func dropPrefix(_ bytes: [UInt8], _ prefix: String) -> [UInt8] {
        bytes.starts(with: prefix.utf8) ? Array(bytes.dropFirst(prefix.utf8.count)) : bytes
    }

    private static func firstIndex(of pattern: [UInt8], in bytes: [UInt8]) -> Int? {
        guard !pattern.isEmpty, bytes.count >= pattern.count else { return nil }
        return (0...(bytes.count - pattern.count)).first { bytes[$0..<($0 + pattern.count)].elementsEqual(pattern) }
    }

    /// git が `"..."` で引用したパス（タブ・改行・`"`・`\` などを含むもの）を元に戻す。
    /// - Returns: 引用で始まっていなければ nil。`consumed` は閉じの `"` までに使ったバイト数。
    private static func unquote(_ bytes: ArraySlice<UInt8>) -> (bytes: [UInt8], consumed: Int)? {
        guard bytes.first == UInt8(ascii: "\"") else { return nil }
        let octalDigits = UInt8(ascii: "0")...UInt8(ascii: "7")
        var result: [UInt8] = []
        var index = bytes.startIndex + 1
        while index < bytes.endIndex {
            let byte = bytes[index]
            index += 1
            if byte == UInt8(ascii: "\"") { return (result, index - bytes.startIndex) }
            guard byte == UInt8(ascii: "\\"), index < bytes.endIndex else {
                result.append(byte)
                continue
            }
            let escaped = bytes[index]
            index += 1
            switch escaped {
            case UInt8(ascii: "a"): result.append(0x07)
            case UInt8(ascii: "b"): result.append(0x08)
            case UInt8(ascii: "t"): result.append(0x09)
            case UInt8(ascii: "n"): result.append(0x0A)
            case UInt8(ascii: "v"): result.append(0x0B)
            case UInt8(ascii: "f"): result.append(0x0C)
            case UInt8(ascii: "r"): result.append(0x0D)
            case octalDigits:
                // 8 進数 3 桁で 1 バイト。
                var value = Int(escaped - UInt8(ascii: "0"))
                var digits = 1
                while digits < 3, index < bytes.endIndex, octalDigits.contains(bytes[index]) {
                    value = value * 8 + Int(bytes[index] - UInt8(ascii: "0"))
                    index += 1
                    digits += 1
                }
                result.append(UInt8(truncatingIfNeeded: value))
            default:
                result.append(escaped)   // `\"` と `\\`
            }
        }
        return nil   // 閉じの `"` がない。引用ではないものとして扱う。
    }
}
