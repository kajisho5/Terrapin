import Foundation

extension HistoryOperations {
    /// タグの 1 件。
    public struct Tag: Equatable, Sendable {
        /// 短い名前（`v1.2.0`）。
        public let name: String
        /// タグが指すもの（通常はコミット）の完全なハッシュ。注釈つきのタグは、タグのオブジェクトではなく
        /// その指す先。
        public let targetHash: String
        /// 注釈つき（署名つきを含む）か。false は軽量タグ。
        public let isAnnotated: Bool
        /// 注釈のメッセージ（署名の部分は除く）。軽量タグは nil。
        public let message: String?
        /// 作成者の名前とメールアドレス。軽量タグは nil。
        public let taggerName: String?
        public let taggerEmail: String?
        /// 作成日時。軽量タグは nil。
        public let date: Date?

        public init(
            name: String, targetHash: String, isAnnotated: Bool, message: String? = nil,
            taggerName: String? = nil, taggerEmail: String? = nil, date: Date? = nil
        ) {
            self.name = name
            self.targetHash = targetHash
            self.isAnnotated = isAnnotated
            self.message = message
            self.taggerName = taggerName
            self.taggerEmail = taggerEmail
            self.date = date
        }
    }

    /// 作るタグの種類。
    public enum TagKind: Equatable, Sendable {
        case lightweight
        case annotated(message: String)
        /// GPG などで署名した注釈つきタグ。`keyID` が nil なら利用者の設定の鍵を使う。
        case signed(message: String, keyID: String?)
    }

    /// 項目は NUL 区切りで、件の終わりにも NUL を置く（for-each-ref は件ごとに改行を足すので、
    /// 次の件の最初の項目の頭に改行が付く。参照の名前は改行で始まらないので、それを取り除けばよい）。
    /// 注釈のメッセージには改行が入りうるが NUL は入らない。
    public static let tagFormat = [
        "%(refname)", "%(objecttype)", "%(objectname)", "%(*objectname)",
        "%(taggername)", "%(taggeremail)", "%(taggerdate:unix)", "%(contents)", "%(contents:signature)",
    ].joined(separator: "%00") + "%00"
    static let tagFieldCount = 9

    /// タグの一覧（名前の順）。
    public func tags() async throws -> [Tag] {
        let result = try await runner.run(["for-each-ref", "--format=" + Self.tagFormat, "refs/tags"], in: root, readOnly: true)
        return try Self.parseTags(result.stdout)
    }

    public static func parseTags(_ data: Data) throws -> [Tag] {
        var fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        // 最後の件の後ろに残る改行だけの項目を捨てる。
        if let last = fields.last, last.allSatisfy({ $0 == "\n" }) { fields.removeLast() }
        guard fields.count % tagFieldCount == 0 else {
            throw LogParseError(record: fields.suffix(fields.count % tagFieldCount).joined(separator: " "))
        }
        var tags: [Tag] = []
        var index = 0
        while index < fields.count {
            var record = Array(fields[index..<(index + tagFieldCount)])
            index += tagFieldCount
            if record[0].hasPrefix("\n") { record[0].removeFirst() }
            guard record[0].hasPrefix("refs/tags/") else { throw LogParseError(record: record.joined(separator: " ")) }
            let name = String(record[0].dropFirst("refs/tags/".count))
            if record[1] == "tag" {
                var message = record[7]
                if !record[8].isEmpty, message.hasSuffix(record[8]) { message.removeLast(record[8].count) }
                while message.hasSuffix("\n") { message.removeLast() }
                var email = record[5]
                if email.hasPrefix("<"), email.hasSuffix(">") { email = String(email.dropFirst().dropLast()) }
                tags.append(Tag(
                    name: name, targetHash: record[3], isAnnotated: true, message: message,
                    taggerName: record[4], taggerEmail: email,
                    date: TimeInterval(record[6]).map { Date(timeIntervalSince1970: $0) }
                ))
            } else {
                tags.append(Tag(name: name, targetHash: record[2], isAnnotated: false))
            }
        }
        return tags
    }

    /// タグを作る引数の並び。
    public static func createTagArguments(name: String, target: String, kind: TagKind) -> [String] {
        var arguments = ["tag"]
        switch kind {
        case .lightweight:
            // 利用者の設定（tag.gpgSign）で、署名のための入力待ちにならないようにする。
            arguments.append("--no-sign")
        case .annotated(let message):
            arguments += ["-a", "--no-sign", "-m", message]
        case .signed(let message, let keyID):
            if let keyID { arguments.append("--local-user=" + keyID) } else { arguments.append("-s") }
            arguments += ["-m", message]
        }
        return arguments + ["--end-of-options", name, target]
    }

    /// `target`（既定は HEAD）を指すタグを作る。同じ名前のタグがあれば失敗する。
    public func createTag(name: String, target: String = "HEAD", kind: TagKind) async throws {
        try await runner.run(Self.createTagArguments(name: name, target: target, kind: kind), in: root)
    }

    /// ローカルのタグを消す（リモートのタグは `deleteRemoteTag` で消す）。
    public func deleteTag(name: String) async throws {
        try await runner.run(["tag", "-d", "--end-of-options", name], in: root)
    }

    /// タグを 1 つリモートに送る。
    public func pushTag(name: String, remote: String) async throws {
        try await runner.run(["push", "--end-of-options", remote, "refs/tags/" + name], in: root)
    }

    /// リモートのタグを消す。
    public func deleteRemoteTag(name: String, remote: String) async throws {
        try await runner.run(["push", "--delete", "--end-of-options", remote, "refs/tags/" + name], in: root)
    }
}
