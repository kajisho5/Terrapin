import Foundation

/// 作業ツリーで途中になっている操作（Merge・Rebase などの途中）。メニューの先頭に出すために使う。
/// rawValue は Host と拡張のあいだの JSON に入る名前なので変えない。
public enum MenuOngoingOperation: String, Codable, CaseIterable, Sendable {
    case merge
    case rebase
    case cherryPick = "cherry-pick"
    case revert
    case bisect
    /// `git am` でパッチを当てている途中。
    case applyingPatches = "am"

    /// 画面に出す名前（Git の用語のまま）。
    public var title: String {
        switch self {
        case .merge: return "Merge"
        case .rebase: return "Rebase"
        case .cherryPick: return "Cherry-pick"
        case .revert: return "Revert"
        case .bisect: return "Bisect"
        case .applyingPatches: return "git am"
        }
    }

    /// 「進行中の操作」の画面（action `conflicts`）で続行・中止できるか。Bisect と git am はできない。
    public var isResumableInConflictsWindow: Bool {
        switch self {
        case .merge, .rebase, .cherryPick, .revert: return true
        case .bisect, .applyingPatches: return false
        }
    }

    /// スキップできるか（rebase と cherry-pick のみ。「進行中の操作」の画面と同じ）。
    public var canSkip: Bool {
        self == .rebase || self == .cherryPick
    }
}

/// 変更のあるファイルの数（`git status` に出た項目を、バッジの種類ごとに数えたもの）。無視されたものは数えない。
/// 未追跡のフォルダは、git が中身を並べずにフォルダ 1 行で返すので 1 つと数える。
/// JSON の名前はコマンドラインの `terrapin status --json` にもそのまま出るので変えない（docs/CLI.md）。
public struct MenuChangeCounts: Codable, Equatable, Sendable {
    public let conflicted: Int
    public let modified: Int
    /// 新規にステージしたもの。
    public let added: Int
    public let untracked: Int

    public init(conflicted: Int, modified: Int, added: Int, untracked: Int) {
        self.conflicted = conflicted
        self.modified = modified
        self.added = added
        self.untracked = untracked
    }

    /// 全部の合計（`git status --porcelain` の行の数と同じ）。
    public var total: Int { conflicted + modified + added + untracked }

    public static let zero = MenuChangeCounts(conflicted: 0, modified: 0, added: 0, untracked: 0)
}

/// ショートカットメニューを開いた場所の状況。Host が答え、拡張が覚えておく（メニューは待たずに返す必要があるため）。
public struct MenuContext: Codable, Equatable, Sendable {
    public let isInsideRepository: Bool
    public let repositoryRoot: String?
    /// 現在のブランチ名。ブランチ上にいない（detached）ときは nil。
    public let branch: String?
    /// コミットできる変更（競合・変更・追加）があるか。
    public let hasChanges: Bool
    /// 上流との差（送っていないコミット数・取り込んでいないコミット数）。上流が無いときは nil。
    /// JSON に無くても読めるよう省略可能にしてある（この項目を知らない古い Host とやり取りしても壊れない）。
    public let ahead: Int?
    public let behind: Int?
    /// 途中になっている操作。無ければ nil。
    /// JSON に無い（この項目を知らない古い Host）ときと、知らない名前（新しい Host が足した操作）のときも nil として読む。
    public let ongoingOperation: MenuOngoingOperation?
    /// 競合したファイル（`git status` の unmerged）が残っているか。途中の操作が無くても残ることがある（stash pop の競合など）。
    /// JSON に無い（この項目を知らない古い Host）ときは false として読む。
    public let hasConflicts: Bool
    /// 変更のあるファイルの数。Host がこのリポジトリの状態をまだ読めていない（git の準備中・読み取りの失敗）ときは nil。
    /// JSON に無い（この項目を知らない古い Host）ときも nil として読む。
    /// nil のときは、ほかの項目（branch・hasChanges など）も読めた値ではないので、表示に使う側はそれも区別すること。
    public let changes: MenuChangeCounts?
    /// リモート（origin）の URL から、Web のページの場所が分かるか（`RemoteWebRepository` を作れるホストか）。
    /// 分かるときだけ「リモートのページを開く」「リモートのリンクをコピー」を出す。URL そのものは渡さない（組み立てるのは Host）。
    /// JSON に無い（この項目を知らない古い Host）ときは false として読む。
    public let hasRemotePage: Bool
    /// フォルダの持ち主が今の利用者と違うため、git が状態の読み取りを断った（safe.directory）。
    /// このとき `changes` は nil で、branch なども読めた値ではない。
    /// JSON に無い（この項目を知らない古い Host）ときは false として読む。
    public let hasOwnershipProblem: Bool

    public init(
        isInsideRepository: Bool, repositoryRoot: String?, branch: String?, hasChanges: Bool,
        ahead: Int? = nil, behind: Int? = nil, ongoingOperation: MenuOngoingOperation? = nil, hasConflicts: Bool = false,
        changes: MenuChangeCounts? = nil, hasRemotePage: Bool = false, hasOwnershipProblem: Bool = false
    ) {
        self.isInsideRepository = isInsideRepository
        self.repositoryRoot = repositoryRoot
        self.branch = branch
        self.hasChanges = hasChanges
        self.ahead = ahead
        self.behind = behind
        self.ongoingOperation = ongoingOperation
        self.hasConflicts = hasConflicts
        self.changes = changes
        self.hasRemotePage = hasRemotePage
        self.hasOwnershipProblem = hasOwnershipProblem
    }

    private enum CodingKeys: String, CodingKey {
        case isInsideRepository, repositoryRoot, branch, hasChanges, ahead, behind, ongoingOperation, hasConflicts, changes
        case hasRemotePage
        case hasOwnershipProblem
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isInsideRepository = try container.decode(Bool.self, forKey: .isInsideRepository)
        repositoryRoot = try container.decodeIfPresent(String.self, forKey: .repositoryRoot)
        branch = try container.decodeIfPresent(String.self, forKey: .branch)
        hasChanges = try container.decode(Bool.self, forKey: .hasChanges)
        ahead = try container.decodeIfPresent(Int.self, forKey: .ahead)
        behind = try container.decodeIfPresent(Int.self, forKey: .behind)
        // 名前は文字列のまま読み、知らない名前は nil にする（列挙型として読むと、知らない名前で全体が読めなくなるため）。
        ongoingOperation = try container.decodeIfPresent(String.self, forKey: .ongoingOperation)
            .flatMap(MenuOngoingOperation.init(rawValue:))
        hasConflicts = try container.decodeIfPresent(Bool.self, forKey: .hasConflicts) ?? false
        changes = try container.decodeIfPresent(MenuChangeCounts.self, forKey: .changes)
        hasRemotePage = try container.decodeIfPresent(Bool.self, forKey: .hasRemotePage) ?? false
        hasOwnershipProblem = try container.decodeIfPresent(Bool.self, forKey: .hasOwnershipProblem) ?? false
    }

    public static let outside = MenuContext(isInsideRepository: false, repositoryRoot: nil, branch: nil, hasChanges: false)
}

/// ショートカットメニューから実行できる操作。rawValue は Host へ送る名前。
public enum MenuAction: String, CaseIterable, Sendable {
    case clone
    case initRepository = "init"
    case commit
    case sync
    case diff
    case pull
    case push
    case fetch
    case log
    case revert
    case switchBranch = "switch"
    case createBranch = "branch"
    case stashSave = "stash-save"
    case stashPop = "stash-pop"
    case add
    case ignore
    case settings
    // ここから下は後から足した操作。番号（tag）がずれないよう、必ず末尾に足すこと。
    case merge
    case rebase
    case reflog
    case conflicts
    case createTag = "tag"
    case refBrowser = "refs"
    case remotes
    case blame
    case bisect
    case export
    case createPatch = "create-patch"
    case applyPatch = "apply-patch"
    case cleanup
    case remove
    case rename
    case status
    case submodules
    case worktrees
    case lfs
    case revisionGraph = "revision-graph"
    case repoBrowser = "repo-browser"
    case requestPull = "request-pull"
    case daemon
    case svn
    case move
    case info
    /// 選んだファイル・フォルダの、リモート（origin）の Web のページを既定のブラウザで開く。
    case openRemotePage = "open-remote-page"
    /// 同じページの URL をクリップボードに入れる。
    case copyRemoteLink = "copy-remote-link"
    /// 持ち主の違うフォルダを、確認のうえで `safe.directory` に足す。
    case safeDirectory = "safe-directory"
    /// 取り込み済みの手元のブランチを、選んでまとめて消す画面（Clean Up Branches）。
    case branchCleanup = "branch-cleanup"
    /// Terrapin で行った直前の操作を、確かめてから取り消す画面（Undo Last Operation）。
    case undoLast = "undo-last"

    /// Finder に渡したメニュー項目から操作を引くための番号（Finder はタイトル・タグ・画像しか保持しない）。
    public var tag: Int {
        (Self.allCases.firstIndex(of: self) ?? 0) + 1
    }

    public init?(tag: Int) {
        guard tag >= 1, tag <= Self.allCases.count else { return nil }
        self = Self.allCases[tag - 1]
    }
}

public indirect enum MenuEntry: Equatable, Sendable {
    case action(MenuAction, title: String)
    case separator
    case submenu(title: String, entries: [MenuEntry])
    /// 押せない情報の行（ツールバーのメニューの先頭に出すブランチ名など）。
    case info(title: String)
}

/// 状況に応じたメニューの中身を決める。
public enum MenuModel {
    public static let submenuTitle = "Terrapin"

    /// - Parameters:
    ///   - context: ショートカットメニューを開いた場所の状況。まだ分かっていないときは nil。
    ///   - selection: 選択されている項目のバッジ状態（項目を選ばずにショートカットメニューを開いたときは空）。
    ///   - folder: 項目を選ばずに開いたときの、開いているフォルダ自身のバッジ状態。分からなければ nil。
    public static func entries(context: MenuContext?, selection: [BadgeState], folder: BadgeState? = nil) -> [MenuEntry] {
        guard let context else {
            // 状況がまだ届いていない。誤った操作を出さないよう、設定だけにする。
            return [.submenu(title: submenuTitle, entries: [.action(.settings, title: "Settings...")])]
        }
        guard context.isInsideRepository else {
            return [
                .action(.clone, title: "Git Clone..."),
                .action(.initRepository, title: "Git Create repository here (init)"),
            ]
        }

        // 持ち主が違うと git が何も読ませないので、どの操作も同じ理由で失敗する。理由と直し方の入口だけを出す。
        if context.hasOwnershipProblem {
            return ownershipEntries() + [.submenu(title: submenuTitle, entries: [.action(.settings, title: "Settings...")])]
        }

        let hasChangedSelection = selection.contains { $0 == .conflict || $0 == .modified || $0 == .added }
        let hasUntrackedSelection = selection.contains(.untracked)
        let hasConflictSelection = selection.contains(.conflict)
        /// 追跡中の項目（変更なし・変更・追加・競合）を選んでいるか。
        let hasTrackedSelection = selection.contains { $0 == .clean || $0 == .modified || $0 == .added || $0 == .conflict }
        /// ファイル 1 つだけを選んでいるか（行ごとの履歴を見る Blame 用）。
        let hasSingleTrackedSelection = selection.count == 1 && hasTrackedSelection

        // 途中の操作があれば、その情報と続きの操作を先頭に出す。
        var top: [MenuEntry] = ongoingEntries(context.ongoingOperation)
        top += [
            .action(.commit, title: context.branch.map { "Git Commit -> \"\($0)\"..." } ?? "Git Commit..."),
            .action(.sync, title: "Git Sync (Pull / Push)..."),
        ]
        if hasChangedSelection { top.append(.action(.diff, title: "Diff")) }
        // Resolve Conflicts... はメニュー全体で 1 回だけ出す。出す場所は、途中の操作の欄 → 最上位（競合したファイルを選んだとき）
        // → 下位メニュー（途中の操作は無いが競合したファイルが残っているとき。stash pop の競合など）の順に決める。
        // 競合も途中の操作も無いときは出さない（開いても「途中の操作はありません」と出るだけのため）。
        let resolveInOngoing = context.ongoingOperation?.isResumableInConflictsWindow == true
        let resolveAtTop = !resolveInOngoing && hasConflictSelection
        let resolveInSubmenu = !resolveInOngoing && !resolveAtTop && context.hasConflicts
        if resolveAtTop {
            top.append(.action(.conflicts, title: "Resolve Conflicts..."))
        }

        var sub: [MenuEntry] = [
            .action(.pull, title: "Pull..."),
            .action(.push, title: "Push..."),
            .action(.fetch, title: "Fetch..."),
            .separator,
            .action(.status, title: "Check for Modifications"),
            .action(.log, title: "Show Log"),
            .action(.reflog, title: "Show Reflog"),
            .action(.undoLast, title: "Undo Last Operation..."),
        ]
        if hasSingleTrackedSelection { sub.append(.action(.blame, title: "Blame")) }
        if selection.count == 1 { sub.append(.action(.info, title: "Properties...")) }
        if offersRemotePage(context: context, selection: selection, folder: folder) {
            sub += [
                .action(.openRemotePage, title: remotePageTitle),
                .action(.copyRemoteLink, title: remoteLinkTitle),
            ]
        }
        if context.hasChanges { sub.append(.action(.revert, title: "Revert...")) }
        sub += [
            .separator,
            .action(.switchBranch, title: "Switch / Checkout..."),
            .action(.createBranch, title: "Create Branch..."),
            .action(.createTag, title: "Create Tag..."),
            .action(.merge, title: "Merge..."),
            .action(.rebase, title: "Rebase..."),
            .action(.refBrowser, title: "Browse References..."),
            .action(.branchCleanup, title: "Clean Up Branches..."),
            .action(.revisionGraph, title: "Revision Graph"),
            .action(.repoBrowser, title: "Repo-browser"),
            .action(.remotes, title: "Remotes..."),
            .separator,
            .action(.stashSave, title: "Stash Save..."),
            .action(.stashPop, title: "Stash List / Pop..."),
        ]
        if hasUntrackedSelection {
            sub += [.separator, .action(.add, title: "Add"), .action(.ignore, title: "Add to .gitignore...")]
        }
        if hasTrackedSelection {
            sub += [
                .separator, .action(.rename, title: "Rename..."), .action(.move, title: "Move..."),
                .action(.remove, title: "Delete..."),
            ]
        }
        sub.append(.separator)
        if resolveInSubmenu { sub.append(.action(.conflicts, title: "Resolve Conflicts...")) }
        sub += [
            .action(.bisect, title: "Bisect..."),
            .action(.cleanup, title: "Clean up..."),
            .action(.createPatch, title: "Create Patch..."),
            .action(.applyPatch, title: "Apply Patch..."),
            .action(.export, title: "Export..."),
            .action(.requestPull, title: "Request Pull..."),
            .action(.daemon, title: "Daemon..."),
            .action(.svn, title: "git svn..."),
            .separator,
            .action(.submodules, title: "Submodules..."),
            .action(.worktrees, title: "Worktrees..."),
            .action(.lfs, title: "Git LFS..."),
            .separator,
            .action(.settings, title: "Settings..."),
        ]

        top.append(.submenu(title: submenuTitle, entries: sub))
        return top
    }

    // MARK: - リモートのページ

    /// 「リモートのページを開く」の項目名。
    public static var remotePageTitle: String { tr("リモートのページを開く") }
    /// 「リモートのリンクをコピー」の項目名。
    public static var remoteLinkTitle: String { tr("リモートのリンクをコピー") }

    /// リモートのページの 2 項目を出すか。
    ///
    /// - リモートのページの場所が分かるリポジトリだけ。
    /// - 項目を 1 つ選んでいるときは、追跡中のもの（変更なし・変更・追加・競合）だけ。未追跡・無視のものはリモートに無い。
    /// - 項目を選ばずに開いたときは、開いているフォルダが対象。そのフォルダが未追跡・無視と分かっているときは出さない。
    /// - 2 つ以上選んでいるときは出さない（開くページを 1 つに決められない）。
    ///
    /// ここで出しても、HEAD のコミットに無いもの（新しく追加してまだコミットしていないものなど）は、押したときに Host が知らせる。
    static func offersRemotePage(context: MenuContext, selection: [BadgeState], folder: BadgeState?) -> Bool {
        guard context.hasRemotePage else { return false }
        switch selection.count {
        case 0: return folder != .untracked && folder != .ignored
        case 1: return [.clean, .modified, .added, .conflict].contains(selection[0])
        default: return false
        }
    }

    // MARK: - ツールバーのメニュー

    public static let toolbarItemName = "Terrapin"
    public static let toolbarToolTip = tr("Terrapin: ブランチと同期状況")

    /// Finder のツールバー項目を押したときのメニュー。
    /// - Parameter context: いま開いているフォルダの状況。まだ分かっていない・監視フォルダの外（対象が無い）ときは nil。
    public static func toolbarEntries(context: MenuContext?) -> [MenuEntry] {
        let settings = MenuEntry.action(.settings, title: "Settings...")
        guard let context else { return [settings] }
        guard context.isInsideRepository else {
            return [
                .action(.clone, title: "Git Clone..."),
                .action(.initRepository, title: "Git Create repository here (init)"),
                .separator,
                settings,
            ]
        }
        // 持ち主が違うと状態を読めていない。ブランチ名や「変更なし」は出さない（読めた値ではないため）。
        if context.hasOwnershipProblem { return ownershipEntries() + [settings] }
        var entries: [MenuEntry] = ongoingEntries(context.ongoingOperation)
        entries += [.info(title: context.branch.map { tr("ブランチ: \($0)") } ?? tr("ブランチ: （ブランチ上にいません）"))]
        if let text = upstreamText(ahead: context.ahead, behind: context.behind) {
            entries.append(.info(title: tr("上流との差: \(text)")))
        }
        entries += [
            .info(title: context.hasChanges ? tr("変更あり") : tr("変更なし")),
            .separator,
            .action(.commit, title: context.branch.map { "Git Commit -> \"\($0)\"..." } ?? "Git Commit..."),
            .action(.sync, title: "Git Sync (Pull / Push)..."),
            .action(.pull, title: "Pull..."),
            .action(.push, title: "Push..."),
            .separator,
            .action(.log, title: "Show Log"),
            .action(.status, title: "Check for Modifications"),
            .action(.switchBranch, title: "Switch / Checkout..."),
            .separator,
            settings,
        ]
        return entries
    }

    // MARK: - 持ち主の違うフォルダ

    /// 持ち主の違うフォルダで出す情報の行。
    public static let ownershipTitle = tr("持ち主の違うフォルダのため、git が状態を読ませません")
    /// 確認の画面を開く項目の名前（エラーの案内の文でも、この名前で指す）。
    public static let trustFolderTitle = "Trust This Folder (safe.directory)..."

    /// 持ち主の違うフォルダで、メニューの先頭に出す欄（最後に区切り線）。
    public static func ownershipEntries() -> [MenuEntry] {
        [.info(title: ownershipTitle), .action(.safeDirectory, title: trustFolderTitle), .separator]
    }

    // MARK: - 途中の操作

    /// 途中の操作の情報の行（例: 「Merge の途中です」）。
    public static func ongoingTitle(_ operation: MenuOngoingOperation) -> String {
        tr("\(operation.title) の途中です")
    }

    /// ショートカットメニューとツールバーのメニューの先頭に出す、途中の操作の欄（最後に区切り線）。途中の操作が無ければ空。
    ///
    /// 続行・スキップ・中止は、画面なしで直接実行すると競合の残りや結果を確かめられないため、
    /// どれも「進行中の操作」の画面（`conflicts`）を開く。押した項目の名前で、その画面で何をするかを示す。
    /// Bisect の途中なら Bisect の画面（`bisect`）を出す。
    public static func ongoingEntries(_ operation: MenuOngoingOperation?) -> [MenuEntry] {
        guard let operation else { return [] }
        var entries: [MenuEntry] = [.info(title: ongoingTitle(operation))]
        if operation.isResumableInConflictsWindow {
            entries.append(.action(.conflicts, title: "Resolve Conflicts..."))
            entries.append(.action(.conflicts, title: "Continue \(operation.title)..."))
            if operation.canSkip { entries.append(.action(.conflicts, title: "Skip Current Commit...")) }
            entries.append(.action(.conflicts, title: "Abort \(operation.title)..."))
        } else if operation == .bisect {
            entries.append(.action(.bisect, title: "Bisect..."))
        }
        entries.append(.separator)
        return entries
    }

    /// 上流との差を `↑2 ↓1` の形にする。差が無ければ「最新」。上流が無い（どちらかが nil）なら nil。
    public static func upstreamText(ahead: Int?, behind: Int?) -> String? {
        guard let ahead, let behind else { return nil }
        if ahead == 0 && behind == 0 { return tr("最新") }
        var parts: [String] = []
        if ahead > 0 { parts.append("↑\(ahead)") }
        if behind > 0 { parts.append("↓\(behind)") }
        return parts.joined(separator: " ")
    }
}
