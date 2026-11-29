import Foundation

/// git のバージョン（major.minor.patch）。
public struct GitVersion: Equatable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    /// このアプリが前提にする最低のバージョン。`GitFeature.allCases` の中で最も新しいものに合わせる
    /// （いまは `worktree list -z` の 2.36）。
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
/// 各バージョンのコマンド文書。`minimumSupported` はこの表の最大値以上でなければならない。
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
        }
    }
}

extension GitVersion {
    /// この機能を使えるバージョンか。
    public func supports(_ feature: GitFeature) -> Bool { self >= feature.minimumVersion }
}
