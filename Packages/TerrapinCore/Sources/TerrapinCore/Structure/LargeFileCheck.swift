import Foundation

/// コミットしようとしているファイルのうち、Git LFS で追跡していない大きなファイル。
public struct LargeFile: Equatable, Sendable {
    /// リポジトリの最上位からの相対パス。
    public let path: String
    /// 作業ツリーでの大きさ（バイト）。
    public let size: Int64

    public init(path: String, size: Int64) {
        self.path = path
        self.size = size
    }
}

/// Git LFS で追跡していない大きなファイルをコミットしようとしていないかを調べる（Issue #33）。
///
/// 大きなファイルをそのままコミットすると、リポジトリが重くなり、GitHub などでは送れなくなる。
/// 「LFS で追跡している」は、そのパスの `filter` 属性が `lfs` であること（`git lfs track` が .gitattributes に書く形）。
public enum LargeFileCheck {
    /// 注意を出す大きさの既定（50 MB）。GitHub が警告を出し始める大きさに合わせる。
    public static let defaultThreshold: Int64 = 50 * 1024 * 1024

    /// LFS で追跡しているときの `filter` 属性の値。
    public static let lfsFilterValue = "lfs"

    /// `filter` 属性を調べる git の引数。パスはリポジトリの最上位からの相対パス。
    public static func checkAttributeArguments(paths: [String]) -> [String] {
        ["check-attr", "-z", "filter", "--"] + paths
    }

    /// `git check-attr -z filter -- <パス>...` の出力（`パス NUL 属性名 NUL 値 NUL` の繰り返し）を、パスごとの値にする。
    /// 値は `unspecified`（指定なし）・`unset`・`set`、または指定された文字列（LFS なら `lfs`）。
    /// - Returns: 3 つ組にそろわない末尾は捨てる（途中で切れた出力を信用しない）。
    public static func parseFilterAttributes(_ output: Data) -> [String: String] {
        // 値が空（`filter=`）のこともあるので、空の要素も数える（飛ばすと 3 つ組の区切りがずれる）。
        var fields = output.split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        // 出力は NUL で終わるので、最後の空の要素は区切りの後ろの分。
        if fields.last == "" { fields.removeLast() }
        var result: [String: String] = [:]
        var index = 0
        while index + 2 < fields.count {
            result[fields[index]] = fields[index + 2]
            index += 3
        }
        return result
    }

    /// 大きさが `threshold` を超え、LFS で追跡していないファイル（パスの順）。
    /// - Parameters:
    ///   - sizes: パスごとの大きさ。
    ///   - filters: パスごとの `filter` 属性の値（`parseFilterAttributes` の結果）。無いパスは「指定なし」として扱う。
    ///   - threshold: これを超えたら注意する大きさ（バイト）。ちょうど同じ大きさは注意しない。
    public static func untrackedLargeFiles(
        sizes: [String: Int64], filters: [String: String], threshold: Int64 = defaultThreshold
    ) -> [LargeFile] {
        sizes
            .filter { $0.value > threshold && filters[$0.key] != lfsFilterValue }
            .map { LargeFile(path: $0.key, size: $0.value) }
            .sorted { $0.path < $1.path }
    }

    /// 作業ツリーにある普通のファイルの大きさ。フォルダ・シンボリックリンク・無いファイル（削除した変更など）は入れない。
    /// - Parameter paths: リポジトリの最上位からの相対パス。
    public static func fileSizes(paths: [String], root: String) -> [String: Int64] {
        var result: [String: Int64] = [:]
        let base = URL(fileURLWithPath: root, isDirectory: true)
        for path in paths {
            let full = base.appendingPathComponent(path).path
            // attributesOfItem はシンボリックリンクをたどらないので、リンク先の大きさで注意を出すことはない。
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: full),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = (attributes[.size] as? NSNumber)?.int64Value
            else { continue }
            result[path] = size
        }
        return result
    }

    /// 選んだファイルのうち、LFS で追跡していない大きなファイルを調べる。
    /// `threshold` を超えるファイルだけを git に問い合わせるので、小さなファイルしか無いときは git を実行しない。
    /// - Parameters:
    ///   - paths: コミットしようとしているファイル（リポジトリの最上位からの相対パス）。
    ///   - threshold: これを超えたら注意する大きさ（バイト）。テストでは小さな値を渡す。
    /// - Throws: `git check-attr` が失敗したとき `GitError`。
    public static func find(
        paths: [String], root: String, runner: GitRunner, threshold: Int64 = defaultThreshold
    ) async throws -> [LargeFile] {
        let large = fileSizes(paths: paths, root: root).filter { $0.value > threshold }
        if large.isEmpty { return [] }
        let result = try await runner.run(
            checkAttributeArguments(paths: large.keys.sorted()), in: root, readOnly: true
        )
        return untrackedLargeFiles(sizes: large, filters: parseFilterAttributes(result.stdout), threshold: threshold)
    }
}
