import Foundation

/// 書き出しの形式。
public enum ExportFormat: String, Equatable, Sendable {
    case zip
    /// tar を gzip で固めたもの。`git archive` が gzip を呼ぶので、gzip コマンドが必要（macOS には入っている）。
    case tarGz = "tar.gz"
}

/// 書き出しの指定。
public struct ExportRequest: Equatable, Sendable {
    /// 書き出す参照（ブランチ名・タグ名・コミット）。
    public var revision: String
    /// 出力先のファイル。絶対パスで渡す（相対パスはリポジトリの最上位が基準になる）。
    public var outputPath: String
    public var format: ExportFormat
    /// 一部のフォルダ・ファイルだけに絞る（リポジトリの最上位からの相対パス）。空は全体。
    public var paths: [String]
    /// 中身に付ける最上位のフォルダ名（例 `sample-shop-1.0`）。nil は付けない。末尾の `/` は付けても付けなくてもよい。
    public var prefix: String?

    public init(revision: String, outputPath: String, format: ExportFormat, paths: [String] = [], prefix: String? = nil) {
        self.revision = revision
        self.outputPath = outputPath
        self.format = format
        self.paths = paths
        self.prefix = prefix
    }
}

public struct ExportService: Sendable {
    private let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// 指定した参照の中身をファイルに書き出す（`git archive`）。作業ツリーの未コミットの変更は入らない。
    /// 出力先のフォルダは先に作っておく必要がある。同名のファイルがあれば上書きされる。
    public func export(root: String, request: ExportRequest) async throws {
        try await runner.run(try Self.arguments(for: request), in: root, readOnly: true)
    }

    static func arguments(for request: ExportRequest) throws -> [String] {
        let revision = try ToolsSupport.requireRevision(request.revision, label: tr("書き出す参照"))
        guard !request.outputPath.isEmpty else { throw ToolsInputError(tr("出力先が空です")) }
        var arguments = ["archive", "--format=" + request.format.rawValue, "--output=" + request.outputPath]
        if let prefix = request.prefix, !prefix.isEmpty {
            arguments.append("--prefix=" + (prefix.hasSuffix("/") ? prefix : prefix + "/"))
        }
        arguments.append(revision)
        if !request.paths.isEmpty {
            arguments.append("--")
            arguments += try request.paths.map { try ToolsSupport.requirePath($0, label: tr("対象のパス")) }
        }
        return arguments
    }
}
