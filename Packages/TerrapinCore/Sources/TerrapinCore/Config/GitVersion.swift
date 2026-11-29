import Foundation

/// git のバージョン（major.minor.patch）。
public struct GitVersion: Equatable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    /// このアプリが前提にする最低のバージョン。
    public static let minimumSupported = GitVersion(major: 2, minor: 31, patch: 0)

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

    /// `minimumSupported`（2.31）以上か。
    public var isSupported: Bool { self >= Self.minimumSupported }

    public var description: String { "\(major).\(minor).\(patch)" }
}
