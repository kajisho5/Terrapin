import Foundation

/// ファイルごとの増減行数。
public struct LineCount: Equatable, Sendable {
    public let added: Int
    public let deleted: Int

    public init(added: Int, deleted: Int) {
        self.added = added
        self.deleted = deleted
    }
}

public struct NumstatParseError: Error, Equatable, Sendable {
    public let record: String
}

/// `git diff --numstat -z` の解析。
public enum NumstatParser {
    /// HEAD との差の増減行数を出す引数。
    public static let argumentsAgainstHead = ["diff", "--numstat", "-z", "-M", "HEAD"]

    /// - Returns: パス（リネームは新しい名前）→ 増減行数。バイナリは行数が無いので含めない。
    public static func parse(_ data: Data) throws -> [String: LineCount] {
        var result: [String: LineCount] = [:]
        let records = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var index = 0
        while index < records.count {
            let record = records[index]
            index += 1
            if record.isEmpty { continue }
            let fields = record.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { throw NumstatParseError(record: record) }
            var path = String(fields[2])
            if path.isEmpty {
                // リネーム: このあとに「元の名前」「新しい名前」が別々に続く。
                guard index + 1 < records.count, !records[index].isEmpty, !records[index + 1].isEmpty else {
                    throw NumstatParseError(record: record)
                }
                path = records[index + 1]
                index += 2
            }
            if fields[0] == "-" && fields[1] == "-" { continue }   // バイナリ
            guard let added = Int(fields[0]), let deleted = Int(fields[1]) else { throw NumstatParseError(record: record) }
            result[path.precomposedStringWithCanonicalMapping] = LineCount(added: added, deleted: deleted)
        }
        return result
    }
}
