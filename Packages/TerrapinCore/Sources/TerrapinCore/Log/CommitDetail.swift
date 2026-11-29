import Foundation

/// 履歴の一覧には載せていない、コミット 1 件の詳しい情報（詳細欄を開いたときに読む）。
public struct CommitDetail: Equatable, Sendable {
    public let committerName: String
    public let committerEmail: String
    public let committerDate: Date
    /// メッセージ全文（`%B`。git が 1 行にまとめる前の件名を含む）。末尾の改行は除いてある。
    public let message: String

    public init(committerName: String, committerEmail: String, committerDate: Date, message: String) {
        self.committerName = committerName
        self.committerEmail = committerEmail
        self.committerDate = committerDate
        self.message = message
    }
}

/// あるコミットを含むブランチとタグ。どれも短い名前（`main`、`origin/main`、`v0.1.0`）で、git が返した順。
public struct CommitContainment: Equatable, Sendable {
    public var localBranches: [String]
    public var remoteBranches: [String]
    public var tags: [String]

    public init(localBranches: [String] = [], remoteBranches: [String] = [], tags: [String] = []) {
        self.localBranches = localBranches
        self.remoteBranches = remoteBranches
        self.tags = tags
    }

    public var isEmpty: Bool { localBranches.isEmpty && remoteBranches.isEmpty && tags.isEmpty }
}

extension LogService {
    public static let commitDetailFormat = "%cn%x00%ce%x00%ct%x00%B"

    static func commitDetailArguments(_ commit: String) -> [String] {
        // 署名の確認の出力が標準出力に混ざらないよう、利用者の設定（log.showSignature）を打ち消す。
        ["show", "-s", "--no-show-signature", "--format=" + commitDetailFormat, "--end-of-options", commit + "^{commit}"]
    }

    static func containmentArguments(_ commit: String) -> [String] {
        // `--contains=<値>` の形なら、値が `-` で始まってもオプションと取り違えない。
        ["for-each-ref", "--format=%(refname)%00%(symref)", "--contains=" + commit, "refs/heads", "refs/remotes", "refs/tags"]
    }

    /// コミッターとメッセージ全文。
    /// - Parameter commit: コミットのハッシュ、または参照の名前。
    public func commitDetail(root: String, commit: String) async throws -> CommitDetail {
        let result = try await runner.run(Self.commitDetailArguments(commit), in: root, readOnly: true)
        return try Self.parseCommitDetail(result.stdout)
    }

    /// そのコミットを含む（そこから辿れる）ブランチとタグ。参照が多いリポジトリでは時間がかかるので、
    /// 求められたときだけ呼ぶ。
    public func containment(root: String, commit: String) async throws -> CommitContainment {
        let result = try await runner.run(Self.containmentArguments(commit), in: root, readOnly: true)
        return try Self.parseContainment(result.stdout)
    }

    /// 作業ツリー（ステージ済みと未ステージを合わせたもの）と、あるコミットとの差。`commit` から作業ツリーへの変更として返す。
    /// 未追跡のファイルは含まない。
    public func workingTreeDiff(root: String, commit: String) async throws -> [FileDiff] {
        let arguments = DiffService.diffCommand + DiffService.diffOptions + ["--end-of-options", commit + "^{commit}", "--"]
        let result = try await runner.run(arguments, in: root, readOnly: true)
        return try DiffParser.parse(result.stdout)
    }

    static func parseCommitDetail(_ data: Data) throws -> CommitDetail {
        let fields = data.split(separator: 0, maxSplits: 3, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        guard fields.count == 4, let seconds = TimeInterval(fields[2]) else {
            throw LogParseError(record: String(String(decoding: data, as: UTF8.self).prefix(200)))
        }
        var message = Substring(fields[3]).unicodeScalars
        while let last = message.last, last == "\n" || last == "\r" { message.removeLast() }
        return CommitDetail(
            committerName: fields[0], committerEmail: fields[1], committerDate: Date(timeIntervalSince1970: seconds),
            message: String(message)
        )
    }

    static func parseContainment(_ data: Data) throws -> CommitContainment {
        var containment = CommitContainment()
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            let fields = line.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count == 2 else { throw LogParseError(record: String(decoding: line, as: UTF8.self)) }
            let name = fields[0]
            if name.hasPrefix("refs/heads/") {
                containment.localBranches.append(String(name.dropFirst("refs/heads/".count)))
            } else if name.hasPrefix("refs/remotes/") {
                if !fields[1].isEmpty { continue }   // `origin/HEAD` のような別名
                containment.remoteBranches.append(String(name.dropFirst("refs/remotes/".count)))
            } else if name.hasPrefix("refs/tags/") {
                containment.tags.append(String(name.dropFirst("refs/tags/".count)))
            } else {
                throw LogParseError(record: name)
            }
        }
        return containment
    }
}
