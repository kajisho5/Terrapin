import Foundation

public struct LogParseError: Error, Equatable, Sendable {
    /// 読めなかった部分（長いときは先頭だけ）。
    public let record: String

    public init(record: String) {
        self.record = record
    }
}

/// `git log -z --format=<LogParser.format>` の出力を読む。
public enum LogParser {
    /// 項目の区切りはすべて NUL。コミットのメッセージにも作者名にも NUL は入れられないので、
    /// 件名や本文にタブ・改行・どんな記号（0x1e / 0x1f を含む）があっても区切りと取り違えない。
    /// `-z` を付けるとコミットどうしの区切りも NUL になるため、出力全体が NUL 区切りの項目の列になり、
    /// `fieldCount` 個ずつで 1 件と数えられる。
    /// 最後の項目を必ず中身のある `%at` にしてあるのは、`-z` の NUL が「区切り」でも「終端」でも、
    /// 末尾の空の項目を迷わず捨てられるようにするため（本文 `%b` は空になりうるので最後に置かない）。
    public static let format = "%H%x00%h%x00%P%x00%an%x00%ae%x00%D%x00%s%x00%b%x00%at"

    /// `format` の項目数。
    public static let fieldCount = 9

    /// `git log` に必ず付ける出力まわりの引数。
    /// `--decorate=full` は、参照を `refs/heads/…` の形で受け取ってブランチ・リモート・タグを確実に見分けるため。
    public static let outputArguments = ["-z", "--decorate=full", "--format=" + format]

    public static func parse(_ data: Data) throws -> [Commit] {
        var fields = data.split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        // 終端の NUL の後ろにできる空の項目を捨てる。最後の項目（日時）は空にならないので、本物の項目は消えない。
        if fields.last == "" { fields.removeLast() }
        guard fields.count % fieldCount == 0 else {
            throw LogParseError(record: excerpt(fields.suffix(fields.count % fieldCount).joined(separator: " ")))
        }

        var commits: [Commit] = []
        commits.reserveCapacity(fields.count / fieldCount)
        var index = 0
        while index < fields.count {
            let record = Array(fields[index..<(index + fieldCount)])
            index += fieldCount
            guard isHash(record[0]), !record[1].isEmpty, let seconds = TimeInterval(record[8]) else {
                throw LogParseError(record: excerpt(record.joined(separator: " ")))
            }
            let parents = record[2].split(separator: " ").map(String.init)
            guard parents.allSatisfy(isHash) else {
                throw LogParseError(record: excerpt(record.joined(separator: " ")))
            }
            commits.append(Commit(
                hash: record[0],
                shortHash: record[1],
                parents: parents,
                authorName: record[3],
                authorEmail: record[4],
                authorDate: Date(timeIntervalSince1970: seconds),
                subject: record[6],
                body: trimTrailingNewlines(record[7]),
                refs: parseRefs(record[5])
            ))
        }
        return commits
    }

    /// `%D` の文字列（`HEAD -> refs/heads/main, refs/remotes/origin/main, tag: refs/tags/v0.1.0`）を読む。
    ///
    /// 参照の名前に空白は使えないので、`, ` で切っても名前の途中では切れない（名前にコンマが入っていてもよい）。
    /// - Parameter remoteNames: nil（既定）は `--decorate=full` の出力として読み、`refs/` で始まらない名前は
    ///   `.other` にする。集合を渡すと短い名前（`main`、`origin/main`）の出力として読み、最初の `/` より前が
    ///   この集合にある名前をリモートのブランチ、それ以外をローカルのブランチとみなす。
    public static func parseRefs(_ decoration: String, remoteNames: Set<String>? = nil) -> [CommitRef] {
        var refs: [CommitRef] = []
        for item in decoration.components(separatedBy: ", ") where !item.isEmpty {
            if item == "HEAD" {
                refs.append(CommitRef(kind: .head, name: "HEAD"))
            } else if item.hasPrefix("HEAD -> ") {
                refs.append(CommitRef(kind: .head, name: "HEAD"))
                let target = String(item.dropFirst("HEAD -> ".count))
                refs.append(classify(target, isCurrent: true, remoteNames: remoteNames))
            } else if item.hasPrefix("tag: ") {
                let name = String(item.dropFirst("tag: ".count))
                refs.append(CommitRef(kind: .tag, name: strip(name, prefix: "refs/tags/")))
            } else {
                refs.append(classify(item, isCurrent: false, remoteNames: remoteNames))
            }
        }
        return refs
    }

    private static func classify(_ name: String, isCurrent: Bool, remoteNames: Set<String>?) -> CommitRef {
        if name.hasPrefix("refs/heads/") {
            return CommitRef(kind: .localBranch, name: strip(name, prefix: "refs/heads/"), isCurrent: isCurrent)
        }
        if name.hasPrefix("refs/remotes/") {
            return CommitRef(kind: .remoteBranch, name: strip(name, prefix: "refs/remotes/"), isCurrent: isCurrent)
        }
        if name.hasPrefix("refs/tags/") {
            return CommitRef(kind: .tag, name: strip(name, prefix: "refs/tags/"), isCurrent: isCurrent)
        }
        guard let remoteNames, !name.hasPrefix("refs/") else {
            return CommitRef(kind: .other, name: name, isCurrent: isCurrent)
        }
        let first = name.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? name
        let isRemote = name.contains("/") && remoteNames.contains(first)
        return CommitRef(kind: isRemote ? .remoteBranch : .localBranch, name: name, isCurrent: isCurrent)
    }

    private static func strip(_ text: String, prefix: String) -> String {
        text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }

    /// 16 進数だけでできた 40 文字（SHA-1）か 64 文字（SHA-256）。
    private static func isHash<S: StringProtocol>(_ text: S) -> Bool {
        let bytes = text.utf8
        guard bytes.count == 40 || bytes.count == 64 else { return false }
        return bytes.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    private static func trimTrailingNewlines(_ text: String) -> String {
        var scalars = Substring(text).unicodeScalars
        while let last = scalars.last, last == "\n" || last == "\r" { scalars.removeLast() }
        return String(scalars)
    }

    private static func excerpt(_ text: String) -> String {
        String(text.prefix(200))
    }
}
