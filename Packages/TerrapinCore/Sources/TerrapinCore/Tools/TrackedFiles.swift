import Foundation

/// git で管理しているファイルの削除・移動・名前変更。
public struct TrackedFileService: Sendable {
    private let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// 削除する（`git rm`）。
    /// - Parameters:
    ///   - paths: リポジトリの最上位からの相対パス。
    ///   - keepWorkingCopy: true なら追跡をやめるだけでファイルは残す（`--cached`）。
    ///   - recursive: フォルダを対象にする（`-r`）。
    ///   - force: 変更済み・ステージ済みでも削除する（`-f`）。変更は失われる。
    public func remove(
        root: String, paths: [String], keepWorkingCopy: Bool = false, recursive: Bool = false, force: Bool = false
    ) async throws {
        guard !paths.isEmpty else { throw ToolsInputError(tr("対象のパスが指定されていません")) }
        var arguments = ["rm"]
        if keepWorkingCopy { arguments.append("--cached") }
        if recursive { arguments.append("-r") }
        if force { arguments.append("-f") }
        arguments.append("--")
        arguments += try paths.map { try ToolsSupport.requirePath($0, label: tr("対象のパス")) }
        try await runner.run(arguments, in: root)
    }

    /// 移動・名前変更する（`git mv`）。移動先が既にあれば失敗する。
    public func move(root: String, from: String, to: String) async throws {
        _ = try ToolsSupport.requirePath(from, label: tr("元のパス"))
        _ = try ToolsSupport.requirePath(to, label: tr("移動先のパス"))
        try await runner.run(["mv", "--", from, to], in: root)
    }

    /// いくつかのファイル・フォルダを、同じリポジトリの別のフォルダへ移す（`git mv <元>... <フォルダ>`）。
    /// 移動先のフォルダが作業ツリーに無ければ作る。git が失敗したときは、ここで作ったフォルダを消してからエラーを投げる。
    /// 名前の衝突は git でも断られるが、分かる言葉で知らせるために、先に `TrackedFileNames.moveProblems` で調べること。
    /// - Parameters:
    ///   - sources: 移すもの（リポジトリの最上位からの相対パス）。
    ///   - folder: 移動先のフォルダ（`TrackedFileNames.normalizeFolder` を通したもの。最上位は空文字列）。
    public func move(root: String, sources: [String], toFolder folder: String) async throws {
        guard !sources.isEmpty else { throw ToolsInputError(tr("移すものが指定されていません")) }
        let checked = try sources.map { try ToolsSupport.requirePath($0, label: tr("元のパス")) }
        let normalized = try TrackedFileNames.normalizeFolder(folder)
        guard normalized == folder else { throw ToolsInputError(tr("移動先のフォルダの書き方が正しくありません: \(folder)")) }

        let destinationURL = URL(fileURLWithPath: root).appendingPathComponent(folder, isDirectory: true)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: destinationURL.path, isDirectory: &isDirectory)
        if exists && !isDirectory.boolValue {
            throw ToolsInputError(tr("移動先「\(folder)」はフォルダではありません"))
        }
        var created: [URL] = []
        if !exists {
            // 途中のフォルダも含めて、作ったものを覚えておく（失敗したときに深い方から消す）。
            var missing: [URL] = []
            var current = destinationURL
            while !FileManager.default.fileExists(atPath: current.path) {
                missing.append(current)
                current = current.deletingLastPathComponent()
            }
            try FileManager.default.createDirectory(at: destinationURL, withIntermediateDirectories: true)
            created = missing
        }
        do {
            try await runner.run(["mv", "--"] + checked + [folder.isEmpty ? "." : folder], in: root)
        } catch {
            // 作ったフォルダが空のままなら消す（中身があるなら git が何かを移したので残す）。
            // 後片付けに失敗しても、利用者に知らせるべきなのは git の失敗の方なので、そちらを投げる。
            for url in created {
                let isEmpty = (try? FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty) ?? false
                if isEmpty { try? FileManager.default.removeItem(at: url) }
            }
            throw error
        }
    }

    /// フォルダの直下にある名前（作業ツリーにあるものと、索引に記録されているもの）。名前の衝突の検査に使う。
    /// - Parameter folder: リポジトリの最上位からの相対パス。最上位は空文字列。
    ///   作業ツリーにも索引にも無いフォルダなら空。
    public func existingNames(root: String, folder: String) async throws -> [String] {
        let absolute = folder.isEmpty ? root : (root as NSString).appendingPathComponent(folder)
        var names: [String] = []
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: absolute, isDirectory: &isDirectory), isDirectory.boolValue {
            names = try FileManager.default.contentsOfDirectory(atPath: absolute)
        }
        let pathspec = folder.isEmpty ? [] : [folder + "/"]
        let listed = try await runner.run(
            ["--literal-pathspecs", "ls-files", "-z", "--cached", "--"] + pathspec, in: root, readOnly: true
        )
        for name in TrackedFileNames.childNames(lsFilesOutput: listed.stdout, folder: folder) where !names.contains(name) {
            names.append(name)
        }
        return names
    }

    /// 追跡中のファイルを含むフォルダの一覧（リポジトリの最上位からの相対パス。最上位は含めない）。
    public func trackedFolders(root: String) async throws -> [String] {
        let listed = try await runner.run(["ls-files", "-z", "--cached"], in: root, readOnly: true)
        return TrackedFileNames.trackedFolders(lsFilesOutput: listed.stdout)
    }

    /// 大文字小文字だけを変える名前変更（`readme.md` → `README.md`）。
    /// 大文字小文字を区別しないファイルシステム（macOS の既定）では、直接 `git mv` すると
    /// 「移動先が既にある」として失敗するので、同じフォルダの一時的な名前を経由して 2 回に分けて移す。
    /// 2 回目が失敗したときは、元の名前に戻してからエラーを投げる。
    public func renameChangingCaseOnly(root: String, from: String, to: String) async throws {
        _ = try ToolsSupport.requirePath(from, label: tr("元のパス"))
        _ = try ToolsSupport.requirePath(to, label: tr("新しいパス"))
        guard from != to, from.caseInsensitiveCompare(to) == .orderedSame else {
            throw ToolsInputError(tr("大文字小文字だけが違う名前を指定してください: \(from) → \(to)"))
        }
        let temporary = from + ".terrapin-rename-" + UUID().uuidString
        try await runner.run(["mv", "--", from, temporary], in: root)
        do {
            try await runner.run(["mv", "--", temporary, to], in: root)
        } catch {
            _ = try? await runner.run(["mv", "--", temporary, from], in: root)
            throw error
        }
    }
}
