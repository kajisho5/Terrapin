import Foundation

/// 書きかけのコミットメッセージ。
public struct CommitMessageDraft: Codable, Equatable, Sendable {
    public var text: String
    /// ひな形（commit.template）から書き始めたものか。戻したときに、コメント行の後始末を同じにするため。
    public var fromTemplate: Bool

    public init(text: String, fromTemplate: Bool) {
        self.text = text
        self.fromTemplate = fromTemplate
    }

    /// 入力欄の今の中身のうち、「書きかけ」として残すもの。残さないなら nil（保存してあるものは消す）。
    ///
    /// 残さないもの: 空（空白だけを含む）、ひな形に手を加えていないもの、Amend で入れた直前のメッセージ
    /// （`amendLoadedMessage` があるあいだは、手を加えても直前のコミットのものなので残さない）。
    public static func toSave(
        message: String, fromTemplate: Bool, isUntouchedTemplate: Bool, amendLoadedMessage: String?
    ) -> CommitMessageDraft? {
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard !isUntouchedTemplate, amendLoadedMessage == nil else { return nil }
        return CommitMessageDraft(text: message, fromTemplate: fromTemplate)
    }
}

/// コミットしたあとの Commit 画面の扱い。
public enum CommitAfterAction: String, Codable, CaseIterable, Sendable {
    /// 画面を閉じる（今までどおり。既定）。
    case close
    /// 画面を開いたままにして、続けて次のコミットを作れるようにする。
    case keepOpen
}

public enum CommitWindowStoreError: Error, Equatable, Sendable {
    case invalidFormat(path: String, reason: String)
    case unsupportedVersion(Int)
    case fileUnreadable(path: String, reason: String)
    case fileUnwritable(path: String, reason: String)

    public var message: String {
        switch self {
        case .invalidFormat(let path, let reason): return tr("\(path) の形が読めません: \(reason)")
        case .unsupportedVersion(let version): return tr("Commit 画面の保存ファイルのバージョン \(version) には対応していません。")
        case .fileUnreadable(let path, let reason): return tr("\(path) を読めません: \(reason)")
        case .fileUnwritable(let path, let reason): return tr("\(path) に書き込めません: \(reason)")
        }
    }
}

/// Commit 画面が覚えておくもの（書きかけのメッセージ、既定でチェックを付けないファイル、コミット後の扱い）の保存。
///
/// 1 つの JSON ファイル（`commit-window.json`）に、リポジトリの最上位のパスごとにまとめて書く。
/// 保存先のフォルダは呼び出し側が決める（ふだんは `defaultDirectory`、画面テストでは一時フォルダ）。
public struct CommitWindowStore: Sendable {
    static let currentVersion = 1
    public static let fileName = "commit-window.json"

    /// ふだんの保存先（`~/Library/Application Support/Terrapin`）。
    public static var defaultDirectory: String {
        NSHomeDirectory() + "/Library/Application Support/Terrapin"
    }

    struct Repository: Codable, Equatable {
        var draft: CommitMessageDraft?
        /// この画面で既定でチェックを付けないファイル（最上位からの相対パス）。並びは名前順。
        var excludedPaths: [String] = []

        var isEmpty: Bool { draft == nil && excludedPaths.isEmpty }
    }

    struct Document: Codable, Equatable {
        var version: Int = CommitWindowStore.currentVersion
        var afterCommit: CommitAfterAction = .close
        var repositories: [String: Repository] = [:]
    }

    public let path: String

    public init(directory: String) {
        self.path = (directory as NSString).appendingPathComponent(Self.fileName)
    }

    // MARK: - 読む

    public func draft(for root: String) throws -> CommitMessageDraft? {
        try load().repositories[root]?.draft
    }

    public func excludedPaths(for root: String) throws -> Set<String> {
        Set(try load().repositories[root]?.excludedPaths ?? [])
    }

    public func afterCommit() throws -> CommitAfterAction {
        try load().afterCommit
    }

    // MARK: - 書く

    /// 書きかけを保存する。nil なら消す。
    public func saveDraft(_ draft: CommitMessageDraft?, for root: String) throws {
        try update(root) { $0.draft = draft }
    }

    /// 「コミットの対象から外す」の印を付ける・外す。
    public func setExcluded(_ path: String, _ excluded: Bool, for root: String) throws {
        try update(root) { repository in
            var paths = Set(repository.excludedPaths)
            if excluded { paths.insert(path) } else { paths.remove(path) }
            repository.excludedPaths = paths.sorted()
        }
    }

    public func setAfterCommit(_ action: CommitAfterAction) throws {
        var document = try load()
        guard document.afterCommit != action else { return }
        document.afterCommit = action
        try save(document)
    }

    // MARK: - 内部

    private func update(_ root: String, _ change: (inout Repository) -> Void) throws {
        var document = try load()
        var repository = document.repositories[root] ?? Repository()
        let before = repository
        change(&repository)
        guard repository != before else { return }
        document.repositories[root] = repository.isEmpty ? nil : repository
        try save(document)
    }

    /// ファイルが無いときは空（まだ何も覚えていない）。
    func load() throws -> Document {
        guard FileManager.default.fileExists(atPath: path) else { return Document() }
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw CommitWindowStoreError.fileUnreadable(path: path, reason: String(describing: error))
        }
        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: data)
        } catch {
            throw CommitWindowStoreError.invalidFormat(path: path, reason: String(describing: error))
        }
        guard document.version == Self.currentVersion else { throw CommitWindowStoreError.unsupportedVersion(document.version) }
        return document
    }

    /// 途中で壊れないよう一時ファイル経由で置き換える。保存先のフォルダが無ければ作る。
    private func save(_ document: Document) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = URL(fileURLWithPath: path)
        do {
            let data = try encoder.encode(document)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw CommitWindowStoreError.fileUnwritable(path: path, reason: String(describing: error))
        }
    }
}
