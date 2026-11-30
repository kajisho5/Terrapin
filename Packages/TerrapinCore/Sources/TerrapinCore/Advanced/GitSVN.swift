import Foundation

/// `git svn` が使えるかどうか（`git svn --version` の結果から決める）。
public enum SVNAvailability: Equatable, Sendable {
    /// 使える。値は `git svn --version` の 1 行目（例 `git-svn version 2.50.0 (svn 1.14.5)`）。
    case available(version: String)
    /// 使っている git に `svn` の命令が無い。
    case notInstalled(detail: String)
    /// git-svn はあるが、Subversion の Perl 用の部品（SVN::Core など）が読み込めない。
    case missingPerlBindings(detail: String)
    /// それ以外の理由で失敗した。
    case failed(detail: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    /// git の出力（英語の表示で実行したもの）から判定する。
    public static func classify(succeeded: Bool, stdout: String, stderr: String) -> SVNAvailability {
        let out = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if succeeded {
            let first = out.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return .available(version: first)
        }
        let text = err.isEmpty ? out : err
        if text.contains("'svn' is not a git command") { return .notInstalled(detail: text) }
        if text.contains("Can't locate SVN/") || text.contains("Need SVN::Core") {
            return .missingPerlBindings(detail: text)
        }
        return .failed(detail: text)
    }

    /// 使えないときの理由と入れ方の案内。使えるときは nil。
    /// - Parameter gitPath: 今使っている git の場所（案内に出す）。
    public func guidance(gitPath: String) -> String? {
        let install = tr("Homebrew で「brew install git-svn」を実行すると、git svn と、それが使う Subversion が入ります。")
            + tr("Homebrew の git-svn は Homebrew の git に組み込まれるので、Terrapin の設定で使う git を ")
            + tr("Homebrew の git（Apple シリコンは /opt/homebrew/bin/git、Intel は /usr/local/bin/git）にしてください。")
        switch self {
        case .available:
            return nil
        case .notInstalled:
            return tr("いま使っている git（\(gitPath)）には git svn が含まれていません。")
                + tr("Apple 付属の git（Xcode の Command Line Tools）には含まれていないことがあります。\n") + install
        case .missingPerlBindings:
            return tr("git svn はありますが、Subversion の Perl 用の部品（SVN::Core）を読み込めませんでした。\n") + install
        case .failed:
            return tr("git svn --version が失敗しました。下の出力を確認してください。\n") + install
        }
    }

    public var detail: String {
        switch self {
        case .available(let version): return version
        case .notInstalled(let detail), .missingPerlBindings(let detail), .failed(let detail): return detail
        }
    }
}

/// git-svn の設定にある SVN の取得元 1 件（`svn-remote.<名前>.url`）。
public struct SVNRemote: Equatable, Sendable {
    public let name: String
    public let url: String

    public init(name: String, url: String) {
        self.name = name
        self.url = url
    }
}

/// このリポジトリが git-svn のリポジトリかどうか。
public struct SVNRepositoryState: Equatable, Sendable {
    /// `.git/svn` のフォルダがある。
    public let hasSVNMetadata: Bool
    /// 設定にある SVN の取得元。
    public let remotes: [SVNRemote]

    public init(hasSVNMetadata: Bool, remotes: [SVNRemote]) {
        self.hasSVNMetadata = hasSVNMetadata
        self.remotes = remotes
    }

    public var isSVNRepository: Bool { hasSVNMetadata || !remotes.isEmpty }

    static let configArguments = ["config", "-z", "--get-regexp", "^svn-remote\\."]

    /// `git config -z --get-regexp ^svn-remote\.` の出力を読む。1 件は「キー 改行 値 NUL」。
    /// `url` のキーだけを取り出す（名前には `.` が入りうるので、最初の `svn-remote.` と最後の `.url` の間を名前とする）。
    public static func parseRemotes(_ data: Data) -> [SVNRemote] {
        var remotes: [SVNRemote] = []
        for item in data.split(separator: 0, omittingEmptySubsequences: true) {
            let text = String(decoding: item, as: UTF8.self)
            guard let newline = text.firstIndex(of: "\n") else { continue }
            let key = String(text[..<newline])
            guard key.hasPrefix("svn-remote."), key.hasSuffix(".url") else { continue }
            let name = String(key.dropFirst("svn-remote.".count).dropLast(".url".count))
            guard !name.isEmpty, !remotes.contains(where: { $0.name == name }) else { continue }
            remotes.append(SVNRemote(name: name, url: String(text[text.index(after: newline)...])))
        }
        return remotes
    }
}

/// git-svn のリポジトリに対する操作。
public enum SVNCommand: String, CaseIterable, Identifiable, Sendable {
    case fetch
    case rebase
    case dcommit
    case info

    public var id: String { rawValue }

    /// 画面に出す操作名（TortoiseGit に合わせる）。
    public var title: String {
        switch self {
        case .fetch: return "SVN Fetch"
        case .rebase: return "SVN Rebase"
        case .dcommit: return "SVN DCommit"
        case .info: return tr("SVN の情報")
        }
    }

    public var explanation: String {
        switch self {
        case .fetch: return tr("SVN の新しいリビジョンを取得します。手元のブランチは変わりません。")
        case .rebase: return tr("SVN の新しいリビジョンを取得し、手元のコミットをその上に付け直します。")
        case .dcommit: return tr("手元のコミットを 1 つずつ SVN へ送ります。送ったコミットは SVN のリビジョンに置き換わります。")
        case .info: return tr("作業ツリーの SVN 側の情報（URL・リビジョンなど）を表示します。")
        }
    }

    /// git に渡す引数。
    public var arguments: [String] { ["svn", rawValue] }

    /// リポジトリを書き換えるか（書き換えるものは順番待ちを通す）。
    public var writesRepository: Bool { self != .info }

    /// SVN のサーバーと通信するか（認証を求められうる）。
    public var usesNetwork: Bool { self != .info }

    /// DCommit の前に送るコミットを確かめる引数。
    public static let dcommitDryRunArguments = ["svn", "dcommit", "--dry-run"]
}

/// `git svn dcommit --dry-run` の結果。
public struct SVNDryRunPlan: Equatable, Sendable {
    /// 送り先の SVN の URL（`Committing to <URL> ...` の行）。
    public let targets: [String]
    /// 送るコミットのハッシュ（送る順）。
    public let commits: [String]

    public init(targets: [String], commits: [String]) {
        self.targets = targets
        self.commits = commits
    }

    /// 出力を読む。git-svn は送る予定のコミットごとに `diff-tree <コミット>~1 <コミット>` を 1 行出す。
    public static func parse(_ output: String) -> SVNDryRunPlan {
        var targets: [String] = []
        var commits: [String] = []
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Committing to "), line.hasSuffix(" ...") {
                let url = line.dropFirst("Committing to ".count).dropLast(" ...".count)
                targets.append(String(url))
                continue
            }
            let parts = line.split(separator: " ")
            guard parts.count == 3, parts[0] == "diff-tree", parts[1] == parts[2] + "~1" else { continue }
            let hash = String(parts[2])
            guard hash.allSatisfy(\.isHexDigit), !commits.contains(hash) else { continue }
            commits.append(hash)
        }
        return SVNDryRunPlan(targets: targets, commits: commits)
    }
}

/// 送るコミット 1 件。
public struct SVNPendingCommit: Equatable, Sendable, Identifiable {
    public let hash: String
    public let subject: String

    public var id: String { hash }

    public init(hash: String, subject: String) {
        self.hash = hash
        self.subject = subject
    }
}

/// SVN の取り込み方（ブランチ・タグの配置）。
public enum SVNLayout: Equatable, Sendable {
    /// 指定しない（URL の場所をそのまま 1 本の履歴として取り込む）。
    case none
    /// 標準の配置（`trunk` `branches` `tags`。`-s`）。
    case standard
    /// 場所を個別に指定する（`-T` `-b` `-t`）。空のものは渡さない。
    case custom(trunk: String, branches: String, tags: String)
}

/// SVN からの Clone の指定。
public struct SVNCloneOptions: Equatable, Sendable {
    public var url: String
    /// 作るフォルダ（絶対パス）。親フォルダは先にある必要がある。
    public var destination: String
    public var layout: SVNLayout

    public init(url: String, destination: String, layout: SVNLayout = .standard) {
        self.url = url
        self.destination = destination
        self.layout = layout
    }

    /// git を実行するフォルダ（作るフォルダの親）。
    public var parentDirectory: String { (destination as NSString).deletingLastPathComponent }

    /// 指定の誤り。無ければ nil。
    public var problem: String? {
        do {
            _ = try Self.arguments(self)
            return nil
        } catch let error as ToolsInputError {
            return error.message
        } catch {
            return String(describing: error)
        }
    }

    /// `git svn clone` に渡す引数。
    public static func arguments(_ options: SVNCloneOptions) throws -> [String] {
        let url = options.url.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty else { throw ToolsInputError(tr("SVN の URL が空です")) }
        guard !url.hasPrefix("-") else { throw ToolsInputError(tr("URL の先頭に - は使えません: \(url)")) }
        guard url.contains("://") else {
            throw ToolsInputError(tr("URL は svn:// や https:// などの形で入力してください: \(url)"))
        }
        let destination = options.destination.trimmingCharacters(in: .whitespaces)
        guard !destination.isEmpty else { throw ToolsInputError(tr("作るフォルダが空です")) }
        guard destination.hasPrefix("/") else { throw ToolsInputError(tr("作るフォルダは絶対パスで指定してください")) }
        var arguments = ["svn", "clone"]
        switch options.layout {
        case .none:
            break
        case .standard:
            arguments.append("-s")
        case let .custom(trunk, branches, tags):
            let pairs = [("-T", trunk, tr("trunk の場所")), ("-b", branches, tr("branches の場所")), ("-t", tags, tr("tags の場所"))]
            var any = false
            for (flag, value, label) in pairs {
                let text = value.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                arguments += [flag, try ToolsSupport.requireRevision(text, label: label)]
                any = true
            }
            guard any else { throw ToolsInputError(tr("trunk・branches・tags の場所を 1 つ以上入れてください")) }
        }
        arguments += [url, destination]
        return arguments
    }
}

/// git svn を実行する。
public struct SVNService: Sendable {
    private let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// `git svn --version` で使えるかを確かめる。git を起動できないときは投げる。
    /// - Parameter directory: 実行するフォルダ（どこでもよい）。
    public func availability(in directory: String) async throws -> SVNAvailability {
        // 判定は英語の文面で行う。
        let english = ToolsSupport.englishRunner(from: runner)
        do {
            let result = try await english.run(["svn", "--version"], in: directory, readOnly: true)
            return .classify(succeeded: true, stdout: String(decoding: result.stdout, as: UTF8.self), stderr: result.stderr)
        } catch let error as GitError where error.kind != .launchFailed {
            return .classify(succeeded: false, stdout: "", stderr: error.stderr)
        }
    }

    /// git-svn のリポジトリかどうかを読む。
    public func repositoryState(root: String) async throws -> SVNRepositoryState {
        let located = try await runner.run(["rev-parse", "--git-path", "svn"], in: root, readOnly: true)
        let path = ToolsSupport.trimmed(located.stdout)
        var isDirectory: ObjCBool = false
        let full = path.hasPrefix("/") ? path : (root as NSString).appendingPathComponent(path)
        let hasMetadata = !path.isEmpty
            && FileManager.default.fileExists(atPath: full, isDirectory: &isDirectory) && isDirectory.boolValue
        let remotes: [SVNRemote]
        do {
            let result = try await runner.run(SVNRepositoryState.configArguments, in: root, readOnly: true)
            remotes = SVNRepositoryState.parseRemotes(result.stdout)
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed {
            // `--get-regexp` は、当てはまる設定が 1 つも無いときに終了コード 1 を返す。
            remotes = []
        }
        return SVNRepositoryState(hasSVNMetadata: hasMetadata, remotes: remotes)
    }

    /// DCommit で送るコミットを、何も送らずに調べる（`git svn dcommit --dry-run`）。
    /// - Returns: 送り先と、送るコミット（件名つき、送る順）。
    public func dcommitPlan(root: String) async throws -> (plan: SVNDryRunPlan, commits: [SVNPendingCommit], output: String) {
        let result = try await runner.run(SVNCommand.dcommitDryRunArguments, in: root, interactive: true)
        let output = String(decoding: result.stdout, as: UTF8.self)
        let plan = SVNDryRunPlan.parse(output)
        guard !plan.commits.isEmpty else { return (plan, [], output) }
        let shown = try await runner.run(
            ["show", "-s", "--format=%H%x00%s"] + plan.commits, in: root, readOnly: true
        )
        var subjects: [String: String] = [:]
        for line in ToolsSupport.lines(shown.stdout) {
            let fields = line.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2 else { continue }
            subjects[String(fields[0])] = String(fields[1])
        }
        let commits = plan.commits.map { hash in
            // dry-run の出力は完全なハッシュ。件名が引けなかったものは空のまま見せる。
            SVNPendingCommit(hash: hash, subject: subjects[hash] ?? "")
        }
        return (plan, commits, output)
    }

    /// 操作を実行し、出力を届いた順に渡す。呼び出した Task をキャンセルすると止める。
    @discardableResult
    public func run(
        _ command: SVNCommand, root: String, onOutput: @escaping @Sendable (GitOutputLine) -> Void
    ) async throws -> GitCommandResult {
        try await runner.runStreaming(
            command.arguments, in: root, readOnly: !command.writesRepository, interactive: command.usesNetwork,
            onOutput: onOutput
        )
    }

    /// SVN から Clone する。作るフォルダの親フォルダで実行する。
    @discardableResult
    public func clone(
        _ options: SVNCloneOptions, onOutput: @escaping @Sendable (GitOutputLine) -> Void
    ) async throws -> GitCommandResult {
        let arguments = try SVNCloneOptions.arguments(options)
        return try await runner.runStreaming(
            arguments, in: options.parentDirectory, interactive: true, onOutput: onOutput
        )
    }
}
