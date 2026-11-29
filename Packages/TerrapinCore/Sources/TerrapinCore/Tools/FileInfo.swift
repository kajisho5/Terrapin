import Foundation
import TerrapinIPC

/// 1 つのファイル・フォルダについて、Git が持っている情報（TortoiseGit のプロパティページ相当）。
public struct FileInfo: Equatable, Sendable {
    /// 索引に記録されたモード。
    public enum IndexMode: Equatable, Sendable {
        case regular          // 100644
        case executable       // 100755
        case symlink          // 120000
        case submodule        // 160000
        case other(String)

        public init(octal: String) {
            switch octal {
            case "100644": self = .regular
            case "100755": self = .executable
            case "120000": self = .symlink
            case "160000": self = .submodule
            default: self = .other(octal)
            }
        }

        public var octal: String {
            switch self {
            case .regular: return "100644"
            case .executable: return "100755"
            case .symlink: return "120000"
            case .submodule: return "160000"
            case .other(let value): return value
            }
        }

        /// 実行権を切り替えられる（普通のファイル）か。
        public var canToggleExecutable: Bool { self == .regular || self == .executable }
    }

    /// このパスを最後に変えたコミット。
    public struct LastCommit: Equatable, Sendable {
        public let hash: String
        public let authorName: String
        public let authorEmail: String
        public let date: Date
        public let subject: String

        public var shortHash: String { String(hash.prefix(8)) }
    }

    /// `.gitattributes` の属性 1 件（`git check-attr -a` の 1 行）。
    public struct Attribute: Equatable, Sendable {
        public let name: String
        /// `set`・`unset`・`unspecified` または値。
        public let value: String
    }

    /// 無視している規則（`git check-ignore -v` の 1 件）。
    public struct IgnoreRule: Equatable, Sendable {
        /// 規則が書かれたファイル（`.gitignore`・`.git/info/exclude`・`core.excludesFile` の場所）。
        public let source: String
        public let line: Int
        public let pattern: String
    }

    /// 索引の印（`git ls-files -v`）。
    public struct Flags: Equatable, Sendable {
        /// 変更されていないものとして扱う（`assume-unchanged`）。
        public var assumeUnchanged: Bool
        /// 作業ツリーの内容を見ない（`skip-worktree`）。
        public var skipWorktree: Bool

        public init(assumeUnchanged: Bool, skipWorktree: Bool) {
            self.assumeUnchanged = assumeUnchanged
            self.skipWorktree = skipWorktree
        }
    }

    /// リポジトリの最上位からの相対パス。
    public let path: String
    /// フォルダとして扱うか（サブモジュールは索引の 1 項目なので false）。
    public let isDirectory: Bool
    /// 状態（フォルダは中で最も目立つもの）。
    public let state: BadgeState
    /// `git status` で見えた種類（変更が無ければ空）。フォルダは中のものをまとめたもの。
    public let kinds: [StatusOverview.Kind]
    /// 索引に記録されているか（フォルダは中に 1 つでもあれば true）。
    public let isTracked: Bool
    /// 索引のモード。ファイル以外・未追跡は nil。
    public let mode: IndexMode?
    public let lastCommit: LastCommit?
    /// 索引に記録された中身が LFS のポインタなら、その中身。
    public let lfsPointer: LFSPointer?
    public let attributes: [Attribute]
    public let ignoreRule: IgnoreRule?
    /// 索引の印。ファイル以外・未追跡は nil。
    public let flags: Flags?

    public init(
        path: String, isDirectory: Bool, state: BadgeState, kinds: [StatusOverview.Kind], isTracked: Bool,
        mode: IndexMode?, lastCommit: LastCommit?, lfsPointer: LFSPointer?, attributes: [Attribute],
        ignoreRule: IgnoreRule?, flags: Flags?
    ) {
        self.path = path
        self.isDirectory = isDirectory
        self.state = state
        self.kinds = kinds
        self.isTracked = isTracked
        self.mode = mode
        self.lastCommit = lastCommit
        self.lfsPointer = lfsPointer
        self.attributes = attributes
        self.ignoreRule = ignoreRule
        self.flags = flags
    }

    /// `.gitattributes` で LFS の対象になっている（`filter=lfs`）。
    public var isLFSByAttribute: Bool {
        attributes.contains { $0.name == "filter" && $0.value == "lfs" }
    }

    /// Git LFS のファイルか（索引の中身がポインタか、属性で LFS の対象になっている）。
    public var isLFS: Bool { lfsPointer != nil || isLFSByAttribute }
}

/// `FileInfoService` が読む git の出力の解析（git は呼ばない）。
public enum FileInfoParser {
    /// `git ls-files -s -z` の 1 件。
    public struct StageEntry: Equatable, Sendable {
        public let mode: String
        public let hash: String
        public let stage: Int
        public let path: String
    }

    /// `git ls-files -s -z` の出力。1 件は「モード SP ハッシュ SP ステージ TAB パス NUL」。
    public static func parseStageEntries(_ data: Data) throws -> [StageEntry] {
        try data.split(separator: 0, omittingEmptySubsequences: true).map { record in
            let text = String(decoding: record, as: UTF8.self)
            guard let tab = text.firstIndex(of: "\t") else { throw FileInfoParseError(record: text) }
            let fields = text[..<tab].split(separator: " ")
            guard fields.count == 3, let stage = Int(fields[2]) else { throw FileInfoParseError(record: text) }
            return StageEntry(
                mode: String(fields[0]), hash: String(fields[1]), stage: stage,
                path: String(text[text.index(after: tab)...])
            )
        }
    }

    /// `git ls-files -v -z` の出力から、指定のパスの印を読む。そのパスの行が無ければ nil。
    /// 1 件は「印 SP パス NUL」。印が小文字なら assume-unchanged、`S`（`s`）なら skip-worktree。
    public static func parseFlags(_ data: Data, path: String) throws -> FileInfo.Flags? {
        for record in data.split(separator: 0, omittingEmptySubsequences: true) {
            let text = String(decoding: record, as: UTF8.self)
            guard let space = text.firstIndex(of: " "), text.distance(from: text.startIndex, to: space) == 1 else {
                throw FileInfoParseError(record: text)
            }
            guard String(text[text.index(after: space)...]) == path else { continue }
            let tag = text[text.startIndex]
            return FileInfo.Flags(
                assumeUnchanged: tag.isLowercase,
                skipWorktree: tag == "S" || tag == "s"
            )
        }
        return nil
    }

    /// `git log -1 --format=<lastCommitFormat>` の出力。履歴が無ければ（空なら）nil。
    public static let lastCommitFormat = "%H%x00%an%x00%ae%x00%at%x00%s"

    public static func parseLastCommit(_ data: Data) throws -> FileInfo.LastCommit? {
        var text = String(decoding: data, as: UTF8.self)
        while text.hasSuffix("\n") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        let fields = text.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 5, let seconds = TimeInterval(fields[3]), !fields[0].isEmpty else {
            throw FileInfoParseError(record: text)
        }
        return FileInfo.LastCommit(
            hash: fields[0], authorName: fields[1], authorEmail: fields[2],
            date: Date(timeIntervalSince1970: seconds), subject: fields[4]
        )
    }

    /// `git check-attr -a -z` の出力。「パス NUL 属性 NUL 値 NUL」の繰り返し。
    public static func parseAttributes(_ data: Data) throws -> [FileInfo.Attribute] {
        var fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if fields.last == "" { fields.removeLast() }
        guard fields.count % 3 == 0 else {
            throw FileInfoParseError(record: fields.joined(separator: " "))
        }
        return stride(from: 0, to: fields.count, by: 3).map {
            FileInfo.Attribute(name: fields[$0 + 1], value: fields[$0 + 2])
        }
    }

    /// `git check-ignore -v -z --stdin` の出力。「規則のファイル NUL 行番号 NUL 規則 NUL パス NUL」。
    /// 無視されていなければ git は何も出さず終了コード 1 で終わるので、呼び出し側で空として渡すこと。
    /// 最後に当たった規則が否定（`!keep.log`）のときも git は終了コード 0 でその規則を出すが、
    /// 無視はされていないので nil を返す。
    public static func parseIgnoreRule(_ data: Data) throws -> FileInfo.IgnoreRule? {
        var fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if fields.last == "" { fields.removeLast() }
        guard !fields.isEmpty else { return nil }
        guard fields.count == 4, let line = Int(fields[1]) else {
            throw FileInfoParseError(record: fields.joined(separator: " "))
        }
        guard !fields[2].hasPrefix("!") else { return nil }
        return FileInfo.IgnoreRule(source: fields[0], line: line, pattern: fields[2])
    }

    /// 状態をまとめる。
    /// - Parameters:
    ///   - entries: `git status` でこのパス（フォルダならその中）について出た行。
    ///   - isTracked: 索引に記録されているか。
    public static func summarize(entries: [StatusEntry], isTracked: Bool) -> (state: BadgeState, kinds: [StatusOverview.Kind]) {
        // 並びは種類の定義順（変更 → 追加 → … → 無視）にそろえる。
        let present = Set(entries.map(StatusOverviewService.kind(of:)))
        let kinds = StatusOverview.Kind.allCases.filter(present.contains)
        if let state = entries.map(\.state).min() { return (state, kinds) }
        return (isTracked ? .clean : .none, kinds)
    }
}

public struct FileInfoParseError: Error, Equatable, Sendable {
    public let record: String
}
