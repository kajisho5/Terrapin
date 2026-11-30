import Foundation
import TerrapinIPC

/// ある時点のリポジトリの状態。パスからバッジを引ける。
///
/// バッジは「土台（追跡中の全ファイルと親フォルダを『変更なし』で埋めたもの。索引が変わらない間は前回と共有する）」と
/// 「差分（status に出た項目と、その親フォルダへの伝播ぶん）」の 2 層で持つ。土台を写さないので、
/// 大きなリポジトリでも 1 回の読み取りで作るのは差分ぶんだけになる。引き当ての結果は 1 つの辞書で持つ場合と同じ。
public struct RepoSnapshot: Equatable, Sendable {
    /// リポジトリの最上位（正規化済みの絶対パス）。
    public let root: String
    public let branch: String?
    /// 上流との差（送っていないコミット数・取り込んでいないコミット数）。上流が無ければ nil。
    /// `git status --branch` の `# branch.ab` から取るので、取り込んでいない数は最後に取得（fetch）した時点のもの。
    public let ahead: Int?
    public let behind: Int?
    /// 未追跡・無視のフォルダ。配下のパスはこの状態を引き継ぐ。
    public let inheritedDirectories: [String: BadgeState]
    /// `git status` に出た項目を種類ごとに数えたもの（`StatusService.changeCounts(of:)`）。数えていない（辞書から作った）ときは nil。
    public let changeCounts: MenuChangeCounts?

    /// 土台。共有して使い、変えない。
    let base: RollUp.CleanBase
    /// 土台と違う値、または土台に無いパスだけ。土台にあって「変更なし」のものは入れない（比較を差分だけで済ませるため）。
    let overlay: [String: BadgeState]

    public init(
        root: String, branch: String?, badges: [String: BadgeState], inheritedDirectories: [String: BadgeState],
        ahead: Int? = nil, behind: Int? = nil, changeCounts: MenuChangeCounts? = nil
    ) {
        // 外から辞書で渡されたときは、何も持たない土台に載せ、全部を差分として持つ。
        self.init(
            root: root, branch: branch, base: .vacant, overlay: badges, inheritedDirectories: inheritedDirectories,
            ahead: ahead, behind: behind, changeCounts: changeCounts
        )
    }

    init(
        root: String, branch: String?, base: RollUp.CleanBase, overlay: [String: BadgeState], inheritedDirectories: [String: BadgeState],
        ahead: Int? = nil, behind: Int? = nil, changeCounts: MenuChangeCounts? = nil
    ) {
        self.root = root
        self.branch = branch
        self.ahead = ahead
        self.behind = behind
        self.base = base
        self.overlay = Self.normalized(overlay, on: base)
        self.inheritedDirectories = inheritedDirectories
        self.changeCounts = changeCounts
    }

    init(
        root: String, branch: String?, layered: RollUp.Layered, ahead: Int? = nil, behind: Int? = nil,
        changeCounts: MenuChangeCounts? = nil
    ) {
        self.init(
            root: root, branch: branch, base: layered.base, overlay: layered.overlay, inheritedDirectories: layered.inheritedDirectories,
            ahead: ahead, behind: behind, changeCounts: changeCounts
        )
    }

    /// 相対パス → バッジ。最上位は空文字。
    ///
    /// 土台と差分をまとめた辞書を作るので、追跡ファイルの数に比例して時間とメモリがかかる。
    /// 1 件ずつ引くときは `badge(forRelativePath:)` を使う。
    public var badges: [String: BadgeState] {
        RollUp.flatten(base: base, overlay: overlay)
    }

    /// そのパス自身の値（引き継ぎは見ない）。
    private func storedBadge(_ path: String) -> BadgeState? {
        if let value = overlay[path] { return value }
        return base.contains(path) ? .clean : nil
    }

    public func badge(forRelativePath path: String) -> BadgeState {
        if let badge = storedBadge(path) { return badge }
        guard !inheritedDirectories.isEmpty else { return .none }
        // 近い親から 1 つずつ見る。見つかったところで止める。
        var current = Substring(path)
        while let parent = RollUp.parent(of: current) {
            if let inherited = inheritedDirectories[String(parent)] { return inherited }
            current = parent
        }
        return .none
    }

    /// - Parameter path: 正規化済みの絶対パス。リポジトリの外なら `.none`。
    public func badge(forAbsolutePath path: String) -> BadgeState {
        guard let relative = relativePath(for: path) else { return .none }
        return badge(forRelativePath: relative)
    }

    public func relativePath(for absolutePath: String) -> String? {
        if absolutePath == root { return "" }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard absolutePath.hasPrefix(prefix) else { return nil }
        return String(absolutePath.dropFirst(prefix.count))
    }

    /// コミットできる変更（競合・変更・追加）があるか。
    public var hasChanges: Bool {
        (storedBadge("") ?? .none) <= .added
    }

    /// 中身（各パスのバッジ・ブランチ名・上流との差・変更の数）が同じなら等しい。土台が同じものなら差分だけを比べる。
    public static func == (lhs: RepoSnapshot, rhs: RepoSnapshot) -> Bool {
        guard lhs.root == rhs.root, lhs.branch == rhs.branch, lhs.ahead == rhs.ahead, lhs.behind == rhs.behind,
              lhs.changeCounts == rhs.changeCounts, lhs.inheritedDirectories == rhs.inheritedDirectories else {
            return false
        }
        // 差分は「土台と違うものだけ」にそろえてあるので、土台が同じなら差分の一致が中身の一致と同じ。
        if lhs.base === rhs.base || lhs.base.paths == rhs.base.paths {
            return lhs.overlay == rhs.overlay
        }
        // 土台が違う（索引が変わった）ときは、まとめた辞書どうしを比べる。
        return lhs.badges == rhs.badges
    }

    /// 土台にあって「変更なし」と同じ値は差分から除く。
    private static func normalized(_ overlay: [String: BadgeState], on base: RollUp.CleanBase) -> [String: BadgeState] {
        guard overlay.contains(where: { $0.value == .clean && base.contains($0.key) }) else { return overlay }
        return overlay.filter { !($0.value == .clean && base.contains($0.key)) }
    }
}
