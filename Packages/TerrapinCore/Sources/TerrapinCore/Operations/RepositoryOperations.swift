import Foundation
import TerrapinIPC

/// git を呼ぶ前に分かる、指定の誤り。
public enum RepositoryOperationError: Error, Equatable, Sendable {
    /// コミットするファイルが 1 つも選ばれていない。
    case noPathsSelected
    /// 名前やパターンが使えない形（空、`-` 始まり、改行入りなど）。
    case invalidArgument(String)
    /// 取り消しの対象に未追跡のファイル・フォルダが指定された（消さないための拒否）。
    case untrackedPathsCannotBeReverted([String])
    /// すでにリポジトリの中にある場所で初期化しようとした。値はその場所。
    case alreadyInsideRepository(String)
    /// ブランチ上にいない（detached）ため、ブランチ名が必要な操作ができない。
    case detachedHead
    /// 送り先のリモートを 1 つに決められない。値は登録されているリモート名。
    case remoteNotDetermined([String])
    /// 選んだファイルだけを退避しようとしたが、未追跡のものしか無いパスがある（未追跡も含める指定が要る）。値はそのパス。
    case untrackedPathsNeedIncludeUntracked([String])
}

/// Stash の 1 件。
public struct StashEntry: Equatable, Sendable {
    /// `stash@{番号}` の番号。0 がいちばん新しい。
    public let index: Int
    /// git が記録した説明（例: `On main: 作業中`、`WIP on main: 1a2b3c4 直前のコミット`）。
    public let message: String
    public let date: Date
    public let hash: String

    public init(index: Int, message: String, date: Date, hash: String) {
        self.index = index
        self.message = message
        self.date = date
        self.hash = hash
    }
}

/// 1 つのリポジトリに対する、書き込みを伴う操作。
///
/// - パスはリポジトリの最上位からの相対パス（最上位より下の絶対パスも可）。記号は特別扱いせず、文字どおりに扱う。
/// - 同じリポジトリへの書き込みが重ならないよう、`RepositoryQueue.write` の中から呼ぶこと。
/// - 取り消せない操作でも確認は出さない。確認は画面側の責任。
public struct RepositoryOperations: Sendable {
    public let runner: GitRunner
    /// リポジトリの最上位（正規化済みの絶対パス）。
    public let root: String

    public init(runner: GitRunner, root: String) {
        self.runner = runner
        self.root = root
    }

    // MARK: - ステージ

    /// 指定したものをステージする（未追跡の追加、変更、削除のどれも扱う）。
    /// - Parameter force: 無視設定に当たるものも追加する（`git add -f`）。既定では git が断る。
    ///   フォルダを指定したときは、その中の無視されたものは（force でなければ）黙って飛ばされる。
    public func add(paths: [String], force: Bool = false) async throws {
        let selected = try normalized(paths)
        guard !selected.isEmpty else { return }
        try await git(force ? ["add", "--force"] : ["add"], paths: selected)
    }

    /// 無視設定に当たるもの（git が `-f` なしでは断るもの）を除いて追加し、除いたものを返す（返す順は指定の順）。
    /// ショートカットメニューの Add で、無視されたものを選んでいても、ほかのものは追加できるようにするため。
    @discardableResult
    public func addExceptIgnored(paths: [String]) async throws -> [String] {
        let selected = try normalized(paths)
        let ignored = try await ignoredPaths(selected)
        let rest = selected.filter { !ignored.contains($0) }
        if !rest.isEmpty { try await git(["add"], paths: rest) }
        return ignored
    }

    /// 指定したもののうち、無視設定に当たるもの（`git check-ignore`）。追跡中のものは含まれない（git と同じ）。
    /// 返す順は指定の順。そのまま `add` に渡すと git が断るものの一覧になる。
    public func ignoredPaths(_ paths: [String]) async throws -> [String] {
        let selected = try normalized(paths)
        guard !selected.isEmpty else { return [] }
        var input = Data()
        for path in selected {
            input.append(Data(path.utf8))
            input.append(0)
        }
        let output: Data
        do {
            // check-ignore は pathspec の印（--literal-pathspecs）を受け付けない。標準入力のパスは文字どおりに読まれる。
            output = try await runner.run(
                ["check-ignore", "-z", "--stdin"], in: root, standardInput: input, readOnly: true
            ).stdout
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            return []   // 「どれも無視されていない」は終了コード 1（エラーは 128）
        }
        let ignored = Set(String(decoding: output, as: UTF8.self).split(separator: "\0").map {
            String($0).precomposedStringWithCanonicalMapping
        })
        return selected.filter { ignored.contains($0) }
    }

    /// 指定したもののステージを外す。作業ツリーの内容は変えない。
    public func unstage(paths: [String]) async throws {
        let selected = try normalized(paths)
        guard !selected.isEmpty else { return }
        try await git(["reset", "--quiet"], paths: selected)
    }

    // MARK: - コミット

    /// `paths` に指定したものだけをコミットする。ステージ済みのほかの変更は、ステージされたまま残る。
    ///
    /// - 未追跡のものが選ばれていたら、追加してからコミットする（コミットに失敗した場合、追加した状態は残る）。
    /// - 削除されたファイルも指定できる。リネームは、元のパスと新しいパスの両方を指定する。
    /// - `amend` が true で `paths` が空のときは、直前のコミットのメッセージだけを書き換える。
    /// - マージの途中では、git が一部だけのコミットを受け付けないため失敗する。
    ///
    /// - Returns: できたコミットのハッシュ。
    /// - Throws: `paths` が空で `amend` でもないとき `RepositoryOperationError.noPathsSelected`。
    @discardableResult
    public func commit(message: String, paths: [String], amend: Bool = false) async throws -> String {
        let selected = try normalized(paths)
        if selected.isEmpty && !amend { throw RepositoryOperationError.noPathsSelected }

        if !selected.isEmpty {
            let chosen = Set(selected)
            let untracked = try await statusEntries()
                .filter { $0.state == .untracked && !Self.selections(covering: $0.path, in: chosen).isEmpty }
                .map(\.path)
            if !untracked.isEmpty { try await git(["add"], paths: untracked) }
        }

        // メッセージは引数にせずファイルで渡す（記号・改行・`-` 始まりで壊れないように）。
        let messageFile = try TemporaryFile.write(Data(message.utf8))
        defer { try? FileManager.default.removeItem(at: messageFile) }
        var arguments = ["commit", "--only", "-F", messageFile.path]
        if amend { arguments.append("--amend") }
        if selected.isEmpty {
            try await git(arguments)
        } else {
            try await git(arguments, paths: selected)
        }
        guard let hash = try await resolve("HEAD") else {
            throw GitError(arguments: arguments, exitCode: 0, stderr: tr("HEAD を確認できない"))
        }
        return hash
    }

    /// 直近のコミットメッセージ（新しい順。同じ文面は 1 つにまとめるので `limit` より少ないことがある）。
    public func recentMessages(limit: Int = 20) async throws -> [String] {
        guard limit > 0, try await resolve("HEAD") != nil else { return [] }
        let result = try await git(["log", "-z", "-n", String(limit), "--format=%B"], readOnly: true)
        var seen = Set<String>()
        return result.stdout.split(separator: 0, omittingEmptySubsequences: true)
            .map { Self.trimmingTrailingNewlines(String(decoding: $0, as: UTF8.self)) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 直前のコミットのメッセージ（Amend 用）。コミットがまだ無いときは nil。
    public func lastCommitMessage() async throws -> String? {
        guard try await resolve("HEAD") != nil else { return nil }
        let result = try await git(["log", "-1", "--format=%B"], readOnly: true)
        return Self.trimmingTrailingNewlines(String(decoding: result.stdout, as: UTF8.self))
    }

    // MARK: - 取り消し

    /// 追跡中のファイルの変更を捨て、コミット済み（HEAD）の状態に戻す。ステージ済みの変更も戻す。
    ///
    /// **取り消せない操作。** 捨てた変更は元に戻せない。
    ///
    /// - 新しく追加（ステージ）しただけのファイルは、ステージを外すだけでファイルは残す。
    /// - リネームは、元のパスを戻し、新しいパスのファイルは未追跡として残す。
    /// - フォルダを指定した場合、その中の未追跡ファイルには触れない。
    ///
    /// - Throws: 未追跡のファイル（または未追跡のものしか無いフォルダ）が指定されたとき
    ///   `RepositoryOperationError.untrackedPathsCannotBeReverted`。このとき何も変更しない。
    public func revert(paths: [String]) async throws {
        let selected = try normalized(paths)
        guard !selected.isEmpty else { return }
        let chosen = Set(selected)

        var matched: [String: [StatusEntry]] = [:]
        for entry in try await statusEntries() {
            var owners = Self.selections(covering: entry.path, in: chosen)
            if let original = entry.originalPath { owners.formUnion(Self.selections(covering: original, in: chosen)) }
            for owner in owners { matched[owner, default: []].append(entry) }
        }

        var untracked: [String] = []
        var toUnstage = Set<String>()   // HEAD に無いもの。ステージを外すだけ。
        var toRestore = Set<String>()   // HEAD にあるもの。HEAD の内容に戻す。
        for path in selected {
            guard let entries = matched[path] else {
                // 変更が無いか、git が知らないパス。後者は git がエラーにする。
                toRestore.insert(path)
                continue
            }
            if entries.allSatisfy({ $0.state == .untracked }) {
                untracked.append(path)
                continue
            }
            for entry in entries where entry.state != .untracked {
                if Self.existsInHead(entry) { toRestore.insert(entry.path) } else { toUnstage.insert(entry.path) }
                if let original = entry.originalPath { toRestore.insert(original) }
            }
        }
        guard untracked.isEmpty else { throw RepositoryOperationError.untrackedPathsCannotBeReverted(untracked) }

        if !toUnstage.isEmpty { try await git(["reset", "--quiet"], paths: toUnstage.sorted()) }
        if !toRestore.isEmpty { try await git(["checkout", "--quiet", "HEAD"], paths: toRestore.sorted()) }
    }

    // MARK: - ブランチ

    /// 手元にあるブランチへ切り替える。
    /// 未コミットの変更が切り替え先と食い違うときは、git が拒否して `GitError` になる（変更は失われない）。
    public func switchBranch(name: String) async throws {
        try Self.validate(name: name)
        try await git(["switch", "--no-guess", name])
    }

    /// ブランチを作る。上流（追跡先）は設定しない。
    /// - Parameters:
    ///   - from: 起点（ブランチ名・タグ・コミット）。nil なら現在のコミット。
    ///   - switchTo: 作ったブランチへ切り替えるか。
    public func createBranch(name: String, from: String? = nil, switchTo: Bool = false) async throws {
        try Self.validate(name: name)
        if let from { try Self.validate(name: from) }
        let start = from.map { [$0] } ?? []
        if switchTo {
            try await git(["switch", "--no-track", "-c", name] + start)
        } else {
            try await git(["branch", "--no-track", name] + start)
        }
    }

    /// リモートのブランチ（例: `origin/feature/cart`）を追跡する、手元のブランチを作る。
    /// - Parameters:
    ///   - localName: 手元のブランチ名。nil ならリモート名を除いた名前（例: `feature/cart`）。
    /// - Returns: 作った手元のブランチ名。
    @discardableResult
    public func createTrackingBranch(
        remoteBranch: String, localName: String? = nil, switchTo: Bool = true
    ) async throws -> String {
        try Self.validate(name: remoteBranch)
        let name: String
        if let localName {
            name = localName
        } else {
            // リモート名に `/` が入ることもあるので、登録済みの名前のうち最も長く一致するものを除く。
            let prefix = try await remoteNames().map { $0 + "/" }
                .filter { remoteBranch.hasPrefix($0) }.max { $0.count < $1.count }
            guard let prefix else {
                throw RepositoryOperationError.invalidArgument(remoteBranch)
            }
            name = String(remoteBranch.dropFirst(prefix.count))
        }
        try Self.validate(name: name)
        let start = "refs/remotes/" + remoteBranch
        if switchTo {
            try await git(["switch", "--track", "-c", name, start])
        } else {
            try await git(["branch", "--track", name, start])
        }
        return name
    }

    // MARK: - Stash

    /// 作業中の変更を退避する。
    ///
    /// `paths` を渡すと、そのファイル（フォルダはその中）の変更だけを退避し、ほかの変更は手元に残す（`git stash push -- <パス>`）。
    /// `includeUntracked` と組み合わせると、未追跡のファイルも `paths` に当たるものだけが退避される
    /// （git 2.43 で確かめた。公式の文書（https://git-scm.com/docs/git-stash ）には、この組み合わせの記述が無い）。
    /// `includeUntracked` なしで、追跡しているファイルに当たらない（未追跡のものしか無い）パスを渡すと git が
    /// 「did not match any file(s) known to git」で断るので、先に調べて
    /// `RepositoryOperationError.untrackedPathsNeedIncludeUntracked` を投げる（このとき何も退避しない）。
    ///
    /// - Returns: 退避したら true。退避する変更が無かったら false。
    @discardableResult
    public func stashSave(message: String? = nil, includeUntracked: Bool = false, paths: [String] = []) async throws -> Bool {
        let selected = try normalized(paths)
        if !selected.isEmpty && !includeUntracked {
            let untrackedOnly = try await untrackedOnlySelections(selected)
            if !untrackedOnly.isEmpty { throw RepositoryOperationError.untrackedPathsNeedIncludeUntracked(untrackedOnly) }
        }
        let before = try await resolve("refs/stash")
        var arguments = ["stash", "push"]
        if includeUntracked { arguments.append("--include-untracked") }
        if let message, !message.isEmpty { arguments += ["-m", message] }
        if selected.isEmpty {
            try await git(arguments)
        } else {
            // 全体の `--literal-pathspecs` は stash の内部の処理を狂わせる（パスなしの `-u` で未追跡が退避されなくなる）ので、
            // パスごとに `:(literal)` を付けて、記号（`*` など）を文字どおりに扱わせる。
            var input = Data()
            for path in selected {
                input.append(Data((":(literal)" + path).utf8))
                input.append(0)
            }
            try await runner.run(arguments + Self.pathsFromStandardInput, in: root, standardInput: input)
        }
        return try await resolve("refs/stash") != before
    }

    /// 選んだもののうち、追跡しているファイルに 1 つも当たらず、未追跡のものだけに当たるもの（返す順は指定の順）。
    private func untrackedOnlySelections(_ selected: [String]) async throws -> [String] {
        let chosen = Set(selected)
        var untrackedOwners = Set<String>()
        for entry in try await statusEntries() where entry.state == .untracked {
            untrackedOwners.formUnion(Self.selections(covering: entry.path, in: chosen))
        }
        guard !untrackedOwners.isEmpty else { return [] }
        let candidates = selected.filter { untrackedOwners.contains($0) }
        // 候補のうち、追跡しているファイルを含むもの（フォルダの中に追跡中のファイルがある場合など）は除く。
        let result = try await git(["--literal-pathspecs", "ls-files", "-z", "--"] + candidates, readOnly: true)
        var tracked = Set<String>()
        for record in result.stdout.split(separator: 0, omittingEmptySubsequences: true) {
            let path = String(decoding: record, as: UTF8.self).precomposedStringWithCanonicalMapping
            tracked.formUnion(Self.selections(covering: path, in: Set(candidates)))
        }
        return candidates.filter { !tracked.contains($0) }
    }

    /// 退避の一覧（新しい順）。
    public func stashList() async throws -> [StashEntry] {
        let result = try await git(["stash", "list", "-z", "--format=%H%x1f%ct%x1f%gs"], readOnly: true)
        return Self.parseStashList(result.stdout)
    }

    /// `stashPatch` が git に渡す引数（`git stash show -p --binary` に、当て直せるパッチにするための指定を足したもの）。
    ///
    /// - `--include-untracked`: 未追跡のファイルも退避した Stash（`-u`）では、そのファイルも「新しいファイル」として入れる
    ///   （git 2.32 から。未追跡を含まない Stash に付けても結果は変わらない。git 2.43 で確かめた）。付けないと、
    ///   未追跡のファイルが抜けたパッチになる。
    /// - `--binary`: バイナリの中身も入れる（無いと「Binary files differ」だけになり、当てられない）。
    /// - `--no-ext-diff`・`--no-textconv`・`--no-color`・接頭辞: 利用者の設定（外部の差分ツール、textconv、色、
    ///   `diff.noprefix`・`diff.mnemonicPrefix`）で、`git apply` が読めない形になるのを防ぐ。
    static func stashPatchArguments(index: Int) throws -> [String] {
        [
            "stash", "show", "--include-untracked", "-p", "--binary", "--no-color", "--no-ext-diff", "--no-textconv",
            "--src-prefix=a/", "--dst-prefix=b/", try stashReference(index),
        ]
    }

    /// 退避の中身を、`git apply` で当て直せるパッチにする（退避を作ったときのコミットとの差分）。読むだけで、何も変えない。
    ///
    /// 索引に載せていたかどうかの区別はパッチには残らない（作業ツリーの中身の差分になる）。
    public func stashPatch(index: Int = 0) async throws -> Data {
        try await git(Self.stashPatchArguments(index: index), readOnly: true).stdout
    }

    /// 退避を作業ツリーに戻し、一覧から消す。競合したときは `GitError` になり、退避は一覧に残る。
    public func stashPop(index: Int = 0) async throws {
        try await git(["stash", "pop", try Self.stashReference(index)])
    }

    /// 退避を作業ツリーに戻す。一覧には残す。
    public func stashApply(index: Int = 0) async throws {
        try await git(["stash", "apply", try Self.stashReference(index)])
    }

    /// 退避を一覧から消す。
    ///
    /// **取り消せない操作。** 消した退避の内容は、通常の操作では取り戻せない。
    public func stashDrop(index: Int = 0) async throws {
        try await git(["stash", "drop", try Self.stashReference(index)])
    }

    // MARK: - 無視

    /// 最上位の `.gitignore` にパターンを 1 行足す。ファイルが無ければ作る。
    /// 既存の内容には触れず末尾に足す。同じ行がすでにあれば何もしない。
    /// - Returns: 足したら true。すでにあったら false。
    @discardableResult
    public func addToGitignore(pattern: String) async throws -> Bool {
        let line = pattern.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, !line.contains(where: \.isNewline) else {
            throw RepositoryOperationError.invalidArgument(pattern)
        }
        let url = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(".gitignore")
        guard FileManager.default.fileExists(atPath: url.path) else {
            try Data((line + "\n").utf8).write(to: url)
            return true
        }
        guard let addition = Self.gitignoreAddition(pattern: line, existing: try Data(contentsOf: url)) else {
            return false
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: addition)
        return true
    }

    /// 既存の `.gitignore` の末尾に足すバイト列。同じ行がすでにあれば nil。
    static func gitignoreAddition(pattern: String, existing: Data) -> Data? {
        let lines = existing.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { line -> String in
            let text = String(decoding: line, as: UTF8.self)
            return text.hasSuffix("\r") ? String(text.dropLast()) : text
        }
        if lines.contains(pattern) { return nil }
        // 既存の改行の種類に合わせる。
        let newline = existing.range(of: Data("\r\n".utf8)) != nil ? "\r\n" : "\n"
        let needsLeadingNewline = !existing.isEmpty && existing.last != UInt8(ascii: "\n")
        return Data(((needsLeadingNewline ? newline : "") + pattern + newline).utf8)
    }

    // MARK: - 通信

    /// リモートから取得する。認証の入力を許す。Task のキャンセルで中止できる。
    /// - Parameters:
    ///   - remote: リモート名。nil なら既定のリモート。
    ///   - prune: リモートで消されたブランチを、手元の追跡情報からも消すか。
    ///   - onOutput: 進み具合。届いた順に呼ばれる。
    public func fetch(
        remote: String? = nil, prune: Bool = false,
        onOutput: @escaping @Sendable (GitOutputLine) -> Void = { _ in }
    ) async throws {
        var arguments = ["fetch", "--progress"]
        if prune { arguments.append("--prune") }
        if let remote {
            try Self.validate(name: remote)
            arguments.append(remote)
        }
        try await network(arguments, onOutput: onOutput)
    }

    /// 上流から取り込む。認証の入力を許す。Task のキャンセルで中止できる。
    /// 競合したときは `GitError` になり、リポジトリは競合の解決待ちの状態で残る。
    /// - Parameter rebase: true なら手元のコミットを付け替える（rebase）。false ならマージする。
    public func pull(
        rebase: Bool = false, onOutput: @escaping @Sendable (GitOutputLine) -> Void = { _ in }
    ) async throws {
        // マージのときにメッセージの編集画面を開かせない。
        try await network(["pull", "--progress"] + (rebase ? ["--rebase"] : ["--no-rebase", "--no-edit"]), onOutput: onOutput)
    }

    /// 現在のブランチを送る。認証の入力を許す。Task のキャンセルで中止できる。
    ///
    /// **`forceWithLease` は取り消せない操作。** リモート側のコミットを上書きして失わせることがある
    /// （最後に取得したあとで他の人が送っていた場合だけは拒否される）。
    ///
    /// - Parameters:
    ///   - setUpstream: 現在のブランチを同じ名前でリモートに送り、上流として設定する（初回の Push 用）。
    ///   - remote: `setUpstream` のときの送り先。nil なら `origin`、無ければ唯一のリモート。
    public func push(
        setUpstream: Bool = false, forceWithLease: Bool = false, remote: String? = nil,
        onOutput: @escaping @Sendable (GitOutputLine) -> Void = { _ in }
    ) async throws {
        try await UndoRefs.checkBeforePush(runner: runner, root: root)
        var arguments = ["push", "--progress"]
        if forceWithLease { arguments.append("--force-with-lease") }
        if setUpstream {
            guard let branch = try await currentBranch() else { throw RepositoryOperationError.detachedHead }
            let target: String
            if let remote {
                try Self.validate(name: remote)
                target = remote
            } else {
                let names = try await remoteNames()
                guard let found = names.contains("origin") ? "origin" : (names.count == 1 ? names[0] : nil) else {
                    throw RepositoryOperationError.remoteNotDetermined(names)
                }
                target = found
            }
            arguments += ["--set-upstream", target, "refs/heads/\(branch):refs/heads/\(branch)"]
        } else if let remote {
            try Self.validate(name: remote)
            arguments.append(remote)
        }
        try await network(arguments, onOutput: onOutput)
    }

    // MARK: - 作成

    /// リポジトリを複製する。認証の入力を許す。Task のキャンセルで中止できる。
    /// - Parameters:
    ///   - url: 複製元の URL またはパス。
    ///   - destination: 作るフォルダのパス（その親フォルダは存在していること）。
    /// - Returns: 複製してできたリポジトリへの操作。
    @discardableResult
    public static func clone(
        url: String, into destination: String, options: CloneOptions = CloneOptions(), runner: GitRunner,
        onOutput: @escaping @Sendable (GitOutputLine) -> Void = { _ in }
    ) async throws -> RepositoryOperations {
        guard !url.isEmpty else { throw RepositoryOperationError.invalidArgument(url) }
        guard !destination.isEmpty else { throw RepositoryOperationError.invalidArgument(destination) }
        let parent = (destination as NSString).deletingLastPathComponent
        try await runner.runStreaming(
            try cloneArguments(url: url, destination: destination, options: options),
            in: parent, interactive: true, onOutput: onOutput
        )
        return RepositoryOperations(runner: runner, root: PathKey.normalize(path: destination))
    }

    /// `git clone` に渡す引数の並び。
    /// - Throws: 取り方の指定が使えない形（`--depth` が 1 未満）のとき `RepositoryOperationError.invalidArgument`。
    public static func cloneArguments(url: String, destination: String, options: CloneOptions = CloneOptions()) throws -> [String] {
        ["clone", "--progress"] + (try options.arguments()) + ["--", url, destination]
    }

    /// フォルダを新しいリポジトリにする。
    /// - Throws: すでにリポジトリの中にあるとき `RepositoryOperationError.alreadyInsideRepository`。
    @discardableResult
    public static func initRepository(at directory: String, runner: GitRunner) async throws -> RepositoryOperations {
        let target = PathKey.normalize(path: directory)
        if let existing = RepositoryLocator.findRoot(for: target) {
            throw RepositoryOperationError.alreadyInsideRepository(existing)
        }
        // `.git` が見当たらなくても、git がリポジトリの中だと判断する場所（bare など）は断る。
        do {
            try await runner.run(["rev-parse", "--git-dir"], in: target, readOnly: true)
            throw RepositoryOperationError.alreadyInsideRepository(target)
        } catch let error as GitError where error.exitCode == 128 {
            // リポジトリの外では終了コード 128 で失敗する。これが普通の経路。
        }
        try await runner.run(["init"], in: target)
        return RepositoryOperations(runner: runner, root: target)
    }

    // MARK: - 内部

    /// パスの記号（`*` や `:` など）を特別扱いさせない。パスを渡す実行にだけ付ける
    /// （git が内部で記号つきのパスを使う stash などに付けると、正しく動かなくなる）。
    private static let literalPathspecs = ["--literal-pathspecs"]
    /// パスの一覧を標準入力から NUL 区切りで渡す指定。引数にすると、数が多いときに長さの上限を超えるため。
    private static let pathsFromStandardInput = ["--pathspec-from-file=-", "--pathspec-file-nul"]

    @discardableResult
    private func git(_ arguments: [String], readOnly: Bool = false) async throws -> GitCommandResult {
        try await runner.run(arguments, in: root, readOnly: readOnly)
    }

    @discardableResult
    private func git(_ arguments: [String], paths: [String]) async throws -> GitCommandResult {
        var input = Data()
        for path in paths {
            input.append(Data(path.utf8))
            input.append(0)
        }
        return try await runner.run(
            Self.literalPathspecs + arguments + Self.pathsFromStandardInput, in: root, standardInput: input
        )
    }

    private func network(
        _ arguments: [String], onOutput: @escaping @Sendable (GitOutputLine) -> Void
    ) async throws {
        try await runner.runStreaming(arguments, in: root, interactive: true, onOutput: onOutput)
    }

    /// 未追跡のファイルを 1 つずつ並べた状態の一覧（無視されているものは含めない）。
    private func statusEntries() async throws -> [StatusEntry] {
        let result = try await git(["status", "--porcelain=v2", "-z", "-uall"], readOnly: true)
        return try StatusParser.parse(result.stdout).entries
    }

    /// 名前が指すコミットのハッシュ。存在しなければ nil。
    private func resolve(_ name: String) async throws -> String? {
        do {
            let result = try await git(["rev-parse", "--quiet", "--verify", name + "^{commit}"], readOnly: true)
            return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch let error as GitError where error.exitCode == 1 {
            return nil   // 「無い」は終了コード 1 で返る
        }
    }

    /// 現在のブランチ名。ブランチ上にいない（detached）ときは nil。
    private func currentBranch() async throws -> String? {
        do {
            let result = try await git(["symbolic-ref", "--quiet", "--short", "HEAD"], readOnly: true)
            return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch let error as GitError where error.exitCode == 1 {
            return nil
        }
    }

    private func remoteNames() async throws -> [String] {
        let result = try await git(["remote"], readOnly: true)
        return String(decoding: result.stdout, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    }

    /// パスを最上位からの相対パスにそろえる（git の出力と同じ NFC。末尾の `/` は除く）。
    private func normalized(_ paths: [String]) throws -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for original in paths {
            var path = original.precomposedStringWithCanonicalMapping
            if path.hasPrefix(root + "/") { path = String(path.dropFirst(root.count + 1)) }
            while path.hasSuffix("/") { path.removeLast() }
            guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0") else {
                throw RepositoryOperationError.invalidArgument(original)
            }
            if seen.insert(path).inserted { result.append(path) }
        }
        return result
    }

    /// `path` 自身か、その上位のフォルダにあたる選択を返す。
    static func selections(covering path: String, in selected: Set<String>) -> Set<String> {
        var result = Set<String>()
        var current = path
        while true {
            if selected.contains(current) { result.insert(current) }
            guard let slash = current.lastIndex(of: "/") else { break }
            current = String(current[..<slash])
        }
        return result
    }

    /// コミット済み（HEAD）に同じパスがあるか。状態を表す 2 文字から判断する。
    static func existsInHead(_ entry: StatusEntry) -> Bool {
        if entry.state == .conflict {
            // 自分側（HEAD）に中身がある組み合わせ: 自分が追加・相手が削除・双方が追加・双方が変更。
            return ["AU", "UD", "AA", "UU"].contains(entry.xy)
        }
        if entry.originalPath != nil { return false }   // リネーム・コピー先
        return entry.xy.first != "A" && entry.xy != ".A"
    }

    static func parseStashList(_ data: Data) -> [StashEntry] {
        var entries: [StashEntry] = []
        for record in data.split(separator: 0, omittingEmptySubsequences: true) {
            let fields = String(decoding: record, as: UTF8.self)
                .split(separator: "\u{1f}", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, let seconds = TimeInterval(fields[1]) else { continue }
            entries.append(StashEntry(
                index: entries.count, message: String(fields[2]), date: Date(timeIntervalSince1970: seconds),
                hash: String(fields[0])
            ))
        }
        return entries
    }

    private static func stashReference(_ index: Int) throws -> String {
        guard index >= 0 else { throw RepositoryOperationError.invalidArgument(String(index)) }
        return "stash@{\(index)}"
    }

    /// オプションと取り違えられる名前を断る。
    private static func validate(name: String) throws {
        guard !name.isEmpty, !name.hasPrefix("-"), !name.contains(where: { $0.isNewline || $0 == "\0" }) else {
            throw RepositoryOperationError.invalidArgument(name)
        }
    }

    private static func trimmingTrailingNewlines(_ text: String) -> String {
        var result = Substring(text)
        while let last = result.last, last.isNewline { result.removeLast() }
        return String(result)
    }
}
