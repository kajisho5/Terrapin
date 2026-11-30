import Foundation

/// サブモジュールの差分（`Subproject commit <旧>` → `Subproject commit <新>`）を読んだもの。
public struct SubmoduleChange: Equatable, Sendable {
    /// サブモジュールの置き場所（リポジトリの最上位からの相対パス）。
    public let path: String
    /// 変更前に記録されていたコミットの完全なハッシュ。サブモジュールを足したときは nil。
    public let oldCommit: String?
    /// 変更後のコミットの完全なハッシュ。サブモジュールを外したときは nil。
    public let newCommit: String?
    /// 変更後の側に、サブモジュールの中のまだコミットしていない変更がある（git が `-dirty` を付けた）。
    public let isDirty: Bool

    public init(path: String, oldCommit: String?, newCommit: String?, isDirty: Bool = false) {
        self.path = path
        self.oldCommit = oldCommit
        self.newCommit = newCommit
        self.isDirty = isDirty
    }

    /// 記録しているコミットが変わったか（`-dirty` だけの違いではない）。
    public var commitChanged: Bool { oldCommit != newCommit }

    static let prefix = "Subproject commit "

    /// サブモジュールの差分なら読み取る。サブモジュールでない、または中身が `Subproject commit` の行の形でなければ nil
    /// （そのときは画面ではふつうのテキストの差分として見せる）。
    public static func detect(_ file: FileDiff) -> SubmoduleChange? {
        guard file.isSubmodule, !file.hunks.isEmpty else { return nil }
        var old: (hash: String, dirty: Bool)?
        var new: (hash: String, dirty: Bool)?
        for line in file.hunks.flatMap(\.lines) {
            guard let parsed = parseLine(line.text) else { return nil }
            switch line.kind {
            case .deleted:
                guard old == nil else { return nil }
                old = parsed
            case .added:
                guard new == nil else { return nil }
                new = parsed
            case .context:
                guard old == nil, new == nil else { return nil }
                old = parsed
                new = parsed
            }
        }
        guard old != nil || new != nil else { return nil }
        return SubmoduleChange(path: file.path, oldCommit: old?.hash, newCommit: new?.hash, isDirty: new?.dirty ?? false)
    }

    /// `Subproject commit <ハッシュ>[-dirty]` を読む。ハッシュは小文字の 16 進数で 40 桁か 64 桁。
    static func parseLine(_ text: String) -> (hash: String, dirty: Bool)? {
        guard text.hasPrefix(prefix) else { return nil }
        var hash = String(text.dropFirst(prefix.count))
        var dirty = false
        if hash.hasSuffix("-dirty") {
            hash.removeLast("-dirty".count)
            dirty = true
        }
        guard hash.count == 40 || hash.count == 64, hash.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return nil }
        return (hash, dirty)
    }

    /// 画面に出す 1 行目（「サブモジュール libs/payment: 1a2b3c4d → 5e6f7a8b」）。
    public var summary: String {
        let old = oldCommit.map { String($0.prefix(8)) } ?? tr("（なし）")
        let new = newCommit.map { String($0.prefix(8)) } ?? tr("（なし）")
        return tr("サブモジュール \(path): \(old) → \(new)")
    }
}

/// サブモジュールの 2 つのコミットの間の数（`git rev-list --left-right --count <旧>...<新>`）。
public enum SubmoduleCommitCount: Equatable, Sendable {
    /// 数えられた。`ahead` は新しい側にだけあるコミット（間のコミット）、`behind` は古い側にだけあるコミット
    /// （記録を古いコミットへ戻したときなど）。
    case counted(ahead: Int, behind: Int)
    /// サブモジュールの中身が取り出されていない（`git submodule update` の前など）ので数えられない。
    case notCheckedOut
    /// 足した・外した、または `-dirty` だけの違いで、2 つのコミットを比べる意味がない。
    case notApplicable

    /// 画面に出す文。`notApplicable` は空。
    public var text: String {
        switch self {
        case .counted(let ahead, let behind):
            var result = tr("間のコミット \(count: ahead) 件")
            if behind > 0 { result += tr("（古い側にだけあるコミット \(count: behind) 件）") }
            return result
        case .notCheckedOut:
            return tr("サブモジュールの中身が取り出されていないため、間のコミットは数えられません。")
        case .notApplicable:
            return ""
        }
    }

    /// `rev-list --left-right --count` の出力（「左の数 タブ 右の数」）を読む。読めなければ nil。
    static func parse(_ output: String) -> SubmoduleCommitCount? {
        let fields = output.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == "\t" || $0 == " " })
        guard fields.count == 2, let left = Int(fields[0]), let right = Int(fields[1]) else { return nil }
        return .counted(ahead: right, behind: left)
    }
}

/// `rev-list --count` の出力が読めなかったとき。
public struct SubmoduleCountParseError: Error, Equatable, Sendable {
    public let output: String

    public init(output: String) {
        self.output = output
    }
}

extension DiffService {
    /// サブモジュールの記録が変わったとき、2 つのコミットの間の数を、サブモジュールの中の git で数える。
    /// - Parameter root: 親のリポジトリの最上位。
    /// - Throws: サブモジュールの中にどちらかのコミットが無いときなど、git の失敗は `GitError`。
    ///   出力が読めないときは `SubmoduleCountParseError`。
    public func submoduleCommitCount(root: String, change: SubmoduleChange) async throws -> SubmoduleCommitCount {
        guard let old = change.oldCommit, let new = change.newCommit, change.commitChanged else { return .notApplicable }
        let submoduleRoot = (root as NSString).appendingPathComponent(change.path)
        // 中身の無いサブモジュールのフォルダで git を動かすと、親のリポジトリを相手にしてしまう。
        // サブモジュールの `.git`（ファイルかフォルダ）があるときだけ数える。
        guard FileManager.default.fileExists(atPath: (submoduleRoot as NSString).appendingPathComponent(".git")) else {
            return .notCheckedOut
        }
        let result = try await runner.run(
            ["rev-list", "--left-right", "--count", "--end-of-options", old + "..." + new], in: submoduleRoot, readOnly: true
        )
        let output = String(decoding: result.stdout, as: UTF8.self)
        guard let count = SubmoduleCommitCount.parse(output) else { throw SubmoduleCountParseError(output: output) }
        return count
    }
}
