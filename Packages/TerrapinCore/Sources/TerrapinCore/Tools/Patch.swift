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

/// クリップボードから受け取ったパッチの文字（チャットやメールからコピーした差分）を、git に渡せるファイルにする。
///
/// 確かめた事実（git 2.43.0）:
/// - 最後の行に改行が無いと `git apply` は「corrupt patch」で断る（コピーで最後の改行が落ちやすい）。
/// - 前後の説明の文や ``` の囲みは、`git apply` が読み飛ばす。
/// - 全部の行が CRLF になったパッチは、見出しは読めても中身が合わずに断られる。
/// - 空の行になった文脈の行（行頭の空白 1 つが落ちたもの）は、そのまま当てられる。
public enum ClipboardPatch {
    /// 書き出すファイルの名前（画面の一覧にも出る）。
    public static let fileName = "clipboard.patch"

    /// パッチらしい中身か（`diff --git` の見出し、または `---`・`+++`・`@@` の組）。
    /// 当てられるかどうかは、このあと `git apply --check` が確かめる。
    public static func looksLikePatch(_ text: String) -> Bool {
        var hasOld = false, hasNew = false, hasHunk = false
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("diff --git ") { return true }
            if line.hasPrefix("--- ") { hasOld = true }
            if line.hasPrefix("+++ ") { hasNew = true }
            if line.hasPrefix("@@ -") { hasHunk = true }
        }
        return hasOld && hasNew && hasHunk
    }

    /// git に渡す形に整える。パッチらしくなければ nil。
    ///
    /// 変えるのは 3 つだけ: 先頭の BOM を除く。見出しの行（`diff --git`・`---`・`+++`・`@@`）がどれも CRLF で終わっていれば、
    /// 運ぶ途中で改行が変わったものとして全部の行を LF に戻す（見出しが LF のパッチは、CRLF のファイルの差分かもしれないので触らない）。
    /// 最後に改行が無ければ足す。
    public static func normalized(_ text: String) -> String? {
        var result = text
        if result.hasPrefix("\u{FEFF}") { result.removeFirst() }
        guard looksLikePatch(result) else { return nil }
        // Swift は CRLF を 1 文字として扱うので、行の区切りは文字の並びではなく符号の並び（unicodeScalars）で見る。
        let lines = result.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
        let headers = lines.filter { line in
            let text = String(String.UnicodeScalarView(line))
            return ["diff --git ", "--- ", "+++ ", "@@ -"].contains { text.hasPrefix($0) }
        }
        if !headers.isEmpty, headers.allSatisfy({ $0.last == "\r" }) {
            result = result.replacingOccurrences(of: "\r\n", with: "\n")
        }
        if result.unicodeScalars.last != "\n" { result += "\n" }
        return result
    }

    /// 整えたパッチを、新しい一時フォルダのファイルに書く。
    /// - Parameter parentDirectory: 一時フォルダを作る場所。nil ならシステムの一時フォルダ。
    /// - Returns: 書いたファイルのパス。使い終わったら `remove(file:)` で片付ける。
    /// - Throws: パッチらしくなければ `ToolsInputError`。
    public static func write(_ text: String, parentDirectory: String? = nil) throws -> String {
        guard let patch = normalized(text) else {
            throw ToolsInputError(tr("クリップボードの中身は、パッチ（差分）として読めません。差分の文字をコピーしてから、もう一度押してください。"))
        }
        let parent = parentDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let directory = parent.appendingPathComponent("terrapin-clipboard-patch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(fileName)
        try Data(patch.utf8).write(to: file)
        return file.path
    }

    /// `write` が作ったファイルを、一時フォルダごと消す。`write` が作ったものでなければ何もしない。
    public static func remove(file: String) throws {
        let directory = (file as NSString).deletingLastPathComponent
        guard (file as NSString).lastPathComponent == fileName,
              (directory as NSString).lastPathComponent.hasPrefix("terrapin-clipboard-patch-"),
              FileManager.default.fileExists(atPath: directory)
        else { return }
        try FileManager.default.removeItem(atPath: directory)
    }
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
