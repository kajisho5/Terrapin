import Foundation

/// あるコミットのファイルツリーの 1 項目（`git ls-tree --long` の 1 行）。
public struct RepoTreeEntry: Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: Equatable, Hashable, Sendable {
        case folder
        case file
        /// 実行できるファイル（モード 100755）。
        case executable
        case symlink
        /// サブモジュール（中身は別のリポジトリ。ここからは辿れない）。
        case submodule
    }

    /// 名前（フォルダの中での名前）。
    public let name: String
    /// リポジトリの最上位からの相対パス。
    public let path: String
    public let kind: Kind
    /// git のオブジェクト ID（フォルダはツリー、ファイルは blob、サブモジュールはコミット）。
    public let objectID: String
    /// ファイルの大きさ（バイト）。フォルダとサブモジュールは nil。
    public let size: Int?

    public var id: String { path }

    public var isFolder: Bool { kind == .folder }

    public init(name: String, path: String, kind: Kind, objectID: String, size: Int?) {
        self.name = name
        self.path = path
        self.kind = kind
        self.objectID = objectID
        self.size = size
    }
}

/// ファイルの中身の下見。
public enum RepoFilePreview: Equatable, Sendable {
    case text(String)
    /// 中身にバイナリ（NUL）が含まれる。
    case binary(size: Int)
    /// 大きすぎるので読まなかった。
    case tooLarge(size: Int, limit: Int)
    /// UTF-8 として読めない（別の文字コードの可能性がある）。
    case notUTF8(size: Int)
    /// シンボリックリンク。中身はリンク先のパス。
    case symlink(target: String)
    /// サブモジュールは中身を持たない。
    case submodule(commit: String)
}

/// フォルダを展開した状態のツリーを、画面に並べる 1 行。
public struct RepoTreeRow: Equatable, Sendable, Identifiable {
    public let entry: RepoTreeEntry
    /// 字下げの深さ（最上位は 0）。
    public let depth: Int
    public let isExpanded: Bool

    public var id: String { entry.path }

    public init(entry: RepoTreeEntry, depth: Int, isExpanded: Bool) {
        self.entry = entry
        self.depth = depth
        self.isExpanded = isExpanded
    }
}

public struct RepoBrowserParseError: Error, Equatable, Sendable {
    public let record: String

    public init(record: String) {
        self.record = record
    }
}

/// 任意のコミット・参照のファイルツリーを見る（Repository Browser）。作業ツリーには触らない。
public struct RepoBrowserService: Sendable {
    /// 下見で読む上限の既定値（バイト）。
    public static let defaultPreviewLimit = 1_048_576
    /// git がバイナリかどうかを決めるときに調べる先頭のバイト数（`DiffService` と同じ）。
    static let binaryProbeLength = 8000
    static let tarPath = "/usr/bin/tar"

    public let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    // MARK: - コミットの確認

    /// 参照（ブランチ名・タグ名・ハッシュ）を、指しているコミットの完全なハッシュにする。
    /// 表示中に参照が動いても、同じコミットを見続けられるようにするため。
    public func resolveCommit(root: String, revision: String) async throws -> String {
        let name = try ToolsSupport.requireRevision(revision, label: tr("参照"))
        let result = try await runner.run(
            ["rev-parse", "--verify", "--end-of-options", name + "^{commit}"], in: root, readOnly: true
        )
        return ToolsSupport.trimmed(result.stdout)
    }

    // MARK: - ツリー

    /// `ls-tree` に渡す対象。最上位は `<コミット>^{tree}`、フォルダは `<コミット>:<パス>`。
    static func treeish(commit: String, folder: String?) throws -> String {
        let commit = try ToolsSupport.requireRevision(commit, label: tr("コミット"))
        guard let folder, !folder.isEmpty else { return commit + "^{tree}" }
        return commit + ":" + folder
    }

    static func listArguments(commit: String, folder: String?) throws -> [String] {
        ["ls-tree", "-z", "--long", "--end-of-options", try treeish(commit: commit, folder: folder)]
    }

    /// フォルダの中身（1 段だけ）。フォルダが先、同じ種類の中は名前順。
    /// - Parameters:
    ///   - commit: コミットの完全なハッシュ（`resolveCommit` の結果）か参照の名前。
    ///   - folder: リポジトリの最上位からの相対パス。nil か空は最上位。
    public func entries(root: String, commit: String, folder: String? = nil) async throws -> [RepoTreeEntry] {
        let result = try await runner.run(try Self.listArguments(commit: commit, folder: folder), in: root, readOnly: true)
        return Self.sorted(try Self.parseTree(result.stdout, folder: folder))
    }

    /// `ls-tree -z --long` の出力を読む。1 件は「モード SP 種類 SP ID SP+ 大きさ TAB 名前 NUL」。
    static func parseTree(_ data: Data, folder: String?) throws -> [RepoTreeEntry] {
        let base = folder.flatMap { $0.isEmpty ? nil : $0 }
        var entries: [RepoTreeEntry] = []
        for record in data.split(separator: 0, omittingEmptySubsequences: true) {
            let text = String(decoding: record, as: UTF8.self)
            guard let tab = text.firstIndex(of: "\t") else { throw RepoBrowserParseError(record: text) }
            let meta = text[..<tab].split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            let name = String(text[text.index(after: tab)...]).precomposedStringWithCanonicalMapping
            guard meta.count == 4, !name.isEmpty else { throw RepoBrowserParseError(record: text) }
            let kind: RepoTreeEntry.Kind
            switch (meta[0], meta[1]) {
            case ("040000", "tree"): kind = .folder
            case ("100644", "blob"), ("100664", "blob"): kind = .file
            case ("100755", "blob"): kind = .executable
            case ("120000", "blob"): kind = .symlink
            case ("160000", "commit"): kind = .submodule
            default: throw RepoBrowserParseError(record: text)
            }
            let size: Int?
            if meta[3] == "-" {
                size = nil
            } else if let value = Int(meta[3]) {
                size = value
            } else {
                throw RepoBrowserParseError(record: text)
            }
            let path = base.map { $0 + "/" + name } ?? name
            entries.append(RepoTreeEntry(name: name, path: path, kind: kind, objectID: meta[2], size: size))
        }
        return entries
    }

    /// フォルダ（とサブモジュール）が先、その中は Finder と同じ名前の比べ方で並べる。
    public static func sorted(_ entries: [RepoTreeEntry]) -> [RepoTreeEntry] {
        entries.sorted { lhs, rhs in
            let lhsFolder = lhs.kind == .folder || lhs.kind == .submodule
            let rhsFolder = rhs.kind == .folder || rhs.kind == .submodule
            if lhsFolder != rhsFolder { return lhsFolder }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.name < rhs.name
        }
    }

    /// 展開しているフォルダの中身を差し込んだ、画面の並び。
    /// - Parameters:
    ///   - topLevel: 最上位の項目（`sorted` 済み）。
    ///   - children: 読み込み済みのフォルダの中身。キーはフォルダのパス。
    ///   - expanded: 展開しているフォルダのパス。中身をまだ読んでいないフォルダは、展開していても中身を出さない。
    public static func visibleRows(
        topLevel: [RepoTreeEntry], children: [String: [RepoTreeEntry]], expanded: Set<String>
    ) -> [RepoTreeRow] {
        var rows: [RepoTreeRow] = []
        func append(_ entries: [RepoTreeEntry], depth: Int) {
            for entry in entries {
                let isExpanded = entry.kind == .folder && expanded.contains(entry.path)
                rows.append(RepoTreeRow(entry: entry, depth: depth, isExpanded: isExpanded))
                if isExpanded, let inner = children[entry.path] {
                    append(inner, depth: depth + 1)
                }
            }
        }
        append(topLevel, depth: 0)
        return rows
    }

    // MARK: - 下見

    /// ファイルの中身を下見する。大きすぎるもの・バイナリ・UTF-8 でないものは中身を返さずに断る。
    /// - Parameter limit: 読む上限（バイト）。これを超えるファイルは git から読み出さない。
    public func preview(root: String, entry: RepoTreeEntry, limit: Int = RepoBrowserService.defaultPreviewLimit)
        async throws -> RepoFilePreview
    {
        switch entry.kind {
        case .folder:
            throw ToolsInputError(tr("フォルダの中身は下見できません: \(entry.path)"))
        case .submodule:
            return .submodule(commit: entry.objectID)
        case .file, .executable, .symlink:
            break
        }
        let size = try await blobSize(root: root, entry: entry)
        if entry.kind != .symlink, size > limit { return .tooLarge(size: size, limit: limit) }
        let data = try await blobData(root: root, entry: entry)
        return Self.classify(data, isSymlink: entry.kind == .symlink)
    }

    /// 読み出した中身を、下見の種類に分ける。
    static func classify(_ data: Data, isSymlink: Bool) -> RepoFilePreview {
        if isSymlink { return .symlink(target: String(decoding: data, as: UTF8.self)) }
        if data.prefix(binaryProbeLength).contains(0) { return .binary(size: data.count) }
        guard let text = String(data: data, encoding: .utf8) else { return .notUTF8(size: data.count) }
        return .text(text)
    }

    private func blobSize(root: String, entry: RepoTreeEntry) async throws -> Int {
        if let size = entry.size { return size }
        let objectID = try Self.requireObjectID(entry.objectID)
        let result = try await runner.run(["cat-file", "-s", objectID], in: root, readOnly: true)
        let text = ToolsSupport.trimmed(result.stdout)
        guard let size = Int(text) else { throw RepoBrowserParseError(record: text) }
        return size
    }

    private func blobData(root: String, entry: RepoTreeEntry) async throws -> Data {
        let objectID = try Self.requireObjectID(entry.objectID)
        return try await runner.run(["cat-file", "blob", objectID], in: root, readOnly: true).stdout
    }

    /// オブジェクト ID は 16 進数だけ（先頭が `-` にならない）ことを確かめる。
    static func requireObjectID(_ value: String) throws -> String {
        let bytes = value.utf8
        guard bytes.count == 40 || bytes.count == 64,
              bytes.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) })
        else { throw ToolsInputError(tr("オブジェクト ID の形が正しくありません: \(value)")) }
        return value
    }

    // MARK: - 書き出し

    /// 書き出しに使う `git archive` の指定。親のフォルダのツリーを対象にし、項目の名前だけを含めるので、
    /// 書き出したものの最上位に項目そのもの（ファイル、またはフォルダ）が来る。
    static func archiveRequest(commit: String, entry: RepoTreeEntry, outputPath: String) throws -> ExportRequest {
        let parent = (entry.path as NSString).deletingLastPathComponent
        let treeish = try treeish(commit: commit, folder: parent.isEmpty ? nil : parent)
        return ExportRequest(revision: treeish, outputPath: outputPath, format: .tarGz, paths: [entry.name])
    }

    /// `ExportService` と同じ引数に `--literal-pathspecs` を付けたもの。`*` や `[` を含む名前を、
    /// パターンではなく名前そのものとして扱わせる（似た名前のファイルまで入らないように）。
    static func archiveArguments(commit: String, entry: RepoTreeEntry, outputPath: String) throws -> [String] {
        ["--literal-pathspecs"] + (try ExportService.arguments(for: archiveRequest(commit: commit, entry: entry, outputPath: outputPath)))
    }

    /// 選んだファイル・フォルダを、コミットの時点の中身で書き出す。実行属性とシンボリックリンクはそのまま再現する。
    ///
    /// いったん一時フォルダに `git archive`（`ExportService` と同じ引数）で固めて展開し、出来上がったものを `destination` に移す。
    /// 途中で失敗したときは `destination` に何も作らない。
    /// - Parameters:
    ///   - destination: 書き出したものの置き場所（ファイルかフォルダの絶対パス。名前は項目の名前と違ってよい）。
    ///     置き場所の親フォルダは先にあること。
    ///   - replaceExisting: true なら、同じ名前のものがあれば消してから置く（保存パネルで置き換えを確かめたあと）。
    ///     false なら、あるときは失敗させる。
    public func export(
        root: String, commit: String, entry: RepoTreeEntry, destination: String, replaceExisting: Bool
    ) async throws {
        guard entry.kind != .submodule else {
            throw ToolsInputError(tr("サブモジュールは中身を持たないので書き出せません: \(entry.path)"))
        }
        guard destination.hasPrefix("/") else { throw ToolsInputError(tr("書き出し先は絶対パスで指定してください: \(destination)")) }
        let fileManager = FileManager.default
        let parent = (destination as NSString).deletingLastPathComponent
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: parent, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ToolsInputError(tr("書き出し先のフォルダがありません: \(parent)"))
        }
        if !replaceExisting, Self.itemExists(atPath: destination) {
            throw ToolsInputError(tr("書き出し先に同じ名前のものがあります: \(destination)"))
        }

        let workspace = fileManager.temporaryDirectory
            .appendingPathComponent("terrapin-browse-\(UUID().uuidString)", isDirectory: true).path
        try fileManager.createDirectory(atPath: workspace, withIntermediateDirectories: true)
        // 一時フォルダは中身ごと消す。消せなくても書き出し自体は済んでいる（一時フォルダは OS が後で片付ける）ので、
        // 書き出しの成否には含めない。
        defer { try? fileManager.removeItem(atPath: workspace) }

        let archive = (workspace as NSString).appendingPathComponent("export.tar.gz")
        try await runner.run(try Self.archiveArguments(commit: commit, entry: entry, outputPath: archive), in: root, readOnly: true)

        let extracted = (workspace as NSString).appendingPathComponent("out")
        try fileManager.createDirectory(atPath: extracted, withIntermediateDirectories: false)
        try await Self.extract(archive: archive, into: extracted)
        let produced = (extracted as NSString).appendingPathComponent(entry.name)
        guard Self.itemExists(atPath: produced) else {
            // .gitattributes の export-ignore で除かれているときに起きる。
            throw ToolsInputError(tr("書き出す中身が見つかりませんでした（export-ignore の指定で除かれている可能性があります）: \(entry.path)"))
        }

        if Self.itemExists(atPath: destination) {
            guard replaceExisting else { throw ToolsInputError(tr("書き出し先に同じ名前のものがあります: \(destination)")) }
            try fileManager.removeItem(atPath: destination)
        }
        try fileManager.moveItem(atPath: produced, toPath: destination)
    }

    /// シンボリックリンクそのもの（リンク先が無くても）を含めて、何かがあるか。
    static func itemExists(atPath path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)) != nil
    }

    /// tar.gz を展開する（`/usr/bin/tar -xzf`）。macOS にも Linux にも同じ場所にある。
    static func extract(archive: String, into directory: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tarPath)
                process.arguments = ["-xzf", archive, "-C", directory]
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                let errPipe = Pipe()
                process.standardError = errPipe
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: ToolsInputError(tr("tar を起動できませんでした: \(error)")))
                    return
                }
                let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let reason = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(throwing: ToolsInputError(
                        tr("展開に失敗しました（終了コード \(process.terminationStatus)）: \(reason)")
                    ))
                }
            }
        }
    }
}

/// Repository Browser の表示に使う文字。
public enum RepoBrowserDisplay {
    /// 大きさを「12 バイト」「3.4 KB」「1.2 MB」の形にする（1 KB = 1024 バイト）。
    public static func sizeText(_ bytes: Int) -> String {
        if bytes < 1024 { return tr("\(count: bytes) バイト") }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(bytes) / 1024
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        let rounded = (value * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        return "\(text) \(units[unit])"
    }

    /// 下見できなかった理由の文。下見できたもの（テキスト）は nil。
    public static func refusal(_ preview: RepoFilePreview) -> String? {
        switch preview {
        case .text:
            return nil
        case .binary(let size):
            return tr("バイナリのファイルなので表示しません（\(sizeText(size))）。")
        case .tooLarge(let size, let limit):
            return tr("ファイルが大きすぎるので表示しません（\(sizeText(size))。表示できるのは \(sizeText(limit)) まで）。")
        case .notUTF8(let size):
            return tr("UTF-8 のテキストとして読めないので表示しません（\(sizeText(size))）。")
        case .symlink(let target):
            return tr("シンボリックリンクです。リンク先: \(target)")
        case .submodule(let commit):
            return tr("サブモジュールです。指しているコミット: \(commit)")
        }
    }
}
