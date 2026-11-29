import Foundation

/// 右クリックされた場所の状況。Host が答え、拡張が覚えておく（メニューは待たずに返す必要があるため）。
public struct MenuContext: Codable, Equatable, Sendable {
    public let isInsideRepository: Bool
    public let repositoryRoot: String?
    /// 現在のブランチ名。ブランチ上にいない（detached）ときは nil。
    public let branch: String?
    /// コミットできる変更（競合・変更・追加）があるか。
    public let hasChanges: Bool

    public init(isInsideRepository: Bool, repositoryRoot: String?, branch: String?, hasChanges: Bool) {
        self.isInsideRepository = isInsideRepository
        self.repositoryRoot = repositoryRoot
        self.branch = branch
        self.hasChanges = hasChanges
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

        var top: [MenuEntry] = [
            .action(.commit, title: context.branch.map { "Git Commit -> \"\($0)\"..." } ?? "Git Commit..."),
            .action(.sync, title: "Git Sync (Pull / Push)..."),
        ]
        if hasChangedSelection { top.append(.action(.diff, title: "Diff")) }

        var sub: [MenuEntry] = [
            .action(.pull, title: "Pull..."),
            .action(.push, title: "Push..."),
            .action(.fetch, title: "Fetch..."),
            .separator,
            .action(.log, title: "Show Log"),
        ]
        if context.hasChanges { sub.append(.action(.revert, title: "Revert...")) }
        sub += [
            .separator,
            .action(.switchBranch, title: "Switch / Checkout..."),
            .action(.createBranch, title: "Create Branch..."),
            .action(.stashSave, title: "Stash Save..."),
            .action(.stashPop, title: "Stash Pop..."),
        ]
        if hasUntrackedSelection {
            sub += [.separator, .action(.add, title: "Add"), .action(.ignore, title: "Add to .gitignore")]
        }
        sub += [.separator, .action(.settings, title: "Settings...")]

        top.append(.submenu(title: submenuTitle, entries: sub))
        return top
    }
}
