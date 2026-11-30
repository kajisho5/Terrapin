import Foundation

extension ClientHookKind {
    /// 操作の前に実行する種類か（start-commit・pre-*）。後に実行するものは false。
    public var runsBeforeOperation: Bool {
        switch self {
        case .startCommit, .preCommit, .prePush, .preRebase: return true
        case .postCommit, .postPush: return false
        }
    }
}

/// フックを実行した結果のうち、画面に見せる分。
public struct ClientHookReport: Equatable, Sendable {
    public let kind: ClientHookKind
    public let result: ClientHookRunResult

    public init(kind: ClientHookKind, result: ClientHookRunResult) {
        self.kind = kind
        self.result = result
    }

    /// 1 件も実行しなかった（当てはまるフックが無い）。
    public var isEmpty: Bool { result.outcomes.isEmpty }

    /// 失敗したフックがあるか（「止める」設定でないものも含む）。
    public var hasFailure: Bool { result.outcomes.contains(where: \.failed) }

    /// 出力欄に出す行。フックごとに見出しの行と、標準出力・標準エラーの行を並べる。
    public var outputLines: [String] {
        result.outcomes.flatMap { outcome -> [String] in
            var lines = ["[\(kind.rawValue)] \(ClientHookGate.name(of: outcome.hook)): \(ClientHookGate.describe(outcome.result))"]
            lines += ClientHookGate.lines(of: outcome.stdout)
            lines += ClientHookGate.lines(of: outcome.stderr)
            return lines
        }
    }

    /// 失敗したフックの説明（Commit 画面のように出力欄が無い画面向け）。失敗が無ければ nil。
    public var failureSummary: String? {
        let failed = result.outcomes.filter(\.failed)
        guard !failed.isEmpty else { return nil }
        return failed.map { ClientHookGate.failureText(kind: kind, outcome: $0) }.joined(separator: "\n\n")
    }
}

public enum ClientHookGateError: Error, Equatable, Sendable {
    /// 登録ファイル（hooks.json）を読めない。登録の内容が分からないので、操作は止める。
    case storeUnreadable(kind: ClientHookKind, path: String, detail: String)
    /// フックに渡す一時ファイルを作れない。
    case temporaryFilesFailed(kind: ClientHookKind, reason: String)
    /// 「失敗したら操作を止める」フックが失敗した。`report` には止めるまでに実行した分が入る。
    case aborted(ClientHookReport)

    public var message: String {
        switch self {
        case .storeUnreadable(let kind, let path, let detail):
            return tr("フックの登録（\(path)）を読めないため、\(Self.consequence(kind)): \(detail)")
        case .temporaryFilesFailed(let kind, let reason):
            return tr("フック（\(kind.rawValue)）に渡す一時ファイルを作れないため、\(Self.consequence(kind)): \(reason)")
        case .aborted(let report):
            guard let outcome = report.result.abortingOutcome else { return tr("フックが失敗しました。") }
            let lead = report.kind.runsBeforeOperation
                ? tr("フックが失敗したため、操作を実行しませんでした。")
                : tr("操作は済んでいますが、そのあとのフックが失敗しました。")
            return lead + "\n" + ClientHookGate.failureText(kind: report.kind, outcome: outcome)
        }
    }

    private static func consequence(_ kind: ClientHookKind) -> String {
        kind.runsBeforeOperation ? tr("操作を止めました") : tr("操作は済んでいますが、そのあとのフック（\(kind.rawValue)）を実行できませんでした")
    }
}

/// 操作の前後にクライアント側フックを実行する調整役。
///
/// 呼ぶたびに登録ファイルを読み直す（設定画面での変更をすぐ反映するため）。
/// ファイルが無ければ「登録なし」として何もせずに返す。
public struct ClientHookGate: Sendable {
    /// 設定画面と同じ保存先（`~/Library/Application Support/Terrapin/hooks.json`）。
    public static var defaultStorePath: String {
        NSHomeDirectory() + "/Library/Application Support/Terrapin/hooks.json"
    }

    /// 出力の末尾として見せる行数。
    public static let tailLineCount = 20

    public let storePath: String
    public let runner: ClientHookRunner

    /// - Parameter environment: フックに渡す環境変数。git と同じもの（ログインシェルから引き継いだ PATH など）を渡す。
    public init(storePath: String = ClientHookGate.defaultStorePath, environment: [String: String]) {
        self.storePath = storePath
        self.runner = ClientHookRunner(environment: environment)
    }

    /// 種類とリポジトリに当てはまる有効なフックを登録順に実行する。
    ///
    /// フックには、登録された引数の後ろに「対象ファイル一覧のファイル」「メッセージのファイル（無ければ空文字）」
    /// 「作業フォルダ」が付き、作業フォルダ（`repositoryRoot`）で動く（`ClientHookRunner.run` の決まりどおり）。
    ///
    /// - Returns: 実行した結果。当てはまるフックが無ければ空の結果。
    /// - Throws: `ClientHookGateError`。登録ファイルを読めない、一時ファイルを作れない、
    ///   または「失敗したら操作を止める」フックが失敗したとき。
    public func run(
        _ kind: ClientHookKind, repositoryRoot: String, files: [String] = [], message: String? = nil
    ) async throws -> ClientHookReport {
        let hooks: [ClientHook]
        do {
            hooks = try ClientHookStore.load(from: storePath)
        } catch {
            throw ClientHookGateError.storeUnreadable(kind: kind, path: storePath, detail: Self.describeStoreError(error))
        }
        let result: ClientHookRunResult
        do {
            result = try await runner.run(
                kind: kind, repositoryPath: repositoryRoot, hooks: hooks,
                files: files, message: message, workingDirectory: repositoryRoot
            )
        } catch ClientHookError.temporaryFilesFailed(let reason) {
            throw ClientHookGateError.temporaryFilesFailed(kind: kind, reason: reason)
        }
        let report = ClientHookReport(kind: kind, result: result)
        if result.shouldAbortOperation { throw ClientHookGateError.aborted(report) }
        return report
    }

    // MARK: - 表示用

    static func name(of hook: ClientHook) -> String {
        (hook.executable as NSString).lastPathComponent
    }

    static func describe(_ result: ClientHookOutcome.Result) -> String {
        switch result {
        case .finished(let code): return tr("終了コード \(code)")
        case .launched: return tr("起動しました（終わるのを待ちません）")
        case .launchFailed(let reason): return tr("起動できませんでした（\(reason)）")
        }
    }

    static func lines(of text: String) -> [String] {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    /// 標準出力と標準エラーを合わせた末尾の行。
    static func tail(of outcome: ClientHookOutcome) -> [String] {
        Array((lines(of: outcome.stdout) + lines(of: outcome.stderr)).suffix(tailLineCount))
    }

    static func failureText(kind: ClientHookKind, outcome: ClientHookOutcome) -> String {
        var text = tr("フック「\(name(of: outcome.hook))」（\(kind.rawValue)）: \(describe(outcome.result))")
        let tail = tail(of: outcome)
        if !tail.isEmpty { text += "\n" + tail.joined(separator: "\n") }
        return text
    }

    static func describeStoreError(_ error: Error) -> String {
        guard let hookError = error as? ClientHookError else { return String(describing: error) }
        switch hookError {
        case .invalidFormat(let detail): return tr("ファイルの形式が正しくありません（\(detail)）")
        case .unsupportedVersion(let version): return tr("対応していない形式のバージョンです（バージョン \(version)）")
        case .fileUnreadable(_, let reason): return reason
        case .fileUnwritable(_, let reason): return reason
        case .temporaryFilesFailed(let reason): return reason
        }
    }
}
