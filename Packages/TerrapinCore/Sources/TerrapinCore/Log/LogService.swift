import Foundation

/// メッセージ・作者の検索語の解釈（git の `--grep` / `--author` に効く）。
public enum LogSearchMatching: String, CaseIterable, Hashable, Sendable {
    /// 文字どおりに探す（`--fixed-strings`）。画面の既定。
    case fixedStrings
    /// 基本正規表現（`--basic-regexp`。git だけで使うときの既定）。
    case basicRegex
    /// 拡張正規表現（`--extended-regexp`）。`+` `?` `|` `()` をそのまま書ける。
    case extendedRegex

    public var arguments: [String] {
        switch self {
        case .fixedStrings: return ["--fixed-strings"]
        case .basicRegex: return ["--basic-regexp"]
        case .extendedRegex: return ["--extended-regexp"]
        }
    }

    /// 画面に出す名前。
    public var title: String {
        switch self {
        case .fixedStrings: return tr("文字どおり（-F）")
        case .basicRegex: return tr("基本正規表現")
        case .extendedRegex: return tr("拡張正規表現（-E）")
        }
    }
}

/// 変更の中身で探すときの探し方（https://git-scm.com/docs/git-log の `-S` と `-G`）。
public enum LogContentSearchKind: Equatable, Sendable {
    /// その文字の数が変わった（増えた・減った）差分のあるコミット（`-S<文字>`。文字どおりに探す）。
    /// 同じ文字の行を動かしただけ、書き換えても数が同じ、というコミットは当たらない。
    case occurrences
    /// 追加・削除した行が正規表現に当たる差分のあるコミット（`-G<正規表現>`）。文字の数が変わらなくても当たる。
    case changedLines
}

/// 履歴の取り方の指定。
public struct LogQuery: Equatable, Sendable {
    public enum Scope: Equatable, Sendable {
        /// 現在のブランチ（HEAD）から辿れる履歴。
        case head
        /// すべてのブランチ・タグから辿れる履歴（`--all`）。
        case all
        /// 指定した参照（ブランチ名、タグ名、ハッシュ）から辿れる履歴。
        case ref(String)
    }

    public var scope: Scope
    /// 返す件数の上限（`--max-count`）。nil は上限なし。
    public var maxCount: Int?
    /// 先頭から読み飛ばす件数（`--skip`）。
    public var skip: Int
    /// メッセージの検索語（`--grep`）。解釈は `searchMatching` と `ignoresCase` で決まる（既定は大文字小文字を区別せず、
    /// 記号も文字どおり）。nil と空文字は絞り込みなし。
    public var messageSearch: String?
    /// 作者の検索語（`--author`）。名前とメールアドレスが対象。扱いは `messageSearch` と同じ。
    public var authorSearch: String?
    /// 検索語を文字どおりに探すか、正規表現として読むか。git では `messageSearch` と `authorSearch` の両方に効く。
    public var searchMatching: LogSearchMatching
    /// 大文字小文字を区別しない（`--regexp-ignore-case`）。
    public var ignoresCase: Bool
    /// このファイル（またはフォルダ）の履歴だけに絞る。リポジトリの最上位からの相対パス。
    public var path: String?
    /// `path` のリネーム前まで辿る（`--follow`）。git は 1 つのファイルでしか辿れないので、フォルダのときは false にする。
    public var followsRenames: Bool
    /// この日時以降のコミットだけ（`--since`。git はコミッターの日時で比べる）。nil は絞り込みなし。
    public var since: Date?
    /// この日時以前のコミットだけ（`--until`。境目の日時ちょうどのコミットは含む）。nil は絞り込みなし。
    public var until: Date?
    /// マージコミットを出さない（`--no-merges`）。
    public var excludesMerges: Bool
    /// 最初の親だけを辿る（`--first-parent`）。取り込んだブランチ側のコミットを出さない。
    public var firstParentOnly: Bool
    /// 変更したファイルのパスに、この文字を含むコミットだけ（大文字小文字は区別しない。記号も文字どおり）。
    /// `path` を指定しているときは使わない（git はパスの指定を「どれかに当たる」で組み合わせるため、両方は渡せない）。
    public var pathSearch: String?
    /// 起点のコミットだけを出し、その先（親）を辿らない（`--no-walk`）。ハッシュでコミットを探すときに使う。
    public var noWalk: Bool
    /// 変更の中身で探す文字（`-S` / `-G`。探し方は `contentSearchKind`）。nil と空文字は絞り込みなし。
    /// 大文字小文字は `ignoresCase` に従う（git の `--regexp-ignore-case` は `-S` / `-G` にも効く）。
    public var contentSearch: String?
    public var contentSearchKind: LogContentSearchKind
    /// `path` のファイルの、この行の範囲の履歴だけを辿る（`-L<開始>,<終了>:<ファイル>`）。nil は範囲なし。
    /// git の決まり（https://git-scm.com/docs/git-log の `-L`）で、パスの指定（`path` の `--` 以降、`pathSearch`）とは一緒に渡せず、
    /// 起点は 1 つだけ（`scope` の `.all` は使えない）。行番号は起点のコミットのファイルでの番号。
    /// `--follow` も付けない（パスの指定が 1 つ要るため。`-L` は自分でリネーム前まで辿る）。
    /// 変更の中身の検索（`-S` / `-G`）と `--no-walk` も渡さない（`-L` との組み合わせは Git 2.54 より前では正しく絞られない）。
    public var lineRange: LogLineRange?

    public init(
        scope: Scope = .head, maxCount: Int? = nil, skip: Int = 0,
        messageSearch: String? = nil, authorSearch: String? = nil, path: String? = nil, followsRenames: Bool = true,
        since: Date? = nil, until: Date? = nil, excludesMerges: Bool = false, firstParentOnly: Bool = false,
        pathSearch: String? = nil, noWalk: Bool = false, searchMatching: LogSearchMatching = .fixedStrings,
        ignoresCase: Bool = true, contentSearch: String? = nil, contentSearchKind: LogContentSearchKind = .occurrences
    ) {
        self.scope = scope
        self.maxCount = maxCount
        self.skip = skip
        self.messageSearch = messageSearch
        self.authorSearch = authorSearch
        self.path = path
        self.followsRenames = followsRenames
        self.since = since
        self.until = until
        self.excludesMerges = excludesMerges
        self.firstParentOnly = firstParentOnly
        self.pathSearch = pathSearch
        self.noWalk = noWalk
        self.searchMatching = searchMatching
        self.ignoresCase = ignoresCase
        self.contentSearch = contentSearch
        self.contentSearchKind = contentSearchKind
    }
}

/// コミット 1 件で変更されたファイルの 1 件。
public struct ChangedFile: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case added
        case modified
        case deleted
        case renamed
        case copied
        /// ファイルの種類が変わった（通常のファイル ⇄ シンボリックリンクなど）。
        case typeChanged
    }

    /// リポジトリの最上位からの相対パス（リネーム・コピーのときは新しい名前）。
    public let path: String
    public let status: Status
    /// リネーム・コピーのときの元のパス。
    public let originalPath: String?

    public init(path: String, status: Status, originalPath: String? = nil) {
        self.path = path
        self.status = status
        self.originalPath = originalPath
    }
}

public struct Branch: Equatable, Sendable {
    /// 表示用の短い名前（`main`、`origin/main`）。
    public let name: String
    /// 完全な名前（`refs/heads/main`、`refs/remotes/origin/main`）。
    public let fullName: String
    public let isRemote: Bool
    /// 先端のコミットの完全なハッシュ。
    public let commitHash: String
    /// 追跡先（上流）の短い名前（`origin/main`）。設定されていなければ nil。
    public let upstream: String?
    public let isCurrent: Bool

    public init(
        name: String, fullName: String, isRemote: Bool, commitHash: String, upstream: String? = nil, isCurrent: Bool = false
    ) {
        self.name = name
        self.fullName = fullName
        self.isRemote = isRemote
        self.commitHash = commitHash
        self.upstream = upstream
        self.isCurrent = isCurrent
    }
}

public struct BranchList: Equatable, Sendable {
    /// 現在のブランチ名。ブランチ上にいない（detached）ときは nil。
    /// コミットがまだ無いリポジトリでは名前だけがあり、`local` には現れない。
    public var current: String?
    public var local: [Branch]
    /// リモートのブランチ。`origin/HEAD` のような別名は含めない。
    public var remote: [Branch]

    public init(current: String? = nil, local: [Branch] = [], remote: [Branch] = []) {
        self.current = current
        self.local = local
        self.remote = remote
    }
}

/// コミット履歴・変更ファイル・ブランチ一覧を git から読み取る。
public struct LogService: Sendable {
    public static let changedFilesArguments = [
        "diff-tree", "--no-commit-id", "--name-status", "-r", "-z", "-M", "--root", "--diff-merges=first-parent",
    ]
    public static let branchFormat = "%(refname)%00%(objectname)%00%(upstream)%00%(symref)"
    public static let branchArguments = ["for-each-ref", "--format=" + branchFormat, "refs/heads", "refs/remotes"]
    public static let currentBranchArguments = ["symbolic-ref", "-q", "HEAD"]
    static let headExistsArguments = ["rev-parse", "--verify", "-q", "HEAD"]
    static let anyRefArguments = ["for-each-ref", "--count=1", "--format=%(refname)"]

    public let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// `git log` に渡す引数の並び。
    public static func logArguments(_ query: LogQuery) -> [String] {
        // 子より先に親が出ない順にする（枝分かれ図の計算がこの順を前提にしている）。
        if let lineRange = query.lineRange, let path = nonEmpty(query.path) {
            return lineRangeLogArguments(query, path: path, lineRange: lineRange)
        }
        var arguments = ["log"] + LogParser.outputArguments + ["--date-order"]
        if let maxCount = query.maxCount { arguments.append("--max-count=\(maxCount)") }
        if query.skip > 0 { arguments.append("--skip=\(query.skip)") }
        arguments += filterArguments(query)
        if nonEmpty(query.path) != nil && query.followsRenames { arguments.append("--follow") }
        return arguments + revisionAndPathArguments(query)
    }

    /// 行の範囲の履歴（`-L`）の引数の並び。出力はパッチを伴うので、読むのは `LineRangeLogParser`。
    static func lineRangeLogArguments(_ query: LogQuery, path: String, lineRange: LogLineRange) -> [String] {
        var arguments = ["log"] + LineRangeLogParser.outputArguments + ["--date-order"]
        if let maxCount = query.maxCount { arguments.append("--max-count=\(maxCount)") }
        if query.skip > 0 { arguments.append("--skip=\(query.skip)") }
        var filters = query
        filters.contentSearch = nil
        filters.noWalk = false
        arguments += filterArguments(filters)
        arguments.append("-L\(lineRange.start),\(lineRange.end):" + path)
        switch query.scope {
        case .head, .all:
            // 起点は 1 つだけ。`.all` は渡せないので、現在のブランチから辿る。
            break
        case .ref(let name):
            arguments += ["--end-of-options", name]
        }
        return arguments
    }

    /// 件数・出力の形を除いた、コミットの絞り込みの引数（検索語、期間、マージ、最初の親）。
    /// `git log` のほか、同じ範囲を数える `git shortlog` にも使う。
    static func filterArguments(_ query: LogQuery) -> [String] {
        var arguments: [String] = []
        let message = nonEmpty(query.messageSearch)
        let author = nonEmpty(query.authorSearch)
        let content = nonEmpty(query.contentSearch)
        if (message != nil || author != nil || content != nil) && query.ignoresCase {
            arguments.append("--regexp-ignore-case")
        }
        if message != nil || author != nil {
            // 既定では入力された文字をそのまま探す（正規表現として解釈させない）。
            arguments += query.searchMatching.arguments
            if let message { arguments.append("--grep=" + message) }
            if let author { arguments.append("--author=" + author) }
        }
        if let content {
            // `-S` は文字どおりに探す（`--pickaxe-regex` は付けない）。`-G` はいつも正規表現。
            // `--fixed-strings` などは `--grep` / `--author` の解釈だけを変え、ここには効かない。
            switch query.contentSearchKind {
            case .occurrences: arguments.append("-S" + content)
            case .changedLines: arguments.append("-G" + content)
            }
        }
        if query.excludesMerges { arguments.append("--no-merges") }
        if query.firstParentOnly { arguments.append("--first-parent") }
        // `@<秒> +0000` は git がそのままの時刻として読む書き方（ロケールや「yesterday」のような解釈に左右されない）。
        if let since = query.since { arguments.append("--since=" + gitTimestamp(since)) }
        if let until = query.until { arguments.append("--until=" + gitTimestamp(until)) }
        if query.noWalk { arguments.append("--no-walk") }
        return arguments
    }

    /// 起点（範囲）と、パスの絞り込みの引数。
    /// - Parameter explicitHead: 現在のブランチを `HEAD` と書いて渡すか。`git shortlog` は起点を省くと
    ///   標準入力を読もうとするので、そのときは true にする。
    static func revisionAndPathArguments(_ query: LogQuery, explicitHead: Bool = false) -> [String] {
        var arguments: [String] = []
        switch query.scope {
        case .head:
            if explicitHead { arguments.append("HEAD") }
        case .all:
            // Terrapin が控えのために結んだ参照（`refs/terrapin/`。消したブランチの先端など）からは辿らない。
            arguments += UndoRefs.revisionExcludeArguments + ["--all"]
        case .ref(let name):
            // `-` で始まる名前をオプションと取り違えさせない。
            arguments += ["--end-of-options", name]
        }
        if let path = nonEmpty(query.path) {
            // `[` や `*` を含むファイル名を、パターンではなく名前そのものとして扱わせる。
            arguments += ["--", ":(literal)" + path]
        } else if let search = nonEmpty(query.pathSearch) {
            // 「どこかにこの文字を含むパス」。git のパターンの `*` は `/` もまたぐ。記号は `\` で文字どおりにする。
            arguments += ["--", ":(icase)*" + escapePathPattern(search) + "*"]
        }
        return arguments
    }

    /// git のパスのパターンで特別な意味を持つ文字（`*` `?` `[` `]` `\`）の前に `\` を付ける。
    static func escapePathPattern(_ text: String) -> String {
        var escaped = ""
        for character in text {
            if "*?[]\\".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        return escaped
    }

    static func gitTimestamp(_ date: Date) -> String {
        "@\(Int64(date.timeIntervalSince1970.rounded(.down))) +0000"
    }

    static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    /// 履歴を新しい順に返す。
    ///
    /// コミットがまだ 1 件も無いとき（init 直後）は、エラーにせず空の配列を返す。
    /// - Parameter root: リポジトリの最上位（正規化済みの絶対パス）。
    /// - Throws: それ以外の失敗（参照が存在しない、リポジトリではない、など）は `GitError`。
    public func commits(root: String, query: LogQuery = LogQuery()) async throws -> [Commit] {
        if query.lineRange != nil, Self.nonEmpty(query.path) != nil {
            return try await lineRangePage(root: root, query: query).commits
        }
        let result: GitCommandResult
        do {
            if Self.nonEmpty(query.contentSearch) != nil {
                // 変更の中身を探すと、大きなリポジトリでは全部の差分を読むので時間がかかる。呼び出した Task を
                // キャンセルしたら git を止められるよう、止められる実行（`runStreaming`）で読む。出力は終わってからまとめて使う。
                result = try await runner.runStreaming(Self.logArguments(query), in: root, readOnly: true) { _ in }
            } else {
                result = try await runner.run(Self.logArguments(query), in: root, readOnly: true)
            }
        } catch let error as GitError {
            if await hasNoCommits(root: root, scope: query.scope) { return [] }
            throw error
        }
        return try LogParser.parse(result.stdout)
    }

    /// コミット 1 件で変更されたファイルの一覧。
    ///
    /// マージコミットは 1 番目の親（取り込み先のブランチ）との差、つまりマージで入ってきた変更を返す。最初のコミットは全ファイルが追加になる。
    /// - Parameter commit: コミットのハッシュ、または参照の名前。
    public func changedFiles(root: String, commit: String) async throws -> [ChangedFile] {
        // 注釈つきタグを渡されてもコミットとして扱う。
        let arguments = Self.changedFilesArguments + ["--end-of-options", commit + "^{commit}"]
        let result = try await runner.run(arguments, in: root, readOnly: true)
        return try Self.parseChangedFiles(result.stdout)
    }

    /// ローカル・リモートのブランチ一覧と現在のブランチ。
    public func branches(root: String) async throws -> BranchList {
        let current = try await currentBranch(root: root)
        let result = try await runner.run(Self.branchArguments, in: root, readOnly: true)
        return try Self.parseBranches(result.stdout, current: current)
    }

    /// 現在のブランチ名。ブランチ上にいない（detached）ときは nil。
    public func currentBranch(root: String) async throws -> String? {
        do {
            let result = try await runner.run(Self.currentBranchArguments, in: root, readOnly: true)
            let name = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
            return name.hasPrefix("refs/heads/") ? String(name.dropFirst("refs/heads/".count)) : name
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `-q` つきの symbolic-ref は、HEAD がブランチを指していないときだけ終了コード 1 を返す
            // （それ以外の失敗は 128）。文面ではなく終了コードで見分けるので、表示言語に左右されない。
            return nil
        }
    }

    /// 「履歴の取得に失敗したのは、まだコミットが無いからか」を、エラーの文面に頼らずに確かめる。
    /// 確かめる途中で別の失敗が起きたら false を返し、呼び出し側が元のエラーを投げる。
    func hasNoCommits(root: String, scope: LogQuery.Scope) async -> Bool {
        if scope == .all { return false }   // `--all` はコミットが無くても成功するので、失敗は別の原因。
        do {
            try await runner.run(Self.headExistsArguments, in: root, readOnly: true)
            return false   // HEAD にコミットがある。
        } catch let error as GitError {
            // `--verify -q` は、HEAD がまだコミットを指していないときだけ何も言わずに終了コード 1 を返す。
            guard error.exitCode == 1, error.kind != .launchFailed else { return false }
        } catch {
            return false
        }
        if scope == .head { return true }
        // 参照を指定された場合は、リポジトリに参照が 1 つも無いときだけ「0 件」とみなす
        // （他にブランチがあるのに存在しない名前を指定されたのなら、それは本当のエラー）。
        do {
            let result = try await runner.run(Self.anyRefArguments, in: root, readOnly: true)
            return result.stdout.isEmpty
        } catch {
            return false
        }
    }

    /// `--name-status -z` の出力を読む。
    /// 1 件は「状態 NUL パス NUL」、リネームとコピーは「状態 NUL 元のパス NUL 新しいパス NUL」。
    static func parseChangedFiles(_ data: Data) throws -> [ChangedFile] {
        let tokens = data.split(separator: 0, omittingEmptySubsequences: true).map { String(decoding: $0, as: UTF8.self) }
        var files: [ChangedFile] = []
        var index = 0
        func nextPath(after record: String) throws -> String {
            guard index < tokens.count else { throw LogParseError(record: record) }
            defer { index += 1 }
            return tokens[index].precomposedStringWithCanonicalMapping
        }
        while index < tokens.count {
            let code = tokens[index]
            index += 1
            switch code.first {
            case "A": files.append(ChangedFile(path: try nextPath(after: code), status: .added))
            case "M": files.append(ChangedFile(path: try nextPath(after: code), status: .modified))
            case "D": files.append(ChangedFile(path: try nextPath(after: code), status: .deleted))
            case "T": files.append(ChangedFile(path: try nextPath(after: code), status: .typeChanged))
            case "R", "C":
                let original = try nextPath(after: code)
                let path = try nextPath(after: code)
                files.append(ChangedFile(path: path, status: code.first == "R" ? .renamed : .copied, originalPath: original))
            default:
                throw LogParseError(record: code)
            }
        }
        return files
    }

    /// `for-each-ref --format=<branchFormat>` の出力を読む。1 行が 1 件で、項目は NUL 区切り
    /// （参照の名前に改行と NUL は使えない）。
    static func parseBranches(_ data: Data, current: String?) throws -> BranchList {
        var list = BranchList(current: current)
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            let fields = line.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count == 4 else { throw LogParseError(record: String(decoding: line, as: UTF8.self)) }
            let fullName = fields[0]
            let upstream = fields[2].isEmpty ? nil : shortName(fields[2])
            if fullName.hasPrefix("refs/heads/") {
                let name = shortName(fullName)
                list.local.append(Branch(
                    name: name, fullName: fullName, isRemote: false, commitHash: fields[1],
                    upstream: upstream, isCurrent: name == current
                ))
            } else if fullName.hasPrefix("refs/remotes/") {
                if !fields[3].isEmpty { continue }   // `origin/HEAD` のような別名（他の参照を指すだけのもの）
                list.remote.append(Branch(
                    name: shortName(fullName), fullName: fullName, isRemote: true, commitHash: fields[1], upstream: upstream
                ))
            } else {
                throw LogParseError(record: String(decoding: line, as: UTF8.self))
            }
        }
        return list
    }

    private static func shortName(_ fullName: String) -> String {
        for prefix in ["refs/heads/", "refs/remotes/"] where fullName.hasPrefix(prefix) {
            return String(fullName.dropFirst(prefix.count))
        }
        return fullName
    }
}
