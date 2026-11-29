import Foundation

/// 使う git の場所を決める。
public struct GitBinaryLocator {
    public static let defaultCandidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]

    private let isExecutable: (String) -> Bool
    private let hasCommandLineTools: () -> Bool

    /// - Parameters:
    ///   - isExecutable: そのパスが実行できるファイルかどうか。
    ///   - hasCommandLineTools: Xcode の開発ツールが入っているか。`/usr/bin/git` は入っていないと
    ///     実行時に OS のインストール案内が出るだけなので、候補から外す判断に使う。
    public init(
        isExecutable: @escaping (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        hasCommandLineTools: @escaping () -> Bool = GitBinaryLocator.xcodeSelectSucceeds
    ) {
        self.isExecutable = isExecutable
        self.hasCommandLineTools = hasCommandLineTools
    }

    /// ユーザー指定 → Homebrew（Apple シリコン）→ Homebrew（Intel）→ システム の順で探す。
    public func locate(userPath: String? = nil) -> String? {
        var candidates = Self.defaultCandidates
        if let userPath, !userPath.isEmpty { candidates.insert(userPath, at: 0) }
        for path in candidates where isExecutable(path) {
            if path == "/usr/bin/git" && !hasCommandLineTools() { continue }
            return path
        }
        return nil
    }

    public static func xcodeSelectSucceeds() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
