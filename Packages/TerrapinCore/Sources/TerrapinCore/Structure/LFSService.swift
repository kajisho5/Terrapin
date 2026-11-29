import Foundation

/// Git LFS が使えるか。
public enum LFSAvailability: Equatable, Sendable {
    case available(version: String)
    /// 入っていない、または動かない。`reason` は git の標準エラー。
    case unavailable(reason: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

/// Git LFS の操作。LFS が入っていない環境では `availability()` が `.unavailable` を返す。
/// それ以外の関数は、入っていないと git のエラー（`GitError`）で失敗する。
public struct LFSService: Sendable {
    public let runner: GitRunner
    public let root: String
    public let extraGitArguments: [String]

    public init(runner: GitRunner, root: String, extraGitArguments: [String] = []) {
        self.runner = runner
        self.root = root
        self.extraGitArguments = extraGitArguments
    }

    @discardableResult
    private func git(_ arguments: [String], readOnly: Bool = false) async throws -> GitCommandResult {
        try await runner.run(extraGitArguments + arguments, in: root, readOnly: readOnly)
    }

    /// `git lfs version` が成功するかで判断する。入っていなくても例外にはしない。
    /// git 自体を起動できないときは、LFS の問題ではないので `GitError` を投げる。
    public func availability() async throws -> LFSAvailability {
        do {
            let result = try await git(["lfs", "version"], readOnly: true)
            let text = String(decoding: result.stdout, as: UTF8.self)
            let line = text.split(separator: "\n").first.map(String.init) ?? ""
            return .available(version: line.trimmingCharacters(in: .whitespaces))
        } catch let error as GitError where error.kind != .launchFailed {
            return .unavailable(reason: error.stderr)
        }
    }

    // MARK: 一覧

    /// LFS で管理されているファイル。
    public func files() async throws -> [LFSFile] {
        try LFSParser.parseFiles(try await git(["lfs", "ls-files", "--json"], readOnly: true).stdout)
    }

    /// 追跡パターン（除外を含む）。
    public func trackedPatterns() async throws -> [LFSTrackedPattern] {
        let result = try await git(["lfs", "track"], readOnly: true)
        return LFSParser.parseTrackedPatterns(String(decoding: result.stdout, as: UTF8.self))
    }

    // MARK: 操作

    /// 追跡パターンを `.gitattributes` に追加する。コミットはしない。
    public func track(pattern: String) async throws {
        try await git(["lfs", "track", "--", pattern])
    }

    /// 未取得の実体を取得して作業ツリーに反映する。`paths` が空なら全部。
    public func pull(paths: [String] = []) async throws {
        try await git(["lfs", "pull"] + (try includeArguments(paths)))
    }

    /// 実体を LFS の保管場所へ取得するだけで、作業ツリーは変えない。
    public func fetch(paths: [String] = []) async throws {
        try await git(["lfs", "fetch"] + (try includeArguments(paths)))
    }

    /// `--include` はカンマ区切りで複数を受け取るので、カンマを含むパスは渡せない。
    private func includeArguments(_ paths: [String]) throws -> [String] {
        if let bad = paths.first(where: { $0.contains(",") }) { throw StructureError.unsupportedPath(bad) }
        guard !paths.isEmpty else { return [] }
        // 濁点つきの文字などは、合成済み（NFC）と分離（NFD）で別の文字列になる。
        // git-lfs がどちらの形で比べるかは環境で違いうるため、両方の形を渡す。
        var patterns: [String] = []
        for path in paths {
            for form in [path.precomposedStringWithCanonicalMapping, path.decomposedStringWithCanonicalMapping]
            where !patterns.contains(where: { Array($0.unicodeScalars) == Array(form.unicodeScalars) }) {
                patterns.append(form)
            }
        }
        return ["--include=" + patterns.joined(separator: ",")]
    }

    // MARK: ロック

    public func locks() async throws -> [LFSLock] {
        try LFSParser.parseLocks(try await git(["lfs", "locks", "--json"], readOnly: true).stdout)
    }

    public func lock(path: String) async throws {
        try await git(["lfs", "lock", "--", path])
    }

    /// - Parameter force: 他の人が取ったロックも解除する。
    public func unlock(path: String, force: Bool = false) async throws {
        try await git(["lfs", "unlock"] + (force ? ["--force"] : []) + ["--", path])
    }
}
