import Foundation

/// コミットに付いている参照（ブランチ・タグ・HEAD）の 1 件。
public struct CommitRef: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// HEAD そのもの。`name` は "HEAD"。
        case head
        case localBranch
        case remoteBranch
        case tag
        /// 上のどれでもないもの（`refs/stash` など）。`name` は git が返した文字のまま。
        case other
    }

    public let kind: Kind
    /// 表示用の短い名前（`main`、`origin/main`、`v0.1.0`）。
    public let name: String
    /// HEAD が指しているブランチ（`HEAD -> main` の `main`）のとき true。
    public let isCurrent: Bool

    public init(kind: Kind, name: String, isCurrent: Bool = false) {
        self.kind = kind
        self.name = name
        self.isCurrent = isCurrent
    }
}

/// `git log` の 1 件。
public struct Commit: Equatable, Sendable {
    /// 完全なハッシュ。
    public let hash: String
    /// 短いハッシュ（長さは git が決める）。
    public let shortHash: String
    /// 親の完全なハッシュ。最初のコミットは空、マージは 2 個以上。
    public let parents: [String]
    public let authorName: String
    public let authorEmail: String
    public let authorDate: Date
    /// メッセージの 1 行目（git が 1 行にまとめたもの）。
    public let subject: String
    /// メッセージの 2 段落目以降。無いときは空文字。末尾の改行は除いてある。
    public let body: String
    public let refs: [CommitRef]

    public init(
        hash: String, shortHash: String, parents: [String] = [], authorName: String, authorEmail: String,
        authorDate: Date, subject: String, body: String = "", refs: [CommitRef] = []
    ) {
        self.hash = hash
        self.shortHash = shortHash
        self.parents = parents
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.authorDate = authorDate
        self.subject = subject
        self.body = body
        self.refs = refs
    }
}
