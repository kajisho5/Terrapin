import Foundation

/// LFS のポインタファイルの中身。
public struct LFSPointer: Equatable, Sendable {
    /// ハッシュの方式（通常は `sha256`）。
    public let oidType: String
    public let oid: String
    public let size: Int64

    /// ポインタファイルは小さなテキスト。これを超えるものは実体として扱う。
    public static let maximumSize = 1024

    /// ファイルの中身がポインタなら取り出す。違えば nil。
    /// 1 行目が `version https://git-lfs.github.com/spec/v1`、続けて `oid <方式>:<16 進数>` と `size <バイト数>` を持つこと。
    public static func parse(_ data: Data) -> LFSPointer? {
        guard data.count <= maximumSize, let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first, first == "version https://git-lfs.github.com/spec/v1" else { return nil }
        var oidType: String?
        var oid: String?
        var size: Int64?
        for line in lines.dropFirst() where !line.isEmpty {
            guard let space = line.firstIndex(of: " ") else { return nil }
            let key = line[..<space]
            let value = line[line.index(after: space)...]
            switch key {
            case "oid":
                let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty,
                      parts[1].allSatisfy({ $0.isHexDigit }) else { return nil }
                oidType = String(parts[0])
                oid = String(parts[1])
            case "size":
                guard let number = Int64(value), number >= 0 else { return nil }
                size = number
            default:
                continue   // `ext-…` などの拡張行は無視する
            }
        }
        guard let oidType, let oid, let size else { return nil }
        return LFSPointer(oidType: oidType, oid: oid, size: size)
    }
}

/// `git lfs ls-files --json` の 1 件。
public struct LFSFile: Equatable, Sendable {
    /// リポジトリの最上位からの相対パス。
    public let path: String
    public let oid: String
    public let size: Int64
    /// 作業ツリーのファイルが実体になっている（false ならポインタのまま）。
    public let isCheckedOut: Bool
    /// 実体がこの端末の LFS 保管場所にある。
    public let isDownloaded: Bool
}

/// 追跡パターン 1 件。
public struct LFSTrackedPattern: Equatable, Sendable {
    public let pattern: String
    /// 書かれているファイル（例: `.gitattributes`）。
    public let source: String
    /// 追跡から除外されているパターンか。
    public let isExcluded: Bool
}

/// ロック 1 件。
public struct LFSLock: Equatable, Sendable {
    public let id: String
    public let path: String
    public let ownerName: String?
    /// サーバーが返した日時の文字列そのまま。
    public let lockedAt: String?
}

/// `git lfs locks --verify` の結果。サーバーが、問い合わせた利用者のロック（ours）と他の人のロック（theirs）に分けて返す。
public struct LFSVerifiedLocks: Equatable, Sendable {
    public let ours: [LFSLock]
    public let theirs: [LFSLock]

    public init(ours: [LFSLock], theirs: [LFSLock]) {
        self.ours = ours
        self.theirs = theirs
    }
}

public struct LFSParseError: Error, Equatable {
    public let reason: String
}

public enum LFSParser {
    /// `git lfs ls-files --json` の出力。ファイルが無いときは `"files": null` になる。
    public static func parseFiles(_ data: Data) throws -> [LFSFile] {
        struct Root: Decodable {
            struct Item: Decodable {
                let name: String
                let size: Int64?
                let checkout: Bool?
                let downloaded: Bool?
                let oid: String
            }
            let files: [Item]?
        }
        let root: Root
        do { root = try JSONDecoder().decode(Root.self, from: data) } catch {
            throw LFSParseError(reason: String(describing: error))
        }
        return (root.files ?? []).map {
            LFSFile(
                path: $0.name, oid: $0.oid, size: $0.size ?? 0,
                isCheckedOut: $0.checkout ?? false, isDownloaded: $0.downloaded ?? false
            )
        }
    }

    private struct LockItem: Decodable {
        struct Owner: Decodable { let name: String? }
        let id: String
        let path: String
        let owner: Owner?
        let locked_at: String?

        var lock: LFSLock { LFSLock(id: id, path: path, ownerName: owner?.name, lockedAt: locked_at) }
    }

    /// `git lfs locks --json` の出力。
    public static func parseLocks(_ data: Data) throws -> [LFSLock] {
        let items: [LockItem]?
        do { items = try JSONDecoder().decode([LockItem]?.self, from: data) } catch {
            throw LFSParseError(reason: String(describing: error))
        }
        return (items ?? []).map(\.lock)
    }

    /// `git lfs locks --verify --json` の出力（`{"ours": [...], "theirs": [...]}`）。
    public static func parseVerifiedLocks(_ data: Data) throws -> LFSVerifiedLocks {
        struct Root: Decodable {
            let ours: [LockItem]?
            let theirs: [LockItem]?
        }
        let root: Root
        do { root = try JSONDecoder().decode(Root.self, from: data) } catch {
            throw LFSParseError(reason: String(describing: error))
        }
        return LFSVerifiedLocks(ours: (root.ours ?? []).map(\.lock), theirs: (root.theirs ?? []).map(\.lock))
    }

    /// 引数なしの `git lfs track` の出力。
    /// 見出し行（字下げなし）の後に、字下げされた `パターン (出所)` が並ぶ。
    /// 見出しは 2 つあり、最初が追跡中、2 つ目が除外。見出しの文言は見ず、並びだけで判断する。
    public static func parseTrackedPatterns(_ text: String) -> [LFSTrackedPattern] {
        var result: [LFSTrackedPattern] = []
        var group = -1
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let first = line.first else { continue }
            if first != " " && first != "\t" {
                group += 1
                continue
            }
            guard group >= 0 else { continue }
            let entry = line.trimmingCharacters(in: .whitespaces)
            var pattern = entry
            var source = ""
            if entry.hasSuffix(")"), let open = entry.range(of: " (", options: .backwards) {
                pattern = String(entry[..<open.lowerBound])
                source = String(entry[open.upperBound...].dropLast())
            }
            result.append(LFSTrackedPattern(pattern: pattern, source: source, isExcluded: group >= 1))
        }
        return result
    }
}
