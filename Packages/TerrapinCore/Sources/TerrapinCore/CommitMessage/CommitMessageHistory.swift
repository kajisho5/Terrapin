import Foundation

/// このリポジトリで最近使ったコミットメッセージ。Commit 画面の「最近のメッセージ」に出す。
public struct CommitMessageHistory: Sendable {
    /// 読むコミットの数の既定値。
    public static let defaultLimit = 25

    public let runner: GitRunner
    public let root: String

    public init(runner: GitRunner, root: String) {
        self.runner = runner
        self.root = root
    }

    /// 直近 `limit` 件のコミットのメッセージ。自分（作者のメールが自分のもの）のコミットを先に、
    /// それぞれ新しい順に並べ、同じ文面は 1 つにまとめる（そのため `limit` より少ないことがある）。
    /// コミットがまだ無いときは空。
    public func recentMessages(limit: Int = defaultLimit) async throws -> [String] {
        guard limit > 0, try await hasHead() else { return [] }
        let result = try await runner.run(Self.logArguments(limit: limit), in: root, readOnly: true)
        let own = try await ownEmail()
        return try Self.parse(result.stdout, ownEmail: own)
    }

    /// `git log` の引数。コミットごとに NUL で区切り、作者のメールと本文のあいだに 0x1F を置く。
    static func logArguments(limit: Int) -> [String] {
        ["log", "-z", "-n", String(limit), "--format=%ae%x1f%B"]
    }

    /// `git log` の出力を読む。自分のコミットを先にし、同じ文面は最初に出てきたものだけ残す。
    /// - Parameter ownEmail: 自分のメール。nil なら並べ替えない。比べるときは大文字・小文字を区別しない。
    /// - Throws: 区切り（0x1F）の無い記録があるとき `GitConfigError.malformedOutput`。
    public static func parse(_ output: Data, ownEmail: String?) throws -> [String] {
        let own = ownEmail?.trimmingCharacters(in: .whitespaces).lowercased()
        var mine: [String] = []
        var others: [String] = []
        for record in output.split(separator: 0, omittingEmptySubsequences: true) {
            let text = String(decoding: record, as: UTF8.self)
            // 直前の記録の終わりの改行が、次の記録の頭に付くことがある。
            let trimmedHead = text.drop { $0 == "\n" }
            guard let separator = trimmedHead.firstIndex(of: "\u{1F}") else {
                throw GitConfigError.malformedOutput(tr("git log の出力に区切りが無い"))
            }
            let email = trimmedHead[..<separator].lowercased()
            let body = trimmingTrailingNewlines(String(trimmedHead[trimmedHead.index(after: separator)...]))
            guard !body.isEmpty else { continue }
            if let own, !own.isEmpty, email == own {
                mine.append(body)
            } else {
                others.append(body)
            }
        }
        var seen = Set<String>()
        return (mine + others).filter { seen.insert($0).inserted }
    }

    /// 自分（これから作るコミットの作者）のメール。git と同じ順に、環境変数 `GIT_AUTHOR_EMAIL`、
    /// 設定 `author.email`、`user.email`、環境変数 `EMAIL` を見る。どれも無ければ nil。
    public static func ownEmail(environment: [String: String], authorEmail: String?, userEmail: String?) -> String? {
        for candidate in [environment["GIT_AUTHOR_EMAIL"], authorEmail, userEmail, environment["EMAIL"]] {
            if let candidate, !candidate.trimmingCharacters(in: .whitespaces).isEmpty { return candidate }
        }
        return nil
    }

    private func ownEmail() async throws -> String? {
        let config = GitConfigService(runner: runner)
        let author = try await config.value("author.email", in: root)
        let user = try await config.value("user.email", in: root)
        return Self.ownEmail(environment: runner.baseEnvironment, authorEmail: author, userEmail: user)
    }

    /// HEAD があるか（最初のコミットの前は無い）。
    private func hasHead() async throws -> Bool {
        do {
            try await runner.run(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], in: root, readOnly: true)
            return true
        } catch let error as GitError where error.exitCode == 1 {
            return false   // `--quiet` で、指すものが無いときは終了コード 1
        }
    }

    private static func trimmingTrailingNewlines(_ text: String) -> String {
        var result = Substring(text)
        while let last = result.last, last == "\n" || last == "\r\n" || last == "\r" { result.removeLast() }
        return String(result)
    }
}
