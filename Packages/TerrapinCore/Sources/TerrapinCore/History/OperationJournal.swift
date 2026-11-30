import Foundation

/// Terrapin が行った操作の控え 1 件。あとで元に戻すために、操作の前の参照の位置を持つ。
///
/// いまは「ブランチの削除」だけを控える（Issue #86）。ほかの操作は Issue #89 で足す。
public struct OperationRecord: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case branchDelete
    }

    /// 参照 1 つの、操作の前とあと。
    public struct RefChange: Codable, Equatable, Sendable {
        /// 参照の完全な名前（`refs/heads/feature/payment`）。
        public let ref: String
        /// 操作の前の位置（完全なハッシュ）。nil は「なかった」。
        public let before: String?
        /// 操作のあとの位置。nil は「消えた」。
        public let after: String?
        /// この参照を元に戻した日時。まだ戻していなければ nil。
        public var undoneAt: Date?

        public init(ref: String, before: String?, after: String?, undoneAt: Date? = nil) {
            self.ref = ref
            self.before = before
            self.after = after
            self.undoneAt = undoneAt
        }
    }

    /// 控えの名前（参照の名前にも使うので、英数字と `-` だけ）。
    public let id: String
    public let kind: Kind
    /// 操作の補足（ブランチの削除では取り込み先の名前）。
    public let detail: String
    public let date: Date
    /// 操作の前の HEAD。ブランチの名前か、切り離された HEAD のハッシュ。
    public let headBefore: String
    public var changes: [RefChange]
    /// 操作の前に控えた作業フォルダのコミット。ブランチの削除では使わない。
    public let snapshot: String?
    /// 消したブランチの上流の設定。鍵は設定の名前そのもの（`branch.<名前>.remote`、`branch.<名前>.merge`）。
    public var branchConfig: [String: String]
    /// すべての参照を元に戻した日時。
    public var undoneAt: Date?

    public init(
        id: String, kind: Kind, detail: String, date: Date, headBefore: String, changes: [RefChange] = [],
        snapshot: String? = nil, branchConfig: [String: String] = [:], undoneAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.detail = detail
        self.date = date
        self.headBefore = headBefore
        self.changes = changes
        self.snapshot = snapshot
        self.branchConfig = branchConfig
        self.undoneAt = undoneAt
    }

    /// 新しい控えの名前を作る。
    public static func makeID() -> String {
        UUID().uuidString.lowercased()
    }
}

public enum OperationJournalError: Error, Equatable, Sendable {
    case invalidFormat(path: String, reason: String)
    case unsupportedVersion(Int)
    case fileUnreadable(path: String, reason: String)
    case fileUnwritable(path: String, reason: String)
    /// 同じ名前のファイルに、別のリポジトリの控えが入っている。
    case belongsToAnotherRepository(path: String, root: String)

    public var message: String {
        switch self {
        case .invalidFormat(let path, let reason): return tr("\(path) の形が読めません: \(reason)")
        case .unsupportedVersion(let version): return tr("操作の控えのファイルのバージョン \(version) には対応していません。")
        case .fileUnreadable(let path, let reason): return tr("\(path) を読めません: \(reason)")
        case .fileUnwritable(let path, let reason): return tr("\(path) に書き込めません: \(reason)")
        case .belongsToAnotherRepository(let path, let root):
            return tr("\(path) には別のリポジトリ（\(root)）の控えが入っています。")
        }
    }
}

/// 控えたコミットを `git gc` に消されないように結んでおく参照の名前。
///
/// `refs/terrapin/` の下は、ブランチでもタグでもリモートのブランチでもない。`git branch` や `git push --all` には出ないが、
/// `git log --all` はここからも辿る。そのため、参照を広く読む所ではこの下を除く（`revisionExcludeArguments`）。
public enum UndoRefs {
    /// 控えの参照を置く場所。
    public static let prefix = "refs/terrapin/undo/"
    /// `--all` などの前に置いて、Terrapin の参照を除く引数。
    /// `--exclude` の決まり: 次の `--all` にだけ効く。`--all` に使うときは `refs/` で始め、末尾の `/*` は自分で書く
    /// （https://git-scm.com/docs/git-rev-list ）。
    public static let revisionExcludeArguments = ["--exclude=refs/terrapin/*"]

    /// 控え `recordID` の `index` 番目の参照。
    public static func name(recordID: String, index: Int) -> String {
        prefix + recordID + "/\(index)"
    }

    // MARK: - mirror のリモート

    static let mirrorConfigArguments = ["config", "--type=bool", "--null", "--get-regexp", "^remote\\..+\\.mirror$"]

    /// `remote.<名前>.mirror` が真のリモートの名前（設定ファイルに書かれた順）。
    ///
    /// このリモートへの Push は、`--mirror` を付けたときと同じく `refs/` の下を全部送る
    /// （https://git-scm.com/docs/git-config の `remote.<name>.mirror`）。控えの参照も送られてしまうので、
    /// mirror のリモートがあるリポジトリでは控えの参照を作らず、残っていれば Push を止める。
    public static func mirrorRemotes(runner: GitRunner, root: String) async throws -> [String] {
        do {
            let result = try await runner.run(mirrorConfigArguments, in: root, readOnly: true)
            return try parseMirrorRemotes(result.stdout)
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `--get-regexp` は、当てはまる設定が 1 つも無いときに終了コード 1 を返す。
            return []
        }
    }

    /// `config --type=bool --null --get-regexp` の出力を読む。1 件は「キー 改行 値 NUL」で、値は `true` か `false`。
    /// 同じキーが複数あるときは、git と同じく最後の値を使う。
    static func parseMirrorRemotes(_ data: Data) throws -> [String] {
        var order: [String] = []
        var values: [String: Bool] = [:]
        for item in data.split(separator: 0, omittingEmptySubsequences: true) {
            let text = String(decoding: item, as: UTF8.self)
            guard let newline = text.firstIndex(of: "\n") else { throw LogParseError(record: text) }
            let key = String(text[..<newline])
            let value = String(text[text.index(after: newline)...])
            guard key.hasPrefix("remote."), key.hasSuffix(".mirror"), value == "true" || value == "false" else {
                throw LogParseError(record: text)
            }
            let name = String(key.dropFirst("remote.".count).dropLast(".mirror".count))
            guard !name.isEmpty else { throw LogParseError(record: text) }
            if !order.contains(name) { order.append(name) }
            values[name] = value == "true"
        }
        return order.filter { values[$0] == true }
    }

    /// リポジトリに残っている控えの参照の名前。
    public static func existing(runner: GitRunner, root: String) async throws -> [String] {
        let listed = try await runner.run(["for-each-ref", "--format=%(refname)%00", prefix], in: root, readOnly: true)
        return listed.stdout.split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }
    }

    /// Push の前に呼ぶ。mirror のリモートがあり、控えの参照が残っていれば、送らないために止める。
    ///
    /// 掃除のあとで mirror のリモートを足した場合に当たる（mirror のリモートがあるあいだは、控えの参照を作らない）。
    /// 送り先がどのリモートになるかは git の設定で決まるので、mirror のリモートが 1 つでもあれば止める。
    public static func checkBeforePush(runner: GitRunner, root: String) async throws {
        let mirrors = try await mirrorRemotes(runner: runner, root: root)
        guard !mirrors.isEmpty else { return }
        let refs = try await existing(runner: runner, root: root)
        guard !refs.isEmpty else { return }
        throw UndoRefsError.pushWouldSendUndoRefs(mirrorRemotes: mirrors, count: refs.count)
    }

    /// 控えの参照を全部消すコマンド（案内に出す）。
    public static let deleteAllCommand =
        "git for-each-ref --format='delete %(refname)' refs/terrapin/undo | git update-ref --stdin"
}

public enum UndoRefsError: Error, Equatable, Sendable {
    /// mirror のリモートがあり、Push すると控えの参照も送られる。
    case pushWouldSendUndoRefs(mirrorRemotes: [String], count: Int)

    public var message: String {
        switch self {
        case .pushWouldSendUndoRefs(let remotes, let count):
            return tr("mirror のリモート（\(remotes.joined(separator: ", "))）があります。Push すると、Terrapin が消したブランチを元に戻すために残した参照（refs/terrapin/undo/ の下の \(count) 個）も送られるので、Push を止めました。この参照を消すと Push できます。消したあとは、git の掃除（約 2 週間あと）が済むと、消したブランチを元に戻せないことがあります。消すには、ターミナルで次を実行してください。")
                + "\n" + UndoRefs.deleteAllCommand
        }
    }
}

/// 操作の控えの保存。リポジトリごとに 1 つの JSON ファイルに書く。リポジトリの中には書かない。
///
/// 保存先のフォルダは呼び出し側が決める（ふだんは `defaultDirectory`、テストでは一時フォルダ）。
public struct OperationJournal: Equatable, Sendable {
    static let currentVersion = 1
    /// リポジトリごとに残す件数。
    public static let maximumRecords = 20

    /// ふだんの保存先（`~/Library/Application Support/Terrapin/undo`）。
    public static var defaultDirectory: String {
        NSHomeDirectory() + "/Library/Application Support/Terrapin/undo"
    }

    struct Document: Codable, Equatable {
        var version: Int = OperationJournal.currentVersion
        /// このファイルが控えているリポジトリの最上位。
        var root: String
        /// 新しいものが先頭。
        var records: [OperationRecord] = []
    }

    public let directory: String

    public init(directory: String) {
        self.directory = directory
    }

    /// リポジトリ `root` の控えのファイル。名前はパスのハッシュ（FNV-1a、64 ビット）の 16 進。
    public func path(for root: String) -> String {
        (directory as NSString).appendingPathComponent(Self.fileName(for: root))
    }

    static func fileName(for root: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in root.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex + ".json"
    }

    // MARK: - 読む

    /// 控えの一覧（新しいものが先頭）。ファイルが無ければ空。
    public func records(for root: String) throws -> [OperationRecord] {
        try load(root).records
    }

    public func record(id: String, for root: String) throws -> OperationRecord? {
        try load(root).records.first { $0.id == id }
    }

    // MARK: - 書く

    /// 控えを書く。同じ名前の控えがあれば置き換え、無ければ先頭に足す。
    /// - Returns: 件数の上限を超えたために捨てた控え。呼び出し側が、その控えの参照を消す。
    @discardableResult
    public func save(_ record: OperationRecord, for root: String) throws -> [OperationRecord] {
        var document = try load(root)
        if let index = document.records.firstIndex(where: { $0.id == record.id }) {
            document.records[index] = record
        } else {
            document.records.insert(record, at: 0)
        }
        var dropped: [OperationRecord] = []
        if document.records.count > Self.maximumRecords {
            dropped = Array(document.records[Self.maximumRecords...])
            document.records.removeLast(dropped.count)
        }
        try save(document, root: root)
        return dropped
    }

    /// 控えを捨てる。無ければ何もしない。
    public func remove(id: String, for root: String) throws {
        var document = try load(root)
        guard let index = document.records.firstIndex(where: { $0.id == id }) else { return }
        document.records.remove(at: index)
        try save(document, root: root)
    }

    // MARK: - 内部

    func load(_ root: String) throws -> Document {
        let path = self.path(for: root)
        guard FileManager.default.fileExists(atPath: path) else { return Document(root: root) }
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw OperationJournalError.fileUnreadable(path: path, reason: String(describing: error))
        }
        let document: Document
        do {
            document = try Self.decoder.decode(Document.self, from: data)
        } catch {
            throw OperationJournalError.invalidFormat(path: path, reason: String(describing: error))
        }
        guard document.version == Self.currentVersion else { throw OperationJournalError.unsupportedVersion(document.version) }
        guard document.root == root else {
            throw OperationJournalError.belongsToAnotherRepository(path: path, root: document.root)
        }
        return document
    }

    /// 途中で壊れないよう一時ファイル経由で置き換える。保存先のフォルダが無ければ作る。
    private func save(_ document: Document, root: String) throws {
        let path = self.path(for: root)
        let url = URL(fileURLWithPath: path)
        do {
            let data = try Self.encoder.encode(document)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw OperationJournalError.fileUnwritable(path: path, reason: String(describing: error))
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
