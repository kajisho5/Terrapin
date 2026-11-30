import Foundation

/// 3 者比較のマージエディタで扱えない・保存できないときの理由。
public enum MergeEditorError: Error, Equatable, Sendable {
    /// 競合の片側。
    public enum Side: Equatable, Sendable {
        case ours, theirs
    }

    /// そのファイルは（もう）競合していない。
    case notConflicted(path: String)
    /// 片方の側でファイルが削除されている（削除と変更の競合）。
    case missingSide(path: String, side: Side)
    /// 普通のファイルではない（シンボリックリンク・サブモジュールなど）。
    case notRegularFile(path: String)
    /// バイナリのファイル。
    case binary(path: String)
    /// UTF-8 として読めない。
    case notUTF8(path: String)
    /// 大きすぎて画面で扱えない。
    case tooLarge(path: String, byteCount: Int64, limit: Int64)
    /// まだ選んでいない競合が残っている。
    case unresolvedConflicts(count: Int)
    /// 手で直した結果に、競合の印に見える行が残っている（確認のうえ、そのまま保存することもできる）。
    case conflictMarkersRemain(lines: [Int])
    /// `git merge-file` が失敗した（競合の数ではない終了コード）。
    case mergeFailed(stderr: String)
    /// 解析・組み立ての問題。
    case document(MergeDocumentError)

    /// 画面に出す説明。
    public var message: String {
        switch self {
        case .notConflicted(let path):
            return tr("\(path) は競合していません。ほかの方法ですでに解決された可能性があります。")
        case .missingSide(let path, let side):
            let name = side == .ours ? tr("自分側") : tr("相手側")
            return tr("\(path) は\(name)で削除されています。削除と変更の競合はこの画面では扱えません。")
                + tr("「自分側を採用」「相手側を採用」で解決してください。")
        case .notRegularFile(let path):
            return tr("\(path) は普通のファイルではない（シンボリックリンクやサブモジュールなど）ため、この画面では扱えません。")
        case .binary(let path):
            return tr("\(path) はバイナリのファイルのため、この画面では扱えません。")
        case .notUTF8(let path):
            return tr("\(path) は UTF-8 のテキストとして読めないため、この画面では扱えません。")
        case .tooLarge(let path, let byteCount, let limit):
            let formatter = ByteCountFormatter()
            return tr("\(path) は大きすぎるため（\(formatter.string(fromByteCount: byteCount))、")
                + tr("上限 \(formatter.string(fromByteCount: limit))）、この画面では扱えません。")
        case .unresolvedConflicts(let count):
            return tr("まだ選んでいない競合が \(count: count) 件あります。すべて選んでから保存してください。")
        case .conflictMarkersRemain(let lines):
            let shown = lines.prefix(5).map(String.init).joined(separator: ", ")
            let more = lines.count > 5 ? tr(" ほか") : ""
            return tr("結果に競合の印に見える行が残っています（\(shown)\(more) 行目）。")
        case .mergeFailed(let stderr):
            return stderr.isEmpty ? tr("git merge-file の実行に失敗しました。") : stderr
        case .document(let error):
            switch error {
            case .choiceCountMismatch(let expected, let actual):
                return tr("競合の数（\(expected)）と選択の数（\(actual)）が合いません。")
            case .malformedMergeOutput(let reason):
                return tr("git merge-file の出力を読み取れませんでした: \(reason)")
            }
        }
    }
}

/// 索引から読んだ、競合したファイルの 3 つの中身。
public struct MergeSources: Equatable, Sendable {
    /// 共通の祖先（stage 1）。両方で新しく足したファイルでは無い。
    public let base: String?
    /// 自分側（stage 2）。
    public let ours: String
    /// 相手側（stage 3）。
    public let theirs: String

    public init(base: String?, ours: String, theirs: String) {
        self.base = base
        self.ours = ours
        self.theirs = theirs
    }
}

/// マージエディタで開いた 1 つのファイル。
public struct MergeSession: Equatable, Sendable {
    /// リポジトリの最上位からの相対パス。
    public let path: String
    public let sources: MergeSources
    public let document: MergeDocument

    public init(path: String, sources: MergeSources, document: MergeDocument) {
        self.path = path
        self.sources = sources
        self.document = document
    }
}

/// 競合したテキストファイルを 3 者比較で解決する。
public struct MergeEditorService: Sendable {
    /// 画面で扱う 1 つの側の大きさの上限。
    public static let defaultMaximumBytes: Int64 = 4 * 1024 * 1024

    /// リポジトリの最上位（正規化済みの絶対パス）。
    public let root: String
    public let runner: GitRunner
    public let maximumBytes: Int64

    public init(root: String, runner: GitRunner, maximumBytes: Int64 = MergeEditorService.defaultMaximumBytes) {
        self.root = root
        self.runner = runner
        self.maximumBytes = maximumBytes
    }

    // MARK: - 読み込み

    /// 索引の 1 つの項目（`git ls-files -u` の 1 行）。
    struct StageEntry: Equatable {
        let mode: String
        let oid: String
        let stage: Int
    }

    /// `git ls-files -u -z` の出力から、指定したパスの項目を取り出す。
    static func parseUnmergedEntries(_ data: Data, path: String) -> [StageEntry] {
        var entries: [StageEntry] = []
        for record in data.split(separator: 0) {
            guard let tab = record.firstIndex(of: 0x09) else { continue }
            let entryPath = String(decoding: record[record.index(after: tab)...], as: UTF8.self)
            guard entryPath == path else { continue }
            let fields = String(decoding: record[record.startIndex..<tab], as: UTF8.self).split(separator: " ")
            guard fields.count == 3, let stage = Int(fields[2]) else { continue }
            entries.append(StageEntry(mode: String(fields[0]), oid: String(fields[1]), stage: stage))
        }
        return entries
    }

    func unmergedEntries(path: String) async throws -> [StageEntry] {
        let result = try await runner.run(
            ["--literal-pathspecs", "ls-files", "-u", "-z", "--", path], in: root, readOnly: true
        )
        return Self.parseUnmergedEntries(result.stdout, path: path)
    }

    /// 競合したファイルの 3 つの中身を索引から読む。
    /// - Throws: 競合していない・片側で削除されている・テキストでないときは `MergeEditorError`。git の失敗は `GitError`。
    public func loadSources(path: String) async throws -> MergeSources {
        let entries = try await unmergedEntries(path: path)
        guard !entries.isEmpty else { throw MergeEditorError.notConflicted(path: path) }
        func entry(_ stage: Int) -> StageEntry? { entries.first { $0.stage == stage } }
        guard let ours = entry(2) else { throw MergeEditorError.missingSide(path: path, side: .ours) }
        guard let theirs = entry(3) else { throw MergeEditorError.missingSide(path: path, side: .theirs) }
        let base = entry(1)
        for item in [base, ours, theirs].compactMap({ $0 }) where !["100644", "100755"].contains(item.mode) {
            throw MergeEditorError.notRegularFile(path: path)
        }
        let oursText = try await blobText(ours.oid, path: path)
        let theirsText = try await blobText(theirs.oid, path: path)
        var baseText: String?
        if let base { baseText = try await blobText(base.oid, path: path) }
        return MergeSources(base: baseText, ours: oursText, theirs: theirsText)
    }

    private func blobText(_ oid: String, path: String) async throws -> String {
        let sizeResult = try await runner.run(["cat-file", "-s", oid], in: root, readOnly: true)
        let sizeText = String(decoding: sizeResult.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let size = Int64(sizeText) else {
            throw MergeEditorError.mergeFailed(stderr: tr("blob の大きさを読み取れません: \(sizeText)"))
        }
        if size > maximumBytes { throw MergeEditorError.tooLarge(path: path, byteCount: size, limit: maximumBytes) }
        let content = try await runner.run(["cat-file", "blob", oid], in: root, readOnly: true)
        return try Self.decodeText(content.stdout, path: path)
    }

    /// バイナリ（NUL を含む）と UTF-8 として読めないものを断って、文字列にする。
    static func decodeText(_ data: Data, path: String) throws -> String {
        if data.contains(0) { throw MergeEditorError.binary(path: path) }
        guard let text = String(data: data, encoding: .utf8) else { throw MergeEditorError.notUTF8(path: path) }
        return text
    }

    /// 競合したファイルを読み、3 者マージの結果を解析して返す。
    public func load(path: String) async throws -> MergeSession {
        let sources = try await loadSources(path: path)
        let document = try await merge(sources)
        return MergeSession(path: path, sources: sources, document: document)
    }

    /// `git merge-file --diff3` で 3 者マージし、解析する。
    ///
    /// 印の長さは中身に出てこない長さにする。一時ファイルは終わったら消す。
    public func merge(_ sources: MergeSources) async throws -> MergeDocument {
        let base = sources.base ?? ""
        let texts = [sources.ours, base, sources.theirs]
        let markerSize = MergeText.markerSize(for: texts)
        let fileManager = FileManager.default
        let workspace = fileManager.temporaryDirectory
            .appendingPathComponent("terrapin-merge-\(UUID().uuidString)", isDirectory: true).path
        try fileManager.createDirectory(atPath: workspace, withIntermediateDirectories: true)
        // 一時フォルダは中身ごと消す。消せなくても結果は読めている（一時フォルダは OS が後で片付ける）ので、成否には含めない。
        defer { try? fileManager.removeItem(atPath: workspace) }

        let oursPath = (workspace as NSString).appendingPathComponent("ours")
        let basePath = (workspace as NSString).appendingPathComponent("base")
        let theirsPath = (workspace as NSString).appendingPathComponent("theirs")
        try Data(sources.ours.utf8).write(to: URL(fileURLWithPath: oursPath))
        try Data(base.utf8).write(to: URL(fileURLWithPath: basePath))
        try Data(sources.theirs.utf8).write(to: URL(fileURLWithPath: theirsPath))

        // `-p` を付けると競合があるとき（終了コードが競合の数になる）に出力を受け取れないため、
        // 結果は 1 つ目のファイル（一時ファイル）に書かせて読む。
        let arguments = [
            "merge-file", "--diff3", "--marker-size=\(markerSize)",
            "-L", "ours", "-L", "base", "-L", "theirs", oursPath, basePath, theirsPath,
        ]
        do {
            try await runner.run(arguments, in: workspace, readOnly: true)
        } catch let error as GitError {
            // 1〜127 は競合の数。負の値（エラー）は 255 になる。
            guard (1...127).contains(error.exitCode) else { throw MergeEditorError.mergeFailed(stderr: error.stderr) }
        }
        let output = try Self.decodeText(try Data(contentsOf: URL(fileURLWithPath: oursPath)), path: "merge-file")

        func endsWithNewline(_ text: String) -> Bool { text.isEmpty || MergeText.hasTerminator(text) }
        let trailing = MergeText.TrailingNewlines(
            ours: endsWithNewline(sources.ours), base: endsWithNewline(base), theirs: endsWithNewline(sources.theirs)
        )
        do {
            return try MergeText.parse(
                output, markerSize: markerSize, trailingNewlines: trailing,
                lineEnding: MergeText.dominantLineEnding(texts)
            )
        } catch let error as MergeDocumentError {
            throw MergeEditorError.document(error)
        }
    }

    // MARK: - 保存

    /// 塊ごとの選択で組み立てた結果を作業ツリーに書き、解決済みにする（`git add`）。
    /// - Throws: 未解決の競合が残っていれば `MergeEditorError.unresolvedConflicts`。
    public func save(path: String, document: MergeDocument, choices: [MergeChoice]) async throws {
        let unresolved = MergeText.unresolvedCount(choices)
        guard unresolved == 0 else { throw MergeEditorError.unresolvedConflicts(count: unresolved) }
        let text: String
        do {
            text = try MergeText.compose(document, choices: choices)
        } catch let error as MergeDocumentError {
            throw MergeEditorError.document(error)
        }
        try await writeResolved(path: path, text: text)
    }

    /// 手で直した結果を作業ツリーに書き、解決済みにする（`git add`）。
    /// - Parameters:
    ///   - markerSize: 結果の欄に入れた印の長さ（`MergeDocument.markerSize`）。
    ///   - allowConflictMarkers: 競合の印に見える行が残っていても保存する（利用者が確認したとき）。
    /// - Throws: 印が残っていて `allowConflictMarkers` が false なら `MergeEditorError.conflictMarkersRemain`。
    public func saveEdited(
        path: String, text: String, markerSize: Int = MergeText.defaultMarkerSize, allowConflictMarkers: Bool
    ) async throws {
        if !allowConflictMarkers {
            let lines = MergeText.conflictMarkerLines(in: text, markerSize: markerSize)
            if !lines.isEmpty { throw MergeEditorError.conflictMarkersRemain(lines: lines) }
        }
        try await writeResolved(path: path, text: text)
    }

    private func writeResolved(path: String, text: String) async throws {
        // 開いたあとにほかの方法で解決されていたら、上書きしない。
        guard !(try await unmergedEntries(path: path)).isEmpty else {
            throw MergeEditorError.notConflicted(path: path)
        }
        let url = URL(fileURLWithPath: root).appendingPathComponent(path)
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           attributes[.type] as? FileAttributeType != .typeRegular {
            throw MergeEditorError.notRegularFile(path: path)
        }
        // 置き換えではなく上書きで書く（実行の許可などファイルの属性を保つため）。
        try Data(text.utf8).write(to: url)
        // 印の確かめは呼び出し側で済ませている（塊ごとに選んだ結果は、中身にある印に似た行をそのまま残すことがある）。
        try await HistoryOperations(root: root, runner: runner).markResolved(path: path, allowConflictMarkers: true)
    }
}
