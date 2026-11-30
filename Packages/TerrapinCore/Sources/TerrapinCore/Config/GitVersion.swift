import Foundation

/// git のバージョン（major.minor.patch）。
public struct GitVersion: Equatable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    /// このアプリが前提にする最低のバージョン。`GitFeature.allCases` のうち必須のもの（`isRequired`）の中で
    /// 最も新しいものに合わせる（いまは `worktree list -z` の 2.36）。必須でない機能は、使う前に個別に確かめる。
    public static let minimumSupported = GitVersion(major: 2, minor: 36, patch: 0)

    public init(major: Int, minor: Int, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// `git version` の出力から読む。
    /// `git version 2.43.0`、`git version 2.39.5 (Apple Git-154)`、`git version 2.45.1.windows.1`、
    /// `git version 2.30` のような表記に対応する。patch が無いときは 0。
    public init?(parsing output: String) {
        guard let range = output.range(of: #"git version (\d+)\.(\d+)(?:\.(\d+))?"#, options: .regularExpression) else {
            return nil
        }
        let numbers = output[range].dropFirst("git version ".count)
            .split(separator: ".", omittingEmptySubsequences: true)
            .compactMap { Int($0) }
        guard numbers.count >= 2 else { return nil }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers.count > 2 ? numbers[2] : 0)
    }

    public static func < (lhs: GitVersion, rhs: GitVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    /// 指定したバージョン以上か。
    public func isAtLeast(major: Int, minor: Int, patch: Int = 0) -> Bool {
        self >= GitVersion(major: major, minor: minor, patch: patch)
    }

    /// `minimumSupported` 以上か。
    public var isSupported: Bool { self >= Self.minimumSupported }

    public var description: String { "\(major).\(minor).\(patch)" }
}

/// 機能ごとに必要な git の最低バージョン。根拠は git の公式リリースノート（Documentation/RelNotes）と
/// 各バージョンのコマンド文書。`minimumSupported` は、必須の機能（`isRequired`）の最大値以上でなければならない。
public enum GitFeature: CaseIterable, Sendable {
    /// `--end-of-options`（利用者の入力をオプションと取り違えさせない）。rev-parse は 2.30、他のコマンドは 2.24。
    case endOfOptions
    /// `git config --show-scope`。
    case configShowScope
    /// `git add/reset/checkout/commit --pathspec-from-file`、`--pathspec-file-nul`。
    case pathspecFromFile
    /// `git switch`、`git switch --no-guess`。
    case switchCommand
    /// `git tag --no-sign`。
    case tagNoSign
    /// `git config --type=bool`。
    case configType
    /// `git rebase --rebase-merges`。
    case rebaseMerges
    /// `git rebase --reapply-cherry-picks`。
    case rebaseReapplyCherryPicks
    /// `git rev-parse --path-format=absolute`。
    case revParsePathFormat
    /// `git log/show/diff-tree --diff-merges=first-parent`。
    case diffMerges
    /// `git worktree list --porcelain -z`（パスに改行や引用符があっても壊れない出力）。
    case worktreeListNUL
    /// 組み込みのファイル監視（`core.fsmonitor=true` と `git fsmonitor--daemon`）。macOS と Windows で 2.37 から
    /// （GitHub の「Highlights from Git 2.37」）。必須ではなく、使えないときは「大きなリポジトリを速くする」を出さない。
    /// バージョンが足りても、組み込まれていないビルドがあるので `FSMonitorSupport` でもう一段確かめる。
    case builtinFSMonitor
    /// `git merge-tree --write-tree`（作業ツリーと索引に触れずに試し合わせる）。2.38 から（RelNotes/2.38.0）。
    /// 必須ではなく、使えないときは Merge の画面に「競合しそうか」を出さない（`MergePreviewService`）。
    case mergeTreeWriteTree
    /// `git merge-tree --merge-base=<コミット>`（Cherry-pick・Revert・Rebase を 1 コミットずつ模す）。
    /// 2.40 から（RelNotes/2.40.0）。必須ではなく、使えないときは該当の画面に「競合しそうか」を出さない。
    case mergeTreeMergeBase
    /// `git rebase --update-refs`（載せ替える範囲を指しているブランチも一緒に動かす）。2.38 から
    /// （RelNotes/2.38.0:「"git rebase -i" learns to update branches whose tip appear in the rebased range with
    /// "--update-refs" option.」）。必須ではなく、使えないときは Rebase の画面の選択肢を無効にして理由を出す。
    case rebaseUpdateRefs
    /// `git clone --filter=<指定>`（部分クローン）。2.17.0 の builtin/clone.c からあり、受け取ったものの確かめ方が
    /// 2.19 で直った（RelNotes/2.19.0:「Partial clone support of "git clone" has been updated to correctly validate
    /// the objects it receives from the other side.」）。`--depth` はそれよりずっと前からある。
    case cloneFilter
    /// `git maintenance start`・`stop` が macOS の launchd（launchctl）を使う。`register`・`unregister`・`start`・`stop` は
    /// 2.30、cron 以外の仕組みは 2.31 から（RelNotes/2.31.0:「"git maintenance" learned to drive scheduled maintenance
    /// on platforms whose native scheduling methods are not 'cron'.」）。
    case maintenanceLaunchctl
    /// 設定で書くフック（`hook.<名前>.command`・`hook.<名前>.event`・`hook.<名前>.enabled`）。2.54 から
    /// （https://git-scm.com/docs/git-hook/2.54.0 にこの 3 つの設定があり、2.53.0 の文書にはない）。
    /// 必須ではなく、使えない git では設定のフックを一覧に出さない（`GitHooksService`）。
    case configuredHooks
    /// `hook.<出来事>.enabled=false`（その出来事のフックを全部止める）。2.55 から
    /// （https://git-scm.com/docs/git-hook の文書が 2.55.0 で変わり、2.54.0 の文書にはこの設定がない）。
    case hookEventSwitch

    /// アプリが動くのに欠かせない機能か。false の機能は、使う前にバージョンを確かめてから使う。
    public var isRequired: Bool {
        switch self {
        case .builtinFSMonitor, .mergeTreeWriteTree, .mergeTreeMergeBase, .rebaseUpdateRefs, .configuredHooks,
             .hookEventSwitch:
            return false
        default: return true
        }
    }

    public var minimumVersion: GitVersion {
        switch self {
        case .endOfOptions: return GitVersion(major: 2, minor: 30)
        case .configShowScope: return GitVersion(major: 2, minor: 26)
        case .pathspecFromFile: return GitVersion(major: 2, minor: 25)
        case .switchCommand: return GitVersion(major: 2, minor: 23)
        case .tagNoSign: return GitVersion(major: 2, minor: 23)
        case .configType: return GitVersion(major: 2, minor: 18)
        case .rebaseMerges: return GitVersion(major: 2, minor: 18)
        case .rebaseReapplyCherryPicks: return GitVersion(major: 2, minor: 27)
        case .revParsePathFormat: return GitVersion(major: 2, minor: 31)
        case .diffMerges: return GitVersion(major: 2, minor: 31)
        case .worktreeListNUL: return GitVersion(major: 2, minor: 36)
        case .builtinFSMonitor: return GitVersion(major: 2, minor: 37)
        case .mergeTreeWriteTree: return GitVersion(major: 2, minor: 38)
        case .mergeTreeMergeBase: return GitVersion(major: 2, minor: 40)
        case .rebaseUpdateRefs: return GitVersion(major: 2, minor: 38)
        case .cloneFilter: return GitVersion(major: 2, minor: 19)
        case .maintenanceLaunchctl: return GitVersion(major: 2, minor: 31)
        case .configuredHooks: return GitVersion(major: 2, minor: 54)
        case .hookEventSwitch: return GitVersion(major: 2, minor: 55)
        }
    }
}

extension GitVersion {
    /// この機能を使えるバージョンか。
    public func supports(_ feature: GitFeature) -> Bool { self >= feature.minimumVersion }
}
