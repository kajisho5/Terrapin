import Foundation

/// 対話式リベースの 1 手順で、コミットをどう扱うか。
public enum RebaseAction: Equatable, Sendable {
    /// そのまま取り込む。
    case pick
    /// 取り込んで、メッセージを置き換える。
    case reword(message: String)
    /// 直前のコミットにまとめる。メッセージは両方をつなげたもの。
    case squash
    /// 直前のコミットにまとめる。メッセージは直前のコミットのものだけを残す。
    case fixup
    /// 取り込んだところで止める（`.paused` が返る）。修正後に `rebaseContinue()` で続ける。
    case edit
    /// 取り込まない。
    case drop
}

/// 対話式リベースの 1 手順。
public struct RebaseStep: Equatable, Sendable {
    /// 対象のコミット（ハッシュ、または参照の名前）。
    public var commit: String
    public var action: RebaseAction

    public init(commit: String, action: RebaseAction) {
        self.commit = commit
        self.action = action
    }
}

/// 対話式リベースの指示。`steps` の並び順が、付け替えた後の古い順になる。
public struct RebasePlan: Equatable, Sendable {
    /// ここより後（`upstream..HEAD`）のコミットが対象。`steps` には、このうちマージではない
    /// コミットをすべて 1 回ずつ含める（消すものは `.drop` で明示する）。
    public var upstream: String
    /// 付け替え先。nil は `upstream` の上。
    public var onto: String?
    public var steps: [RebaseStep]
    /// 載せ替える範囲を指しているほかのブランチも一緒に動かすか（`--update-refs`。git 2.38 以降）。
    /// nil は何も指定しない（指示を丸ごと置き換えるので、利用者の設定 `rebase.updateRefs` が真でもブランチは動かない）。
    public var updateRefs: Bool?

    public init(upstream: String, onto: String? = nil, steps: [RebaseStep], updateRefs: Bool? = nil) {
        self.upstream = upstream
        self.onto = onto
        self.steps = steps
        self.updateRefs = updateRefs
    }
}

/// 載せ替える範囲（`upstream..HEAD`）のコミットを指している、ほかの手元のブランチ。
/// `git rebase --update-refs` が一緒に動かす対象（現在のブランチと、どこかのワークツリーで開いているブランチは含まない）。
public struct StackedBranch: Equatable, Sendable {
    /// ブランチの短い名前（`refs/heads/` を除いたもの）。
    public let name: String
    /// いま指しているコミットの完全なハッシュ。
    public let commit: String

    public init(name: String, commit: String) {
        self.name = name
        self.commit = commit
    }

    public var refName: String { "refs/heads/" + name }
}
