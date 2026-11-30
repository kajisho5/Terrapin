import Foundation

/// 追跡ファイル一覧（`git ls-files -z`）を覚えておき、索引（`.git/index`）が変わったときだけ取り直す。
///
/// 作業ツリーのファイルを編集しただけでは追跡ファイルの一覧は変わらないので、そのたびに大きな出力を
/// 読み直さずに済む。一覧から作る「土台」（追跡ファイルと親フォルダを「変更なし」で埋めたもの）も同じ鍵で覚え、
/// 索引が変わらない間は作り直さずに各スナップショットで共有する。リポジトリごとに別々に覚える。
public actor TrackedFileCache {
    /// 索引ファイルの様子。変わったかどうかの判定に使う。
    struct IndexSignature: Equatable, Sendable {
        let modificationDate: Date
        let size: UInt64
        /// git は索引をロックファイルからの改名で書き換えるので、書き換えのたびに変わる。取れない環境では nil。
        let fileNumber: UInt64?
    }

    private struct Entry {
        /// 一覧を取ったときの索引の様子。索引がまだ無かったときは nil。
        var signature: IndexSignature?
        var files: [String]
        /// 一覧から作った土台。初めて求められたときに作る。
        var cleanBase: RollUp.CleanBase?
        /// 取り直すたびに増える番号。作った土台を、取り直した後の一覧に誤って付けないために使う。
        var generation: Int
    }

    private var indexPaths: [String: String] = [:]
    private var entries: [String: Entry] = [:]
    /// 捨てた回数。git を待っている間に捨てられた一覧を、待ち終わってから覚え直さないために使う。
    private var invalidationCount = 0

    /// 追跡ファイル一覧を git から取り直した回数（テストと診断用）。
    public private(set) var refreshCount = 0

    public init() {}

    /// 追跡中の全ファイル（相対パス・正規化済み）。索引が前回から変わっていなければ覚えていたものを返す。
    /// - Parameter root: リポジトリの最上位（正規化済みの絶対パス）。
    public func trackedFiles(root: String, runner: GitRunner) async throws -> [String] {
        try await currentEntry(root: root, runner: runner).files
    }

    /// 追跡ファイルと親フォルダを「変更なし」で埋めた土台。索引が前回から変わっていなければ前回と同じものを返す。
    /// - Parameters:
    ///   - root: リポジトリの最上位（正規化済みの絶対パス）。
    ///   - overrides: `git ls-files` の前に足す引数（`RepositoryConfigGuard` の `-c` の並び）。
    func cleanBase(root: String, runner: GitRunner, overrides: [String] = []) async throws -> RollUp.CleanBase {
        let entry = try await currentEntry(root: root, runner: runner, overrides: overrides)
        if let cleanBase = entry.cleanBase { return cleanBase }
        let built = RollUp.CleanBase(tracked: entry.files)
        // 待ちの間に別の呼び出しが取り直していたら、その一覧には付けない（作った土台は今回の結果としては正しい）。
        if entries[root]?.generation == entry.generation {
            entries[root]?.cleanBase = built
        }
        return built
    }

    private func currentEntry(root: String, runner: GitRunner, overrides: [String] = []) async throws -> Entry {
        let indexPath = try await resolveIndexPath(root: root, runner: runner)
        // 一覧を取る「前」に索引の様子を読む。取っている最中に索引が変わっても、次回は必ず取り直しになる。
        let signature = try Self.signature(ofFileAt: indexPath)
        if let entry = entries[root], entry.signature == signature { return entry }

        let invalidationsBefore = invalidationCount
        // `git ls-files` も索引を読むときに fsmonitor のフックを動かしうる（確かめた事実）ので、同じ引数を足す。
        let result = try await runner.run(overrides + StatusService.trackedArguments, in: root, readOnly: true)
        let files = StatusService.parseTrackedFiles(result.stdout)
        refreshCount += 1
        let entry = Entry(signature: signature, files: files, cleanBase: nil, generation: refreshCount)
        // 待っている間に捨てられていたら、今回の結果は返すが覚えない（手放したリポジトリの一覧が残り続けないように）。
        if invalidationCount == invalidationsBefore {
            entries[root] = entry
        }
        return entry
    }

    /// そのリポジトリについて覚えているものを捨てる（索引の場所も含む）。
    /// 状態を覚えるリポジトリを手放したとき・リポジトリでなくなったときに呼ぶ（`RepositoryStore`）。
    public func invalidate(root: String) {
        entries[root] = nil
        indexPaths[root] = nil
        invalidationCount += 1
    }

    /// 覚えているものをすべて捨てる。
    public func invalidateAll() {
        entries.removeAll()
        indexPaths.removeAll()
        invalidationCount += 1
    }

    /// 一覧を覚えているリポジトリの数（テストと診断用）。
    public var cachedRepositoryCount: Int { entries.count }

    /// 索引ファイルの場所。ワークツリーやサブモジュールでも `git rev-parse --git-path index` が正しい場所を返す。
    private func resolveIndexPath(root: String, runner: GitRunner) async throws -> String {
        if let known = indexPaths[root] { return known }
        let arguments = ["rev-parse", "--git-path", "index"]
        let result = try await runner.run(arguments, in: root, readOnly: true)
        let output = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
        guard !output.isEmpty else {
            throw GitError(arguments: arguments, exitCode: 0, stderr: tr("索引の場所が空だった"))
        }
        // 実行場所からの相対パスで返ることがあるので、最上位を基準に絶対パスにする。
        let path = output.hasPrefix("/") ? output : (root as NSString).appendingPathComponent(output)
        indexPaths[root] = path
        return path
    }

    /// 索引がまだ無い（最初のコミットもステージも無い）ときは nil。それ以外の読み取りの失敗は投げる。
    static func signature(ofFileAt path: String) throws -> IndexSignature? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            return IndexSignature(
                modificationDate: attributes[.modificationDate] as? Date ?? .distantPast,
                size: (attributes[.size] as? NSNumber)?.uint64Value ?? 0,
                fileNumber: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
            )
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return nil
        }
    }
}
