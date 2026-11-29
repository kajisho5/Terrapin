import Foundation

extension HistoryOperations {
    /// reflog（参照がどこを指してきたかの記録）の 1 件。
    public struct ReflogEntry: Equatable, Sendable {
        /// この操作で参照が移った先のコミットの完全なハッシュ。
        public let hash: String
        /// このときの位置を指す名前（`HEAD@{0}`、`main@{2}`）。新しい順に 0 から数える。
        public let selector: String
        /// 記録された日時。
        public let date: Date
        /// 操作の説明（`commit: …`、`reset: moving to …` など）。git が記録したままの文字で、空のこともある。
        public let message: String

        public init(hash: String, selector: String, date: Date, message: String) {
            self.hash = hash
            self.selector = selector
            self.date = date
            self.message = message
        }
    }

    /// 1 件の項目は「説明 NUL ハッシュ NUL 位置」。`-z` で件どうしも NUL で区切られる。
    /// 最後の項目を必ず中身のある `%gd` にして、末尾の空の項目を迷わず捨てられるようにしてある。
    /// `--date=unix` を付けると `%gd` が `HEAD@{1700000000}` の形（番号の代わりに日時）になるので、
    /// 日時はここから読み、番号は並び順から数える。
    public static let reflogFormat = "%gs%x00%H%x00%gd"
    static let reflogFieldCount = 3

    public static func reflogArguments(ref: String, limit: Int?) -> [String] {
        var arguments = ["log", "--walk-reflogs", "-z", "--date=unix", "--format=" + reflogFormat]
        if let limit { arguments.append("--max-count=\(limit)") }
        return arguments + ["--end-of-options", ref, "--"]
    }

    /// `ref` の reflog を新しい順に返す。
    /// - Parameter limit: 返す件数の上限。nil は全部。
    public func reflog(ref: String = "HEAD", limit: Int? = nil) async throws -> [ReflogEntry] {
        let result = try await runner.run(Self.reflogArguments(ref: ref, limit: limit), in: root, readOnly: true)
        return try Self.parseReflog(result.stdout)
    }

    /// `reflogArguments` の出力を読む。
    public static func parseReflog(_ data: Data) throws -> [ReflogEntry] {
        var fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if fields.last == "" { fields.removeLast() }
        guard fields.count % reflogFieldCount == 0 else {
            throw LogParseError(record: fields.suffix(fields.count % reflogFieldCount).joined(separator: " "))
        }
        var entries: [ReflogEntry] = []
        var index = 0
        while index < fields.count {
            let record = Array(fields[index..<(index + reflogFieldCount)])
            let position = index / reflogFieldCount
            index += reflogFieldCount
            // `name@{seconds}` の、最後の `@{` より前が参照の名前、中が日時。
            let stamp = record[2]
            guard stamp.hasSuffix("}"), let open = stamp.range(of: "@{", options: .backwards),
                  let seconds = TimeInterval(stamp[open.upperBound..<stamp.index(before: stamp.endIndex)]),
                  record[1].count >= 40, record[1].allSatisfy(\.isHexDigit) else {
                throw LogParseError(record: record.joined(separator: " "))
            }
            let name = String(stamp[..<open.lowerBound])
            entries.append(ReflogEntry(
                hash: record[1], selector: "\(name)@{\(position)}",
                date: Date(timeIntervalSince1970: seconds), message: record[0]
            ))
        }
        return entries
    }
}
