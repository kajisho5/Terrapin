import Foundation

/// パッチにするコミットの選び方。
public enum PatchRange: Equatable, Sendable {
    /// `from` の次から `to` までのコミット（`from..to`。`from` 自身は含まない）。
    case commits(from: String, to: String = "HEAD")
    /// 現在の HEAD から数えて直近の N 件（1 以上）。
    case latest(Int)
}

/// 適用できるかの確認の結果。
public struct PatchCheckResult: Equatable, Sendable {
    public let canApply: Bool
    /// 適用できないときの理由（git の標準エラー）。適用できるときは空。
    public let message: String

    public init(canApply: Bool, message: String) {
        self.canApply = canApply
        self.message = message
    }
}

/// `git am` が競合などで途中で止まった状態。
public struct MailboxStop: Equatable, Sendable {
    /// 止まったときの git の標準エラー（どのパッチで止まったか、次に何をするかの案内を含む）。
    public let message: String
    /// 止まったパッチの番号（1 始まり）。読めなければ nil。
    public let patchNumber: Int?
    /// 適用しようとしていたパッチの総数。読めなければ nil。
    public let patchCount: Int?

    public init(message: String, patchNumber: Int?, patchCount: Int?) {
        self.message = message
        self.patchNumber = patchNumber
        self.patchCount = patchCount
    }
}

/// `git am` の結果。競合で止まることは失敗ではなく、利用者が解決して続ける通常の流れなので例外にしない。
public enum MailboxResult: Equatable, Sendable {
    case completed
    /// 途中で止まっている。競合を直して `continueMailbox`、このパッチを飛ばすなら `skipMailbox`、やめるなら `abortMailbox`。
    case stopped(MailboxStop)
}

public struct PatchService: Sendable {
    private let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    // MARK: 作成

    /// コミットをパッチファイルにする（`git format-patch`）。
    /// - Parameter outputDirectory: 出力先のフォルダ（無ければ git が作る）。絶対パスで渡す。
    /// - Returns: 作ったファイルのパス（`outputDirectory` の下。作った順）。
    public func createPatches(root: String, range: PatchRange, outputDirectory: String) async throws -> [String] {
        guard !outputDirectory.isEmpty else { throw ToolsInputError(tr("出力先のフォルダが空です")) }
        var arguments = ["format-patch", "-o", outputDirectory]
        switch range {
        case let .commits(from, to):
            let start = try ToolsSupport.requireRevision(from, label: tr("開始のコミット"))
            let end = try ToolsSupport.requireRevision(to, label: tr("終了のコミット"))
            arguments.append("\(start)..\(end)")
        case let .latest(count):
            guard count >= 1 else { throw ToolsInputError(tr("件数は 1 以上にしてください")) }
            arguments += ["-\(count)", "HEAD"]
        }
        let result = try await runner.run(arguments, in: root, readOnly: true)
        return ToolsSupport.lines(result.stdout)
    }

    // MARK: 1 つのパッチ

    /// パッチが今の作業ツリーに適用できるかを、何も変えずに確かめる（`git apply --check`）。
    /// 適用できないことは例外ではなく結果で返す。git を起動できないなどの失敗は例外。
    public func check(root: String, patchFile: String, threeWay: Bool = false) async throws -> PatchCheckResult {
        var arguments = ["apply", "--check"]
        if threeWay { arguments.append("--3way") }
        arguments += ["--", patchFile]
        do {
            try await runner.run(arguments, in: root, readOnly: true)
            return PatchCheckResult(canApply: true, message: "")
        } catch let error as GitError where error.kind != .launchFailed {
            return PatchCheckResult(canApply: false, message: error.stderr)
        }
    }

    /// パッチを作業ツリーに適用する（`git apply`。コミットはしない）。失敗したら `GitError`。
    /// - Parameter threeWay: 3-way マージで適用する（`--3way`）。競合したときは競合の印を作業ツリーに残して失敗になる。
    public func apply(root: String, patchFile: String, threeWay: Bool = false) async throws {
        var arguments = ["apply"]
        if threeWay { arguments.append("--3way") }
        arguments += ["--", patchFile]
        try await runner.run(arguments, in: root)
    }

    // MARK: 連番パッチ（git am）

    /// `git format-patch` で作ったパッチ群を、コミットとして順に取り込む（`git am`）。
    /// 競合で止まったときは `.stopped` を返す。
    public func applyMailbox(root: String, patchFiles: [String], threeWay: Bool = false) async throws -> MailboxResult {
        guard !patchFiles.isEmpty else { throw ToolsInputError(tr("パッチのファイルが指定されていません")) }
        var arguments = ["am"]
        if threeWay { arguments.append("--3way") }
        arguments.append("--")
        arguments += patchFiles
        return try await runMailbox(arguments, root: root)
    }

    /// 競合を直して（索引に追加して）から、止まったパッチの取り込みを続ける。
    public func continueMailbox(root: String) async throws -> MailboxResult {
        try await runMailbox(["am", "--continue"], root: root)
    }

    /// 止まったパッチを飛ばして、残りを続ける。
    public func skipMailbox(root: String) async throws -> MailboxResult {
        try await runMailbox(["am", "--skip"], root: root)
    }

    /// 取り込みをやめて、始める前の状態に戻す。
    public func abortMailbox(root: String) async throws {
        try await runner.run(["am", "--abort"], in: root)
    }

    private func runMailbox(_ arguments: [String], root: String) async throws -> MailboxResult {
        do {
            try await runner.run(arguments, in: root)
            return .completed
        } catch let error as GitError where error.kind != .launchFailed {
            // 失敗のうち「途中で止まっている」ものだけを結果にする。止まった印（`rebase-apply/applying`）が無ければ
            // 本当の失敗（ファイルが無い、リポジトリでない等）なのでそのまま投げ直す。
            guard let stop = try await currentStop(root: root, message: error.stderr) else { throw error }
            return .stopped(stop)
        }
    }

    /// `git am` が止まっていればその情報を返す。git のメッセージではなく、`.git/rebase-apply` の中身で判定する。
    private func currentStop(root: String, message: String) async throws -> MailboxStop? {
        let located = try await runner.run(["rev-parse", "--git-path", "rebase-apply"], in: root, readOnly: true)
        let path = ToolsSupport.trimmed(located.stdout)
        guard !path.isEmpty else { return nil }
        let directory = path.hasPrefix("/") ? path : (root as NSString).appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: (directory as NSString).appendingPathComponent("applying")) else {
            return nil
        }
        func number(_ name: String) -> Int? {
            let file = (directory as NSString).appendingPathComponent(name)
            return (try? String(contentsOfFile: file, encoding: .utf8)).flatMap {
                Int($0.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        // `next` は次に取り込む番号。止まっているときは止まったパッチの番号と同じ。
        return MailboxStop(message: message, patchNumber: number("next"), patchCount: number("last"))
    }

    // MARK: プルリクエストの依頼文

    /// プルリクエストの依頼文を作る（`git request-pull`）。
    /// - Parameters:
    ///   - start: 変更の起点（すでに公開されているコミット・タグ）。
    ///   - url: 変更を取り込む先が読むリポジトリの URL またはパス。`end` がそこに公開済みでないと git が失敗する。
    ///   - end: 変更の終点。
    public func requestPull(root: String, start: String, url: String, end: String = "HEAD") async throws -> String {
        let startRevision = try ToolsSupport.requireRevision(start, label: tr("起点"))
        let location = try ToolsSupport.requireRevision(url, label: "URL")
        let endRevision = try ToolsSupport.requireRevision(end, label: tr("終点"))
        let result = try await runner.run(["request-pull", startRevision, location, endRevision], in: root, readOnly: true)
        return String(decoding: result.stdout, as: UTF8.self)
    }
}
