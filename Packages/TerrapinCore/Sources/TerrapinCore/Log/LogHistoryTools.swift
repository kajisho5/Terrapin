import Foundation

// MARK: - 参照へ移動

/// 履歴画面の「参照へ移動」で選べる参照の 1 件。
public struct LogJumpTarget: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case localBranch
        case remoteBranch
        case tag
    }

    public let kind: Kind
    /// 短い名前（`main`、`origin/main`、`v1.0.0`）。
    public let name: String
    /// 指しているコミットの完全なハッシュ（注釈つきのタグは、タグが指すコミット）。
    public let commitHash: String

    public init(kind: Kind, name: String, commitHash: String) {
        self.kind = kind
        self.name = name
        self.commitHash = commitHash
    }

    public var id: String {
        switch kind {
        case .localBranch: return "refs/heads/" + name
        case .remoteBranch: return "refs/remotes/" + name
        case .tag: return "refs/tags/" + name
        }
    }
}

// MARK: - 列の表示

/// 履歴の表の、出す・隠すを選べる列。
public enum LogColumn: String, CaseIterable, Hashable, Sendable {
    case author
    case date
    case hash
    /// 課題番号（bugtraq の設定があるリポジトリでだけ出る）。
    case issue

    public var title: String {
        switch self {
        case .author: return tr("作者")
        case .date: return tr("日時")
        case .hash: return tr("ハッシュ")
        case .issue: return tr("課題番号")
        }
    }
}

/// 履歴の表で隠している列。UserDefaults には、隠している列の名前をカンマでつないだ文字で保存する。
public struct LogColumnVisibility: Equatable, Sendable {
    public private(set) var hidden: Set<LogColumn>

    public init(hidden: Set<LogColumn> = []) {
        self.hidden = hidden
    }

    /// 保存した文字から読む。nil（まだ保存していない）はすべて出す。知らない名前（別のバージョンで足した列など）は使わない。
    public init(storedValue: String?) {
        let names = (storedValue ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        self.hidden = Set(names.compactMap(LogColumn.init(rawValue:)))
    }

    /// 保存する文字（列の並び順でつなぐ）。
    public var storedValue: String {
        LogColumn.allCases.filter(hidden.contains).map(\.rawValue).joined(separator: ",")
    }

    public func isShown(_ column: LogColumn) -> Bool {
        !hidden.contains(column)
    }

    public mutating func set(_ column: LogColumn, shown: Bool) {
        if shown {
            hidden.remove(column)
        } else {
            hidden.insert(column)
        }
    }
}

// MARK: - 課題番号

extension LogDisplay {
    /// 履歴画面の「参照へ移動」の選択肢。手元のブランチ・リモートのブランチ・タグの順で、それぞれ元の順のまま。
    public static func jumpTargets(branches: BranchList, tags: [HistoryOperations.Tag]) -> [LogJumpTarget] {
        branches.local.map { LogJumpTarget(kind: .localBranch, name: $0.name, commitHash: $0.commitHash) }
            + branches.remote.map { LogJumpTarget(kind: .remoteBranch, name: $0.name, commitHash: $0.commitHash) }
            + tags.map { LogJumpTarget(kind: .tag, name: $0.name, commitHash: $0.targetHash) }
    }

    /// 課題番号の列を出すか（bugtraq の設定があり、利用者が隠していないとき）。
    public static func showsIssueColumn(bugtraq: BugtraqConfig?, visibility: LogColumnVisibility) -> Bool {
        bugtraq?.isEnabled == true && visibility.isShown(.issue)
    }

    /// コミットのメッセージ全文から課題番号を拾う。同じ番号は 1 回だけ（最初に出てきた順）。
    /// - Throws: bugtraq の正規表現や URL の設定が不正なとき（`BugtraqConfig.detectIssues` のエラー）。
    public static func issues(in commit: Commit, bugtraq: BugtraqConfig) throws -> [BugtraqIssueReference] {
        var seen = Set<String>()
        return try bugtraq.detectIssues(in: fullMessage(commit)).filter { seen.insert($0.id).inserted }
    }

    /// 課題番号の列に出す文字（番号をカンマでつなぐ）。
    public static func issueText(_ issues: [BugtraqIssueReference]) -> String {
        issues.map(\.id).joined(separator: ", ")
    }
}

// MARK: - 履歴から対話式 Rebase を開く

/// 履歴画面のショートカットメニューの「Squash」「Reword」で、対話式 Rebase の画面に渡す初めの指示。
public struct LogRebasePreset: Equatable, Sendable {
    /// 載せ替え先（対象のうちいちばん古いコミットの親）。完全なハッシュ。
    public let upstream: String
    /// コミット（完全なハッシュ）ごとの扱い。ここに無いコミットは Pick のまま。
    public let choices: [String: RebaseChoice]

    public init(upstream: String, choices: [String: RebaseChoice]) {
        self.upstream = upstream
        self.choices = choices
    }

    /// 「このコミットのメッセージを修正」。親の無い最初のコミットとマージコミットは対象にできない（nil）。
    public static func reword(_ commit: Commit) -> LogRebasePreset? {
        guard commit.parents.count == 1 else { return nil }
        return LogRebasePreset(upstream: commit.parents[0], choices: [commit.hash: .reword])
    }

    /// 「ここまでを 1 つにまとめる」。`commits` は新しい順で、1 つ前の親でつながった一続き（マージを含まない）であること。
    /// いちばん古いコミットを Pick、残りを Squash にする。2 件未満・つながっていない・親の無いコミットを含むときは nil。
    public static func squash(newestFirst commits: [Commit]) -> LogRebasePreset? {
        guard commits.count >= 2, isLinearChain(newestFirst: commits), let oldest = commits.last,
              oldest.parents.count == 1 else { return nil }
        var choices: [String: RebaseChoice] = [oldest.hash: .pick]
        for commit in commits.dropLast() { choices[commit.hash] = .squash }
        return LogRebasePreset(upstream: oldest.parents[0], choices: choices)
    }

    /// 「このコミットを載せ替え先にして Rebase」。行の指示は無し（全部 Pick）で、載せ替え先だけを入れる。
    /// コミットが現在のブランチの中にあれば、それより後のコミットが行になる。別のブランチのコミットなら、
    /// 現在のブランチをその上に載せ替える（どちらも Rebase の画面が `<コミット>..HEAD` を読んで決める）。
    public static func onto(_ commit: Commit) -> LogRebasePreset {
        LogRebasePreset(upstream: commit.hash, choices: [:])
    }

    /// 「ひとつ前のコミットとまとめる」を使えない理由。
    public enum SquashIntoParentProblem: Equatable, Sendable {
        /// そのコミットかひとつ前のコミットが、親の無い最初のコミット（載せ替え先が無い）。
        case firstCommit
        /// そのコミットかひとつ前のコミットが、マージコミット。
        case mergeCommit
        /// ひとつ前のコミットが、読み込み済みの一覧に無い（絞り込みで抜けている、など）。
        case parentNotShown
    }

    /// 「ひとつ前のコミットとまとめる」を使えない理由。使えるときは nil。
    /// - Parameter parent: 読み込み済みの一覧から引いた、`commit` の親（1 番目の親）。見つからなければ nil。
    public static func squashIntoParentProblem(_ commit: Commit, parent: Commit?) -> SquashIntoParentProblem? {
        if commit.parents.count > 1 { return .mergeCommit }
        guard let parentHash = commit.parents.first else { return .firstCommit }
        guard let parent, parent.hash == parentHash else { return .parentNotShown }
        if parent.parents.count > 1 { return .mergeCommit }
        if parent.parents.isEmpty { return .firstCommit }
        return nil
    }

    /// 「ひとつ前のコミットとまとめる」。ひとつ前（親）を Pick、そのコミットを Squash にし、載せ替え先は親の親にする。
    /// 使えないとき（`squashIntoParentProblem` が nil でないとき）は nil。
    public static func squashIntoParent(_ commit: Commit, parent: Commit?) -> LogRebasePreset? {
        guard squashIntoParentProblem(commit, parent: parent) == nil, let parent else { return nil }
        return squash(newestFirst: [commit, parent])
    }

    /// 履歴の一覧（新しい順）の 2 つの位置の間（両端を含む）のコミット。つながった一続きでなければ nil。
    public static func range(in commits: [Commit], between first: Int, and second: Int) -> [Commit]? {
        guard commits.indices.contains(first), commits.indices.contains(second), first != second else { return nil }
        let slice = Array(commits[min(first, second)...max(first, second)])
        return isLinearChain(newestFirst: slice) ? slice : nil
    }

    /// どのコミットも親が 1 つで、次（1 つ古い）のコミットがその親になっているか。
    static func isLinearChain(newestFirst commits: [Commit]) -> Bool {
        for (newer, older) in zip(commits, commits.dropFirst()) {
            guard newer.parents == [older.hash] else { return false }
        }
        return commits.allSatisfy { $0.parents.count <= 1 }
    }

    /// Rebase の画面の行に指示を当てる。
    /// - Returns: 当てた行と、指示にあるのに行に無かったコミット（現在のブランチに含まれない、など）。
    public func applied(to rows: [RebaseEditorRow]) -> (rows: [RebaseEditorRow], missing: [String]) {
        let ids = Set(rows.map(\.id))
        let missing = choices.keys.filter { !ids.contains($0) }.sorted()
        let result = rows.map { row -> RebaseEditorRow in
            guard let choice = choices[row.id] else { return row }
            var changed = row
            changed.choice = choice
            return changed
        }
        return (result, missing)
    }
}

// MARK: - 子のコミット

/// 履歴画面の詳細の欄の「子」。git のコミットは親しか持たないので、読み込み済みの一覧から探す（git は動かさない）。
public enum LogNavigation {
    /// `commits` の中で、`hash` を親に持つコミット（一覧の順のまま）。表示中の範囲の外の子は含まない。
    public static func children(of hash: String, in commits: [Commit]) -> [Commit] {
        commits.filter { $0.parents.contains(hash) }
    }
}

// MARK: - 節や行に付いた参照への切り替え

/// Reflog と Revision Graph のショートカットメニューの、参照への「Switch...」の項目。
public struct SwitchRefChoice: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// 手元のブランチへ切り替える。
        case localBranch
        /// リモートのブランチを追う手元のブランチを作って切り替える。
        case remoteBranch
    }

    public let kind: Kind
    /// 短い名前（`feature/payment`、`origin/feature/coupon`）。
    public let name: String

    public init(kind: Kind, name: String) {
        self.kind = kind
        self.name = name
    }

    /// Switch / Checkout の画面の項目の ID（`SwitchWindowModel.Item.id` と同じ形）。
    public var switchItemID: String {
        switch kind {
        case .localBranch: return "local:" + name
        case .remoteBranch: return "remote:" + name
        }
    }

    /// 節に付いた参照から、切り替えの項目を作る。現在のブランチ・タグ・HEAD は出さない。
    /// リモートのブランチは、節に手元のブランチが 1 つも付いていないときだけ出す（`origin/HEAD` は出さない）。
    public static func choices(for refs: [CommitRef]) -> [SwitchRefChoice] {
        let hasLocal = refs.contains { $0.kind == .localBranch }
        var result: [SwitchRefChoice] = []
        for ref in refs {
            switch ref.kind {
            case .localBranch where !ref.isCurrent:
                result.append(SwitchRefChoice(kind: .localBranch, name: ref.name))
            case .remoteBranch where !hasLocal && !ref.name.hasSuffix("/HEAD"):
                result.append(SwitchRefChoice(kind: .remoteBranch, name: ref.name))
            default:
                break
            }
        }
        return result
    }

    /// そのコミットを指す手元のブランチ（現在のブランチを除く。名前の順）。Reflog の行に使う。
    public static func localBranches(pointingAt hash: String, in branches: BranchList) -> [String] {
        branches.local.filter { $0.commitHash == hash && !$0.isCurrent }.map(\.name).sorted()
    }
}
