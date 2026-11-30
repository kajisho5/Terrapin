import Foundation
import TerrapinIPC

/// ショートカット App（App Intents）から開ける画面。コマンドラインの `terrapin` が開ける範囲から、よく使うものだけを選んだ。
/// 生の値はショートカットに保存されるので、後から変えない（足すのはよい）。
public enum ShortcutWindow: String, CaseIterable, Sendable {
    case commit
    case log
    case diff
    /// 状態の一覧（Check for Modifications）。
    case changes
    case push
    case pull
    case fetch

    /// 常駐へ渡す操作。どれも画面を開くだけで、開いた画面のボタンは人が押す。
    public var action: MenuAction {
        switch self {
        case .commit: return .commit
        case .log: return .log
        case .diff: return .diff
        case .changes: return .status
        case .push: return .push
        case .pull: return .pull
        case .fetch: return .fetch
        }
    }
}

/// ショートカットの実行が失敗した理由。`message` はショートカット App に出す文（アプリの言語）。
public enum ShortcutError: Error, Equatable, Sendable {
    /// ショートカットが、ファイルの場所を持たないもの（メモリ上のデータなど）を渡した。
    case noFilePath
    case notInRepository(path: String)
    /// Diff に、リポジトリの最上位のフォルダを渡した（比べる項目が無い）。
    case needsItemInsideRepository
    /// 常駐につながらない、または時間内に答えが無い。
    case agentUnreachable
    /// 常駐は答えたが、このリポジトリの状態をまだ読めていない。
    case stateUnavailable
    /// 持ち主の違うフォルダで、git が状態の読み取りを断った（safe.directory）。
    case ownershipProblem

    public var message: String {
        switch self {
        case .noFilePath:
            return tr("ファイルかフォルダの場所を受け取れませんでした。Finder の項目か、フォルダを選ぶアクションの結果を渡してください。")
        case .notInRepository(let path):
            return tr("Git のリポジトリの中ではありません: \(path)")
        case .needsItemInsideRepository:
            return tr("Diff には、リポジトリの中のファイルかフォルダを渡してください（リポジトリの最上位のフォルダは使えません）。")
        case .agentUnreachable:
            return tr("Terrapin の常駐サービスにつながりませんでした。Terrapin を一度開いてから、もう一度試してください。")
        case .stateUnavailable:
            return tr("Terrapin がこのリポジトリの状態をまだ読めていません。Terrapin を一度開いてから、もう一度試してください。")
        case .ownershipProblem:
            return tr("このフォルダの持ち主が今の利用者と違うため、git が状態の読み取りを断りました（safe.directory）。")
        }
    }
}

/// 「リポジトリの状態を得る」が返す状態。中身はコマンドラインの `terrapin status --json` と同じ（`CLIStatusReport`）。
public struct ShortcutStatus: Equatable, Sendable {
    public let report: CLIStatusReport

    public init(report: CLIStatusReport) {
        self.report = report
    }

    /// リポジトリの最上位のフォルダの名前。
    public var repositoryName: String {
        (report.repositoryRoot as NSString).lastPathComponent
    }

    /// 人が読む要約（アプリの言語）。1 行に 1 項目で、ショートカットの「通知を表示」などにそのまま渡せる。
    /// 数で語の形が変わらない言い方にしてある（数が 2 つ以上並ぶため。docs/LOCALIZATION.md）。
    public var summary: String {
        var lines = [tr("リポジトリ: \(repositoryName)")]
        if let branch = report.branch {
            lines.append(tr("ブランチ: \(branch)"))
        } else {
            lines.append(tr("ブランチ: なし（detached HEAD）"))
        }
        if let upstream = report.upstream {
            if upstream.ahead == 0 && upstream.behind == 0 {
                lines.append(tr("上流との差: なし"))
            } else {
                lines.append(tr("上流との差: 未送信 \(upstream.ahead)、未取得 \(upstream.behind)"))
            }
        } else {
            lines.append(tr("上流: 未設定"))
        }
        if let operation = report.ongoingOperation {
            lines.append(tr("途中の操作: \(operation.title)"))
        }
        let changes = report.changes
        if changes.total == 0 {
            lines.append(tr("変更: なし"))
        } else {
            lines.append(tr(
                "変更: \(changes.total)（競合 \(changes.conflicted)、変更 \(changes.modified)、追加 \(changes.added)、未追跡 \(changes.untracked)）"
            ))
        }
        return lines.joined(separator: "\n")
    }
}

/// ショートカット App（App Intents）の操作の、Mac に頼らない部分（パスの扱い・用件の組み立て・状態の読み方）。
///
/// コマンドラインの `terrapin` と同じ方針で、できるのは「状態を読む」と「画面を開く」だけ。
/// Commit や Push を画面なしで実行する操作は作らない。値は常駐が答えたものだけを使い、ほかの道（git を直接呼ぶなど）で作らない。
public enum ShortcutActions {
    /// ショートカットから受け取ったパスを、アプリと同じ決まり（`PathKey.normalize`）で正規化する。
    public static func normalizedPath(_ path: String) -> String {
        CommandLineInterface.absolutePath(path, currentDirectory: "/")
    }

    /// 状態を聞くパス。リポジトリの外なら、常駐に聞く前に断る。
    public static func statusPath(
        for path: String, findRoot: (String) -> String? = { RepositoryLocator.findRoot(for: $0) }
    ) -> Result<String, ShortcutError> {
        let normalized = normalizedPath(path)
        guard findRoot(normalized) != nil else { return .failure(.notInRepository(path: normalized)) }
        return .success(normalized)
    }

    /// 常駐がこのリポジトリの状態をまだ読めていない（起動直後で git の準備中など）。少し待って聞き直す価値があるか。
    public static func shouldAskAgain(_ context: MenuContext) -> Bool {
        context.isInsideRepository && !context.hasOwnershipProblem && context.changes == nil
    }

    /// 常駐の答えから状態を作る。作り方はコマンドラインの `terrapin status` と同じ。
    public static func status(path: String, context: MenuContext) -> Result<ShortcutStatus, ShortcutError> {
        switch CLIStatusReport.make(path: path, context: context) {
        case .success(let report):
            return .success(ShortcutStatus(report: report))
        case .failure(let error):
            if error == CLIStatusReport.ownershipProblem { return .failure(.ownershipProblem) }
            if error.exitCode == .notInRepository { return .failure(.notInRepository(path: path)) }
            return .failure(.stateUnavailable)
        }
    }

    /// 画面を開く用件。パスの扱いはコマンドラインの `terrapin <操作名> <パス>` と同じ
    /// （渡したパスは Finder で選んだ項目と同じに扱い、フォルダならそのフォルダ、ファイルならそれが入っているフォルダを対象にする）。
    public static func openRequest(
        window: ShortcutWindow, path: String,
        isDirectory: (String) -> Bool = { path in
            var flag: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &flag) && flag.boolValue
        },
        findRoot: (String) -> String? = { RepositoryLocator.findRoot(for: $0) }
    ) -> Result<ActionRequest, ShortcutError> {
        let normalized = normalizedPath(path)
        let parsed = CommandLineInterface.parseAction(
            window.action, rawPaths: [normalized], currentDirectory: "/", isDirectory: isDirectory, findRoot: findRoot
        )
        switch parsed {
        case .success(.open(let request)):
            return .success(request)
        case .success:
            // parseAction は画面を開く用件しか返さない。
            preconditionFailure("parseAction returned a command that does not open a window")
        case .failure(let error):
            // パスは 1 つなので、使い方の誤りは「Diff に最上位のフォルダを渡した」だけ。残りはリポジトリの外。
            if error.exitCode == .usage { return .failure(.needsItemInsideRepository) }
            return .failure(.notInRepository(path: normalized))
        }
    }
}
