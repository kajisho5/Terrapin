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
