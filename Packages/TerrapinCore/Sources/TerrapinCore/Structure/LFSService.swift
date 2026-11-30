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
    ///
    /// パスを指定したときは、git-lfs の「名前で絞る」指定（`--include` / `lfs.fetchinclude`）を使わない。
    /// macOS の git-lfs では、濁点つきの文字（「ゴ」など）を含む名前がこの指定に一致しないことを確認したため
    /// （引数で渡しても環境変数で渡しても同じ）。代わりに、ファイルごとに git-lfs の変換（smudge）を直接使う。
    public func pull(paths: [String] = []) async throws {
        guard !paths.isEmpty else {
            try await git(["lfs", "pull"])
            return
        }
        for path in paths {
            try await materialize(path: path, replaceWorkingFile: true)
        }
    }

    /// 実体を LFS の保管場所へ取得するだけで、作業ツリーは変えない。`paths` が空なら全部。
    public func fetch(paths: [String] = []) async throws {
        guard !paths.isEmpty else {
            try await git(["lfs", "fetch"])
            return
        }
        for path in paths {
            try await materialize(path: path, replaceWorkingFile: false)
        }
    }

    /// 作業ツリーのファイルがポインタなら、実体を取得する。すでに実体なら何もしない。
    /// - Parameter replaceWorkingFile: true なら作業ツリーのファイルを実体に置き換える。false なら取得だけ行う。
    private func materialize(path: String, replaceWorkingFile: Bool) async throws {
        let fileURL = URL(fileURLWithPath: root).appendingPathComponent(path)
        // ポインタは小さいテキストなので、大きなファイル（＝すでに実体）は読み込まずに済ませる。
        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size <= LFSPointer.maximumSize else { return }
        let pointerData = try Data(contentsOf: fileURL)
        guard LFSPointer.parse(pointerData) != nil else { return }

        // 置き換えたあと、git の索引に「このファイルは変わっていない」と覚え直させる必要がある（下の説明を参照）。
        // それをしてよいのは、作業ツリーのポインタが索引の内容と同じとき（＝利用者の未ステージの変更ではないとき）だけ。
        var matchesIndex = false
        if replaceWorkingFile {
            let working = try await git(["--literal-pathspecs", "hash-object", "--no-filters", "--", path], readOnly: true)
            let staged = try await git(["--literal-pathspecs", "ls-files", "-s", "-z", "--", path], readOnly: true)
            let workingHash = String(decoding: working.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            // `<mode> <hash> <stage>\t<path>\0`
            let stagedFields = String(decoding: staged.stdout, as: UTF8.self).split(separator: " ")
            matchesIndex = stagedFields.count >= 2 && !workingHash.isEmpty && stagedFields[1] == Substring(workingHash)
        }

        let arguments = GitRunner.fullArguments(extraGitArguments + ["lfs", "smudge", "--", path], readOnly: false)
        let output = fileURL.deletingLastPathComponent()
            .appendingPathComponent(".terrapin-lfs-\(UUID().uuidString)")
        let gitPath = runner.gitPath
        let environment = runner.baseEnvironment
        let directory = root

        // 実体は大きいことがあるので、メモリに載せず、変換の出力を一時ファイルへ直接書かせる。
        let _: String = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    guard FileManager.default.createFile(atPath: output.path, contents: nil) else {
                        throw GitError(arguments: arguments, exitCode: -1, stderr: tr("一時ファイルを作れません: \(output.path)"), kind: .launchFailed)
                    }
                    let outputHandle = try FileHandle(forWritingTo: output)
                    defer { try? outputHandle.close() }
                    let inputHandle = try FileHandle(forReadingFrom: fileURL)
                    defer { try? inputHandle.close() }

                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: gitPath)
                    process.arguments = arguments
                    process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
                    process.environment = environment
                    process.standardInput = inputHandle
                    process.standardOutput = outputHandle
                    let errorPipe = Pipe()
                    process.standardError = errorPipe
                    try process.run()
                    let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let text = String(decoding: errorData, as: UTF8.self)
                    if process.terminationStatus == 0 {
                        continuation.resume(returning: text)
                    } else {
                        continuation.resume(throwing: GitError(arguments: arguments, exitCode: process.terminationStatus, stderr: text))
                    }
                } catch let error as GitError {
                    continuation.resume(throwing: error)
                } catch {
                    continuation.resume(throwing: GitError(
                        arguments: arguments, exitCode: -1, stderr: String(describing: error), kind: .launchFailed
                    ))
                }
            }
        }
        if replaceWorkingFile {
            // 元のファイルの権限を引き継いでから置き換える。
            if let permissions = attributes[.posixPermissions] {
                try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: output.path)
            }
            // 同じフォルダ内の改名なので、途中の状態（ファイルが無い瞬間）を作らずに置き換わる。
            // FileManager.replaceItemAt は Linux で元のファイルを失うことがあったため、OS の rename を直接使う。
            guard rename(output.path, fileURL.path) == 0 else {
                let reason = String(cString: strerror(errno))
                try? FileManager.default.removeItem(at: output)
                throw GitError(arguments: arguments, exitCode: -1, stderr: tr("実体への置き換えに失敗しました: \(reason)"), kind: .other)
            }
            // ファイルの大きさと更新時刻が変わったので、そのままだと git は「変更あり」と表示する
            // （中身を比べれば同じでも、索引の記録が古いため）。同じ内容を追加し直すと記録だけが更新される。
            if matchesIndex {
                try await git(["--literal-pathspecs", "add", "--", path])
            }
        } else {
            try FileManager.default.removeItem(at: output)
        }
    }

    // MARK: ロック

    public func locks() async throws -> [LFSLock] {
        try LFSParser.parseLocks(try await git(["lfs", "locks", "--json"], readOnly: true).stdout)
    }

    /// ロックを、自分のもの（ours）と他の人のもの（theirs）に分けて問い合わせる。
    /// サーバーが利用者を見分けて答えるので、書き込みの権限が要る（無ければ git のエラーで失敗する）。
    public func verifiedLocks() async throws -> LFSVerifiedLocks {
        try LFSParser.parseVerifiedLocks(try await git(["lfs", "locks", "--verify", "--json"], readOnly: true).stdout)
    }

    public func lock(path: String) async throws {
        try await git(["lfs", "lock", "--", path])
    }

    /// - Parameter force: 他の人が取ったロックも解除する。
    public func unlock(path: String, force: Bool = false) async throws {
        try await git(["lfs", "unlock"] + (force ? ["--force"] : []) + ["--", path])
    }
}
