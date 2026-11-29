import Foundation

/// 右クリックされた場所の状況。Host が答え、拡張が覚えておく（メニューは待たずに返す必要があるため）。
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

    public init(
        isInsideRepository: Bool, repositoryRoot: String?, branch: String?, hasChanges: Bool,
        ahead: Int? = nil, behind: Int? = nil
    ) {
        self.isInsideRepository = isInsideRepository
        self.repositoryRoot = repositoryRoot
        self.branch = branch
        self.hasChanges = hasChanges
        self.ahead = ahead
        self.behind = behind
    }

    public static let outside = MenuContext(isInsideRepository: false, repositoryRoot: nil, branch: nil, hasChanges: false)
}

/// 右クリックメニューから実行できる操作。rawValue は Host へ送る名前。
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
    ///   - context: 右クリックされた場所の状況。まだ分かっていないときは nil。
    ///   - selection: 選択されている項目のバッジ状態（項目を選ばずに右クリックしたときは空）。
    public static func entries(context: MenuContext?, selection: [BadgeState]) -> [MenuEntry] {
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

        let hasChangedSelection = selection.contains { $0 == .conflict || $0 == .modified || $0 == .added }
        let hasUntrackedSelection = selection.contains(.untracked)
        let hasConflictSelection = selection.contains(.conflict)
        /// 追跡中の項目（変更なし・変更・追加・競合）を選んでいるか。
        let hasTrackedSelection = selection.contains { $0 == .clean || $0 == .modified || $0 == .added || $0 == .conflict }
        /// ファイル 1 つだけを選んでいるか（行ごとの履歴を見る Blame 用）。
        let hasSingleTrackedSelection = selection.count == 1 && hasTrackedSelection

        var top: [MenuEntry] = [
            .action(.commit, title: context.branch.map { "Git Commit -> \"\($0)\"..." } ?? "Git Commit..."),
            .action(.sync, title: "Git Sync (Pull / Push)..."),
        ]
        if hasChangedSelection { top.append(.action(.diff, title: "Diff")) }
        if hasConflictSelection { top.append(.action(.conflicts, title: "Resolve Conflicts...")) }

        var sub: [MenuEntry] = [
            .action(.pull, title: "Pull..."),
            .action(.push, title: "Push..."),
            .action(.fetch, title: "Fetch..."),
            .separator,
            .action(.status, title: "Check for Modifications"),
            .action(.log, title: "Show Log"),
            .action(.reflog, title: "Show Reflog"),
        ]
        if hasSingleTrackedSelection { sub.append(.action(.blame, title: "Blame")) }
        if selection.count == 1 { sub.append(.action(.info, title: "Properties...")) }
        if context.hasChanges { sub.append(.action(.revert, title: "Revert...")) }
        sub += [
            .separator,
            .action(.switchBranch, title: "Switch / Checkout..."),
            .action(.createBranch, title: "Create Branch..."),
            .action(.createTag, title: "Create Tag..."),
            .action(.merge, title: "Merge..."),
            .action(.rebase, title: "Rebase..."),
            .action(.refBrowser, title: "Browse References..."),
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
        sub += [
            .separator,
            .action(.conflicts, title: "Resolve Conflicts..."),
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

    // MARK: - ツールバーのメニュー

    public static let toolbarItemName = "Terrapin"
    public static let toolbarToolTip = "Terrapin: ブランチと同期状況"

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
        var entries: [MenuEntry] = [.info(title: context.branch.map { "ブランチ: \($0)" } ?? "ブランチ: （ブランチ上にいません）")]
        if let text = upstreamText(ahead: context.ahead, behind: context.behind) {
            entries.append(.info(title: "上流との差: \(text)"))
        }
        entries += [
            .info(title: context.hasChanges ? "変更あり" : "変更なし"),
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

    /// 上流との差を `↑2 ↓1` の形にする。差が無ければ「最新」。上流が無い（どちらかが nil）なら nil。
    public static func upstreamText(ahead: Int?, behind: Int?) -> String? {
        guard let ahead, let behind else { return nil }
        if ahead == 0 && behind == 0 { return "最新" }
        var parts: [String] = []
        if ahead > 0 { parts.append("↑\(ahead)") }
        if behind > 0 { parts.append("↓\(behind)") }
        return parts.joined(separator: " ")
    }
}
