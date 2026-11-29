import Foundation

/// リベースがどこまで進んだか。
public struct RebaseProgress: Equatable, Sendable {
    /// git が「対話式のリベース」の目印（`rebase-merge/interactive`）を付けているか。
    ///
    /// 注意: git 2.26 以降、`-i` を付けない通常のリベースも内部では対話式と同じ仕組み（merge バックエンド）で
    /// 動き、同じ目印が付く。git 自身（`git status` やシェルのプロンプト）もこの目印で判断していて、
    /// 両者を区別できる記録は残らない。そのため false になるのは `--apply` バックエンドのときだけで、
    /// 「利用者が指示を編集したか」の意味には使えない。
    public let isInteractive: Bool
    /// いま何件目か（1 から数える）。git が記録していなければ nil。
    public let current: Int?
    /// 全部で何件か。git が記録していなければ nil。
    public let total: Int?

    public init(isInteractive: Bool, current: Int? = nil, total: Int? = nil) {
        self.isInteractive = isInteractive
        self.current = current
        self.total = total
    }
}

/// リポジトリ（作業ツリー）で、いま途中になっている操作。
public enum RepositoryState: Equatable, Sendable {
    /// 途中の操作はない。
    case normal
    case merging
    case rebasing(RebaseProgress)
    /// `git am` でパッチを当てている途中（`rebase-apply/` を使うがリベースではないもの）。
    case applyingPatches
    case cherryPicking
    case reverting
    case bisecting

    /// 判定に使う `.git` の中の目印。`git rev-parse --git-path` に渡す名前。
    static let markerNames = [
        "rebase-merge", "rebase-apply", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "sequencer", "BISECT_LOG",
    ]

    /// 目印の場所（`markerNames` の名前 → 絶対パス）から状態を決める。
    ///
    /// 優先順はリベースが先。リベース中のマージ（`--rebase-merges`）で競合すると `MERGE_HEAD` もできるが、
    /// 利用者から見ればリベースの途中だから。
    static func detect(markers: [String: String]) -> RepositoryState {
        let files = FileManager.default
        func path(_ name: String) -> String { markers[name] ?? "" }
        func exists(_ name: String) -> Bool { !path(name).isEmpty && files.fileExists(atPath: path(name)) }
        func number(_ directory: String, _ file: String) -> Int? {
            guard let text = try? String(contentsOfFile: path(directory) + "/" + file, encoding: .utf8) else { return nil }
            return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        if exists("rebase-merge") {
            let interactive = files.fileExists(atPath: path("rebase-merge") + "/interactive")
            return .rebasing(RebaseProgress(
                isInteractive: interactive, current: number("rebase-merge", "msgnum"), total: number("rebase-merge", "end")
            ))
        }
        if exists("rebase-apply") {
            // `rebase-apply/` は `git rebase --apply` と `git am` の両方が使う。`applying` があれば am。
            if files.fileExists(atPath: path("rebase-apply") + "/applying") { return .applyingPatches }
            return .rebasing(RebaseProgress(
                isInteractive: false, current: number("rebase-apply", "next"), total: number("rebase-apply", "last")
            ))
        }
        if exists("MERGE_HEAD") { return .merging }
        if exists("CHERRY_PICK_HEAD") { return .cherryPicking }
        if exists("REVERT_HEAD") { return .reverting }
        // 複数のコミットを順に取り込んでいる途中で、いまは競合していない（空になって止まった、
        // 手でコミットした後でまだ続行していない、など）ときは `sequencer/todo` だけが残る。
        // 残りの指示の先頭の語で cherry-pick か revert かを見分ける。
        if exists("sequencer"),
           let todo = try? String(contentsOfFile: path("sequencer") + "/todo", encoding: .utf8) {
            let first = todo.split(separator: "\n").first { !$0.hasPrefix("#") && !$0.isEmpty }
            let command = first?.split(separator: " ").first.map(String.init)
            if command == "revert" { return .reverting }
            if command == "pick" { return .cherryPicking }
        }
        if exists("BISECT_LOG") { return .bisecting }
        return .normal
    }
}
