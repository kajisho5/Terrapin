import Foundation

/// 画像の比較で、片側（変更前または変更後）に何があったか。
public enum ImageDiffSide: Equatable, Sendable {
    /// その側にファイルが無い（追加なら変更前、削除なら変更後）。
    case absent
    /// ファイルの中身（バイト列そのまま）。画像として読めるかどうかはここでは見ない。
    case image(Data)
    /// Git LFS のポインタファイル。実体はこの端末に無い（または取り出されていない）。
    case lfsPointer(LFSPointer)
    /// 上限を超えるため読まなかった。
    case tooLarge(byteCount: Int64, limit: Int64)

    /// 画像として表示に使えるバイト列。
    public var imageData: Data? {
        if case .image(let data) = self { return data }
        return nil
    }
}

/// 画像 1 ファイル分の、変更前と変更後。
public struct ImageDiffPair: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case added
        case deleted
        case renamed
        case modified
    }

    /// 変更前のパス。変更前が無いときは nil。
    public let beforePath: String?
    /// 変更後のパス。変更後が無いときは nil。
    public let afterPath: String?
    public let before: ImageDiffSide
    public let after: ImageDiffSide

    public init(beforePath: String?, afterPath: String?, before: ImageDiffSide, after: ImageDiffSide) {
        self.beforePath = beforePath
        self.afterPath = afterPath
        self.before = before
        self.after = after
    }

    public var kind: Kind {
        if before == .absent { return .added }
        if after == .absent { return .deleted }
        if let beforePath, let afterPath, beforePath != afterPath { return .renamed }
        return .modified
    }
}

public enum ImageDiffError: Error, Equatable, Sendable {
    /// ディレクトリ、シンボリックリンク、サブモジュールなど、ファイルの中身を比べられないもの。
    case notAFile(path: String)
    /// 索引がコンフリクト中で、1 つに決まらない。
    case unmerged(path: String)
    /// 指定のコミットが見つからない。
    case unknownRevision(String)
    /// 両側とも存在しない。
    case notFound(path: String)
    /// ファイルを読めなかった。
    case unreadable(path: String, reason: String)
}

/// 画像ファイルの変更前・変更後のバイト列を取り出す。
///
/// git の出力はバイナリのまま `GitRunner.run` の `stdout`（Data）で受ける。
/// 中身を読む前に大きさを調べ、`maximumBytes` を超えるものは読まずに `.tooLarge` にする。
public struct ImageDiffSource: Sendable {
    public static let defaultMaximumBytes: Int64 = 50 * 1024 * 1024

    /// 画像として扱う拡張子（小文字）。
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "tiff", "bmp", "heic", "webp", "ico",
    ]

    /// 拡張子だけで画像かどうかを決める（大文字小文字は区別しない）。中身は見ない。
    public static func isImagePath(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return imageExtensions.contains(name[name.index(after: dot)...].lowercased())
    }

    /// 作業ツリーのファイルを、何と比べるか。
    public enum WorkingTreeBase: Sendable {
        /// 索引（ステージ済みの内容）。未ステージの変更を見るとき。
        case index
        /// HEAD。ステージ済みと未ステージを合わせた変更を見るとき。
        case head
    }

    public let runner: GitRunner
    public let maximumBytes: Int64

    public init(runner: GitRunner, maximumBytes: Int64 = ImageDiffSource.defaultMaximumBytes) {
        self.runner = runner
        self.maximumBytes = maximumBytes
    }

    // MARK: - 4 通りの取り出し

    /// 作業ツリーの変更。後 = 作業ツリーのファイル、前 = `base` で選んだ側。
    /// - Parameters:
    ///   - root: リポジトリの最上位（絶対パス）。
    ///   - path: 変更後のパス（最上位からの相対）。
    ///   - oldPath: リネームのときの変更前のパス。
    public func workingTree(
        root: String, path: String, oldPath: String? = nil, against base: WorkingTreeBase = .index
    ) async throws -> ImageDiffPair {
        let beforePath = oldPath ?? path
        let before: ImageDiffSide
        switch base {
        case .index:
            before = try await indexSide(root: root, path: beforePath)
        case .head:
            if let head = try await resolveCommit(root: root, revision: "HEAD") {
                before = try await treeSide(root: root, commit: head, path: beforePath)
            } else {
                before = .absent   // まだコミットが 1 件も無い
            }
        }
        let after = try workingTreeSide(root: root, path: path)
        return try makePair(beforePath: beforePath, afterPath: path, before: before, after: after)
    }

    /// ステージ済みの変更。前 = HEAD、後 = 索引。
    public func staged(root: String, path: String, oldPath: String? = nil) async throws -> ImageDiffPair {
        let beforePath = oldPath ?? path
        let before: ImageDiffSide
        if let head = try await resolveCommit(root: root, revision: "HEAD") {
            before = try await treeSide(root: root, commit: head, path: beforePath)
        } else {
            before = .absent
        }
        let after = try await indexSide(root: root, path: path)
        return try makePair(beforePath: beforePath, afterPath: path, before: before, after: after)
    }

    /// コミット 1 件の変更。前 = 1 番目の親（最初のコミットなら無し）、後 = そのコミット。
    public func commit(root: String, commit: String, path: String, oldPath: String? = nil) async throws -> ImageDiffPair {
        guard let hash = try await resolveCommit(root: root, revision: commit) else {
            throw ImageDiffError.unknownRevision(commit)
        }
        let beforePath = oldPath ?? path
        let before: ImageDiffSide
        if let parent = try await resolveCommit(root: root, revision: hash + "^1") {
            before = try await treeSide(root: root, commit: parent, path: beforePath)
        } else {
            before = .absent
        }
        let after = try await treeSide(root: root, commit: hash, path: path)
        return try makePair(beforePath: beforePath, afterPath: path, before: before, after: after)
    }

    /// 2 つのコミットの比較。前 = `from`、後 = `to`。
    public func compare(
        root: String, from: String, to: String, path: String, oldPath: String? = nil
    ) async throws -> ImageDiffPair {
        guard let fromHash = try await resolveCommit(root: root, revision: from) else {
            throw ImageDiffError.unknownRevision(from)
        }
        guard let toHash = try await resolveCommit(root: root, revision: to) else {
            throw ImageDiffError.unknownRevision(to)
        }
        let beforePath = oldPath ?? path
        let before = try await treeSide(root: root, commit: fromHash, path: beforePath)
        let after = try await treeSide(root: root, commit: toHash, path: path)
        return try makePair(beforePath: beforePath, afterPath: path, before: before, after: after)
    }

    // MARK: - 内部

    private func makePair(
        beforePath: String, afterPath: String, before: ImageDiffSide, after: ImageDiffSide
    ) throws -> ImageDiffPair {
        if before == .absent && after == .absent { throw ImageDiffError.notFound(path: afterPath) }
        return ImageDiffPair(
            beforePath: before == .absent ? nil : beforePath,
            afterPath: after == .absent ? nil : afterPath,
            before: before, after: after
        )
    }

    /// コミットを指す名前を、コミットのハッシュにする。見つからなければ nil。
    /// 先頭が `-` の名前もオプションとは見なさない。
    private func resolveCommit(root: String, revision: String) async throws -> String? {
        do {
            let result = try await runner.run(
                ["rev-parse", "--verify", "--quiet", "--end-of-options", revision + "^{commit}"],
                in: root, readOnly: true
            )
            let text = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        } catch let error as GitError where error.exitCode == 1
            && error.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil   // `--quiet` は、見つからないときだけ何も出さずに 1 で終わる
        }
    }

    private func workingTreeSide(root: String, path: String) throws -> ImageDiffSide {
        let fileManager = FileManager.default
        let full = (root as NSString).appendingPathComponent(path)
        if (try? fileManager.destinationOfSymbolicLink(atPath: full)) != nil {
            throw ImageDiffError.notAFile(path: path)
        }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: full, isDirectory: &isDirectory) else { return .absent }
        if isDirectory.boolValue { throw ImageDiffError.notAFile(path: path) }
        do {
            let attributes = try fileManager.attributesOfItem(atPath: full)
            let size: Int64
            if let number = attributes[.size] as? NSNumber {
                size = number.int64Value
            } else if let value = attributes[.size] as? UInt64 {
                size = Int64(value)
            } else {
                throw ImageDiffError.unreadable(path: path, reason: tr("ファイルの大きさを取得できません。"))
            }
            if size > maximumBytes { return .tooLarge(byteCount: size, limit: maximumBytes) }
            let data = try Data(contentsOf: URL(fileURLWithPath: full))
            return Self.classify(data)
        } catch let error as ImageDiffError {
            throw error
        } catch {
            throw ImageDiffError.unreadable(path: path, reason: error.localizedDescription)
        }
    }

    /// 索引の内容（ステージ 0）。無ければ `.absent`。
    private func indexSide(root: String, path: String) async throws -> ImageDiffSide {
        let result = try await runner.run(
            ["--literal-pathspecs", "ls-files", "-s", "-z", "--", path], in: root, readOnly: true
        )
        var stageZero: (mode: String, oid: String)?
        var sawEntry = false
        for record in result.stdout.split(separator: 0) {
            guard let tab = record.firstIndex(of: 0x09) else { continue }
            let entryPath = String(decoding: record[record.index(after: tab)...], as: UTF8.self)
            guard entryPath == path else { continue }
            sawEntry = true
            let fields = String(decoding: record[..<tab], as: UTF8.self).split(separator: " ")
            guard fields.count == 3 else { continue }
            if fields[2] == "0" { stageZero = (String(fields[0]), String(fields[1])) }
        }
        if !sawEntry { return .absent }
        guard let entry = stageZero else { throw ImageDiffError.unmerged(path: path) }
        guard entry.mode == "100644" || entry.mode == "100755" else { throw ImageDiffError.notAFile(path: path) }
        return try await blobSide(root: root, oid: entry.oid)
    }

    /// コミットの木にあるファイル。無ければ `.absent`。
    private func treeSide(root: String, commit: String, path: String) async throws -> ImageDiffSide {
        let result = try await runner.run(
            ["ls-tree", "-z", "--full-tree", commit, "--", path], in: root, readOnly: true
        )
        for record in result.stdout.split(separator: 0) {
            guard let tab = record.firstIndex(of: 0x09) else { continue }
            let entryPath = String(decoding: record[record.index(after: tab)...], as: UTF8.self)
            guard entryPath == path else { continue }
            let fields = String(decoding: record[..<tab], as: UTF8.self).split(separator: " ")
            guard fields.count == 3 else { continue }
            guard fields[1] == "blob", fields[0] == "100644" || fields[0] == "100755" else {
                throw ImageDiffError.notAFile(path: path)
            }
            return try await blobSide(root: root, oid: String(fields[2]))
        }
        return .absent
    }

    /// blob の大きさを先に調べ、上限以内なら中身をバイナリのまま読む。
    private func blobSide(root: String, oid: String) async throws -> ImageDiffSide {
        let sizeResult = try await runner.run(["cat-file", "-s", oid], in: root, readOnly: true)
        let sizeText = String(decoding: sizeResult.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let size = Int64(sizeText) else {
            throw ImageDiffError.unreadable(path: oid, reason: tr("blob の大きさを読み取れません: \(sizeText)"))
        }
        if size > maximumBytes { return .tooLarge(byteCount: size, limit: maximumBytes) }
        let content = try await runner.run(["cat-file", "blob", oid], in: root, readOnly: true)
        return Self.classify(content.stdout)
    }

    private static func classify(_ data: Data) -> ImageDiffSide {
        if let pointer = LFSPointer.parse(data) { return .lfsPointer(pointer) }
        return .image(data)
    }
}
