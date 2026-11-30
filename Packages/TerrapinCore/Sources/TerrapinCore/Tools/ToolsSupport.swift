import Foundation

/// 呼び出し側の指定が git に渡せない形だったときのエラー（git は実行していない）。
public struct ToolsInputError: Error, Equatable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

/// このフォルダの各サービスが共通で使う小さな補助。
enum ToolsSupport {
    /// コミット名・ブランチ名として渡す文字列を確かめる。
    /// 先頭が `-` だと git にオプションとして読まれてしまうので、実行前に断る。
    static func requireRevision(_ value: String, label: String) throws -> String {
        guard !value.isEmpty else { throw ToolsInputError(tr("\(label)が空です")) }
        guard !value.hasPrefix("-") else { throw ToolsInputError(tr("\(label)の先頭に - は使えません: \(value)")) }
        return value
    }

    /// ファイルのパスの検査。`--` の後ろに置くので先頭の `-` は問題ないが、空は受け付けない。
    static func requirePath(_ value: String, label: String) throws -> String {
        guard !value.isEmpty else { throw ToolsInputError(tr("\(label)が空です")) }
        return value
    }

    /// 表示が翻訳される git の出力を文面で読む必要があるときだけ使う。
    /// `LC_ALL=C` を付けた同じ git の実行役を返す（`LANG` などより `LC_ALL` が優先される）。
    static func englishRunner(from runner: GitRunner) -> GitRunner {
        var environment = runner.baseEnvironment
        environment["LC_ALL"] = "C"
        return GitRunner(gitPath: runner.gitPath, environment: environment)
    }

    static func lines(_ data: Data) -> [String] {
        String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
    }

    static func trimmed(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
