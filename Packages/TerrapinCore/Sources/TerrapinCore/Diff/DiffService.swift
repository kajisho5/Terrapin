import Foundation

/// 差分を git から読み取って `FileDiff` にまとめる。
public struct DiffService: Equatable, Sendable {
    /// 差分を出すすべての実行に付けるオプション。利用者の設定（色、外部の差分ツール、パスの前置き、
    /// リネーム検出の有無、サブモジュールの出し方の `diff.submodule`）で出力の形が変わらないようにする。
    /// サブモジュールは `Subproject commit <ハッシュ>` の行で出させる（`SubmoduleChange` がこの形を読む）。
    public static let diffOptions = [
        "--no-color", "--no-ext-diff", "-M", "--src-prefix=a/", "--dst-prefix=b/", "--submodule=short",
    ]

    /// `git diff` の呼び出し。`git diff` は `--no-optional-locks` を付けても、更新時刻だけ変わったファイルが
    /// あると索引を書き直す。書き直すとファイル監視が再び起きるので、設定で止める。
    static let diffCommand = ["-c", "diff.autoRefreshIndex=false", "diff"]

    /// git がバイナリかどうかを決めるときに調べる先頭のバイト数。
    static let binaryProbeLength = 8000

    public let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    public static func == (lhs: DiffService, rhs: DiffService) -> Bool {
        lhs.runner.gitPath == rhs.runner.gitPath && lhs.runner.baseEnvironment == rhs.runner.baseEnvironment
    }

    /// 作業ツリーの、まだステージしていない変更（索引との差）。未追跡のファイルは含まれない。
    /// - Parameters:
    ///   - root: リポジトリの最上位（正規化済みの絶対パス）。
    ///   - options: 空白の扱いと文脈の行数。既定値では何も付けない。
    public func unstagedDiff(root: String, options: DiffOptions = .standard) async throws -> [FileDiff] {
        try await diff(Self.diffCommand + Self.diffOptions + options.arguments, root: root)
    }

    /// ステージ済みの変更（HEAD と索引の差）。
    public func stagedDiff(root: String, options: DiffOptions = .standard) async throws -> [FileDiff] {
        try await diff(Self.diffCommand + ["--cached"] + Self.diffOptions + options.arguments, root: root)
    }

    /// 1 つのファイルについて、HEAD と作業ツリーの差（ステージ済みと未ステージを合わせたもの）。
    ///
    /// 変更がなければ空、あれば 1 件。まだコミットが 1 件もないリポジトリでは、空の状態との差を返す。
    /// 空白を無視する `options` では、空白だけが変わったファイルは git が何も出さないため空になる。
    /// - Parameter path: リポジトリの最上位からの相対パス。記号（`*` など）もそのままの文字として扱う。
    public func diffAgainstHead(root: String, path: String, options: DiffOptions = .standard) async throws -> [FileDiff] {
        let base: String
        if try await hasHead(root: root) {
            base = "HEAD"
        } else {
            base = try await emptyTree(root: root)
        }
        return try await diff(
            ["--literal-pathspecs"] + Self.diffCommand + Self.diffOptions + options.arguments + [base, "--", path],
            root: root
        )
    }

    /// コミット 1 件の変更（`git show` 相当）。マージコミットは 1 番目の親との差を返す。
    /// - Parameter commit: コミットを指す名前（ハッシュ、ブランチ名、タグ名など）。
    public func commitDiff(root: String, commit: String, options: DiffOptions = .standard) async throws -> [FileDiff] {
        try await diff(
            ["show", "--format=", "--diff-merges=first-parent"] + Self.diffOptions + options.arguments
                + ["--end-of-options", commit + "^{commit}", "--"],
            root: root
        )
    }

    /// 2 つのコミットの間の差（`git diff <base> <target>` 相当）。`base` から `target` への変更として返す。
    /// - Parameters:
    ///   - base: 比べる元のコミットを指す名前（ハッシュ、ブランチ名、タグ名など）。
    ///   - target: 比べる先のコミットを指す名前。
    ///   - options: 空白の扱いと文脈の行数。
    public func compareDiff(
        root: String, base: String, target: String, options: DiffOptions = .standard
    ) async throws -> [FileDiff] {
        try await diff(
            Self.diffCommand + Self.diffOptions + options.arguments
                + ["--end-of-options", base + "^{commit}", target + "^{commit}", "--"],
            root: root
        )
    }

    /// 未追跡のファイルを「全行が追加」の差分として返す。
    ///
    /// `git diff --no-index` は差があると終了コード 1 を返し `GitRunner` では失敗扱いになるため、
    /// git を使わずファイルを直接読んで組み立てる。バイナリの判定は git と同じ
    /// （先頭 8000 バイトに NUL があればバイナリ）。
    /// - Throws: ファイルを読めないとき、Foundation のエラーをそのまま投げる。
    public func untrackedDiff(root: String, path: String) async throws -> FileDiff {
        let absolutePath = root + "/" + path
        let newPath = path.precomposedStringWithCanonicalMapping
        let attributes = try FileManager.default.attributesOfItem(atPath: absolutePath)
        let data: Data
        let mode: String
        if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
            // git はリンクそのもの（リンク先のパス文字列）を中身として扱う。
            data = Data(try FileManager.default.destinationOfSymbolicLink(atPath: absolutePath).utf8)
            mode = "120000"
        } else {
            data = try Data(contentsOf: URL(fileURLWithPath: absolutePath))
            // git と同じく、持ち主が実行できるファイルを 100755、それ以外を 100644 とする。
            let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
            mode = permissions & 0o100 != 0 ? "100755" : "100644"
        }
        if data.prefix(Self.binaryProbeLength).contains(0) {
            return FileDiff(oldPath: nil, newPath: newPath, kind: .binary, newMode: mode)
        }
        return FileDiff(oldPath: nil, newPath: newPath, kind: .added, hunks: Self.allAddedHunks(data), newMode: mode)
    }

    /// ファイルの中身をそのまま「全行が追加」のハンク 1 つにする。空のファイルはハンクなし。
    static func allAddedHunks(_ data: Data) -> [DiffHunk] {
        guard !data.isEmpty else { return [] }
        var pieces = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        let endsWithNewline = data.last == 0x0A
        if endsWithNewline { pieces.removeLast() }
        let lines = pieces.enumerated().map { offset, piece in
            DiffLine(
                kind: .added, oldNumber: nil, newNumber: offset + 1, text: String(decoding: piece, as: UTF8.self),
                noNewlineAtEnd: !endsWithNewline && offset == pieces.count - 1
            )
        }
        return [DiffHunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: lines.count, lines: lines)]
    }

    private func diff(_ arguments: [String], root: String) async throws -> [FileDiff] {
        try DiffParser.parse(try await runner.run(arguments, in: root, readOnly: true).stdout)
    }

    /// HEAD がコミットを指しているか（最初のコミットより前は指していない）。
    private func hasHead(root: String) async throws -> Bool {
        do {
            try await runner.run(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], in: root, readOnly: true)
            return true
        } catch let error as GitError where error.exitCode == 1 && error.stderr.isEmpty {
            // `--quiet` 付きの rev-parse は、名前が無いだけなら何も出さずに終了コード 1 を返す。
            // それ以外の失敗（リポジトリではない、など）は標準エラーに理由が出るので、そのまま投げる。
            return false
        }
    }

    /// 何も入っていないツリーの ID（リポジトリのハッシュ方式に合わせて git に計算させる）。
    private func emptyTree(root: String) async throws -> String {
        let result = try await runner.run(["hash-object", "-t", "tree", "/dev/null"], in: root, readOnly: true)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
