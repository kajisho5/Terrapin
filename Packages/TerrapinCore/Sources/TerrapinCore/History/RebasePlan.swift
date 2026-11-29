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

    public init(upstream: String, onto: String? = nil, steps: [RebaseStep]) {
        self.upstream = upstream
        self.onto = onto
        self.steps = steps
    }
}
