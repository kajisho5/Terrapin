import Foundation

/// 「解決済みにする」を押したファイルに、競合の印が残っていた。
public struct ConflictMarkersRemainError: Error, Equatable, Sendable {
    /// リポジトリの最上位からの相対パス。
    public let path: String
    /// 印が残っている行の番号（1 から）。
    public let lines: [Int]

    public init(path: String, lines: [Int]) {
        self.path = path
        self.lines = lines
    }

    /// 画面に出す説明（どのファイルの何行目か）。
    public var message: String {
        let shown = lines.prefix(5).map(String.init).joined(separator: ", ")
        guard lines.count > 5 else {
            return tr("\(path) の \(shown) 行目に、競合の印（<<<<<<< や >>>>>>> など）が残っています。")
        }
        return tr("\(path) の \(shown) 行目 ほか、全部で \(lines.count) 行に、競合の印（<<<<<<< や >>>>>>> など）が残っています。")
    }
}

extension HistoryOperations {
    /// 競合したファイルで、どちらの側の内容を採用するか。
    public enum ConflictSide: Equatable, Sendable {
        /// `--ours`（リベース中は載せ替え先の側）。
        case ours
        /// `--theirs`（リベース中は載せ替えている自分のコミットの側）。
        case theirs
    }

    /// パスを、パターンではなく名前そのものとして渡す形にする（`*` や `[` を含む名前のため）。
    static func literalPathspec(_ path: String) -> String {
        ":(literal)" + path
    }

    static func takeSideArguments(_ side: ConflictSide, path: String) -> [String] {
        ["checkout", side == .ours ? "--ours" : "--theirs", "--", literalPathspec(path)]
    }

    static func markResolvedArguments(path: String) -> [String] {
        ["add", "--", literalPathspec(path)]
    }

    /// 印の判定に使う属性。`check-attr` はパターンではなくパス名を受け取るので、`:(literal)` は付けない。
    static func markerAttributeArguments(path: String) -> [String] {
        ["check-attr", "-z", "diff", "conflict-marker-size", "--", path]
    }

    /// git がバイナリとみなす目安と同じく、先頭のこのバイト数に NUL があればバイナリとして扱う。
    static let binaryProbeLength = 8000

    /// 競合したファイルを片方の側の内容で置き換え、解決済みにする（`git checkout --ours/--theirs` と `git add`）。
    /// 片方の側の内容そのものなので、印の確かめはしない。
    /// - Throws: その側にファイルが無い（片方で削除されている）ときなどは `GitError`。
    public func takeSide(_ side: ConflictSide, path: String) async throws {
        try await runner.run(Self.takeSideArguments(side, path: path), in: root)
        try await runner.run(Self.markResolvedArguments(path: path), in: root)
    }

    /// 手で直したファイルを解決済みにする（`git add`）。
    /// - Parameter allowConflictMarkers: 競合の印が残っていても解決済みにする（利用者が確認したとき）。
    /// - Throws: 印が残っていて `allowConflictMarkers` が false なら `ConflictMarkersRemainError`（`git add` はしない）。
    public func markResolved(path: String, allowConflictMarkers: Bool = false) async throws {
        if !allowConflictMarkers {
            let lines = try await remainingConflictMarkerLines(path: path)
            if !lines.isEmpty { throw ConflictMarkersRemainError(path: path, lines: lines) }
        }
        try await runner.run(Self.markResolvedArguments(path: path), in: root)
    }

    /// 作業ツリーのファイルに残っている競合の印の行。確かめる対象でないファイルは空。
    ///
    /// 対象にしないもの: 無い（削除で解決した）・普通のファイルでない（シンボリックリンク・サブモジュール）・
    /// バイナリ（属性の `-diff`・`binary`、または先頭に NUL がある）。印の長さは属性 `conflict-marker-size` に合わせる。
    public func remainingConflictMarkerLines(path: String) async throws -> [Int] {
        let url = URL(fileURLWithPath: root).appendingPathComponent(path)
        let attributes: [FileAttributeKey: Any]
        do {
            // シンボリックリンクはたどらずに、そのものの種類を見る。
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else { return [] }
        let result = try await runner.run(Self.markerAttributeArguments(path: path), in: root, readOnly: true)
        let values = Self.parseCheckAttr(result.stdout)
        if values["diff"] == "unset" { return [] }
        let data = try Data(contentsOf: url)
        if data.prefix(Self.binaryProbeLength).contains(0) { return [] }
        let size = Self.markerSize(attributeValue: values["conflict-marker-size"])
        return MergeText.conflictMarkerLines(in: String(decoding: data, as: UTF8.self), markerSize: size)
    }

    /// 属性 `conflict-marker-size` の値から印の長さを決める（正の整数でなければ git の既定の 7）。
    static func markerSize(attributeValue: String?) -> Int {
        guard let attributeValue, let size = Int(attributeValue), size > 0 else { return MergeText.defaultMarkerSize }
        return size
    }

    /// `git check-attr -z` の出力（`パス NUL 属性 NUL 値 NUL` の繰り返し）を、属性の名前から値への表にする。
    static func parseCheckAttr(_ data: Data) -> [String: String] {
        var parts = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if parts.last == "" { parts.removeLast() }
        var values: [String: String] = [:]
        var index = 0
        while index + 2 < parts.count {
            values[parts[index + 1]] = parts[index + 2]
            index += 3
        }
        return values
    }
}
