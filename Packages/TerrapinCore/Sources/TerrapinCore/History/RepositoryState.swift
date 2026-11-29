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

    // MARK: - git を起動しない判定（常駐側で、状態の読み直しのたびに使う）

    /// 作業ツリーの最上位から、その作業ツリーの git ディレクトリを求める。git は起動しない。
    ///
    /// `.git` がフォルダならそれ。linked worktree や submodule のように `.git` がファイルなら、
    /// 中の `gitdir: <パス>` を読む（相対パスは最上位からの相対として解く）。どちらでもなければ nil。
    /// 判定に使う目印（`markerNames`）はどれも作業ツリーごとの git ディレクトリの直下にできるので
    /// （`git rev-parse --git-path` もそこを返す）、共通の git ディレクトリまで辿る必要はない。
    public static func gitDirectory(forRoot root: String) -> String? {
        let dotGit = (root as NSString).appendingPathComponent(".git")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue { return dotGit }
        guard let text = try? String(contentsOfFile: dotGit, encoding: .utf8) else { return nil }
        return gitDirectory(fromDotGitFile: text, root: root)
    }

    /// `.git` ファイルの中身（`gitdir: <パス>`）から git ディレクトリを求める。形が違えば nil。
    static func gitDirectory(fromDotGitFile text: String, root: String) -> String? {
        let prefix = "gitdir:"
        guard let line = text.split(whereSeparator: \.isNewline).first, line.hasPrefix(prefix) else { return nil }
        let path = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { return nil }
        if path.hasPrefix("/") { return (path as NSString).standardizingPath }
        return ((root as NSString).appendingPathComponent(path) as NSString).standardizingPath
    }

    /// git ディレクトリの中の目印の場所（`detect(markers:)` に渡す形）。
    static func markers(inGitDirectory directory: String) -> [String: String] {
        var markers: [String: String] = [:]
        for name in markerNames { markers[name] = (directory as NSString).appendingPathComponent(name) }
        return markers
    }

    /// git を起動せずに、`.git` の中の目印のファイルだけで状態を決める。git ディレクトリが分からなければ `.normal`。
    ///
    /// `HistoryOperations.state()` と同じ判定（`detect(markers:)`）で、目印の場所を git に尋ねる代わりに
    /// `gitDirectory(forRoot:)` から求める。`GIT_DIR` などの環境変数で場所を変えている場合は分からない。
    public static func detect(root: String) -> RepositoryState {
        guard let directory = gitDirectory(forRoot: root) else { return .normal }
        return detect(markers: markers(inGitDirectory: directory))
    }
}
