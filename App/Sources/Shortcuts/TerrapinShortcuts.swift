import AppIntents
import Foundation
import TerrapinCore

// ショートカット App（App Intents）に出す操作（Issue #90、docs/SHORTCUTS.md）。
//
// コマンドラインの `terrapin` と同じ方針で、できるのは「状態を読む」と「画面を開く」だけ。
// Commit や Push を画面なしで実行するインテントは作らない。通信もしない（常駐との XPC だけ）。
//
// ここは App Intents の型を薄く並べるだけにして、中身は `ShortcutAgentBridge`（常駐とのやり取り）と
// TerrapinCore の `ShortcutActions`（用件・状態・文。Linux でテストする）に置く。
//
// 書き方の決まり（Xcode がビルドのときにコードから情報を取り出すので、公式の例の形から外れない）:
// - 題・説明・引数の名前は `LocalizedStringResource("英語の文", table: "AppIntents")` を、その場に直接書く
//   （関数や定数を経由すると取り出せない）。表は App/Resources/Localization/AppIntents.xcstrings（鍵は英語の文）。
// - 呼び出しのフレーズは App/Resources/Localization/AppShortcuts.xcstrings（鍵は下の `phrases` の文で、
//   `\(.applicationName)` は `${applicationName}` になる）。フレーズを変えたら、その表の鍵も合わせる。
// - どちらの表も `python3 Scripts/check-localization.py` が、このファイルの文と突き合わせる。

// MARK: - 開く画面

/// 「Terrapin の画面を開く」で選ぶ画面。生の値は TerrapinCore の `ShortcutWindow` と同じ（ショートカットに保存されるので変えない）。
enum TerrapinWindowOption: String, AppEnum {
    case commit
    case log
    case diff
    case changes
    case push
    case pull
    case fetch

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: LocalizedStringResource("Terrapin Window", table: "AppIntents"))
    }

    // 操作の名前は、どの言語でも英語のまま（Finder のメニュー・窓の題と同じ。docs/LOCALIZATION.md）。訳の表には入れない。
    static let caseDisplayRepresentations: [TerrapinWindowOption: DisplayRepresentation] = [
        .commit: DisplayRepresentation(title: "Commit"),
        .log: DisplayRepresentation(title: "Log"),
        .diff: DisplayRepresentation(title: "Diff"),
        .changes: DisplayRepresentation(title: "Check for Modifications"),
        .push: DisplayRepresentation(title: "Push"),
        .pull: DisplayRepresentation(title: "Pull"),
        .fetch: DisplayRepresentation(title: "Fetch")
    ]

    var window: ShortcutWindow {
        switch self {
        case .commit: return .commit
        case .log: return .log
        case .diff: return .diff
        case .changes: return .changes
        case .push: return .push
        case .pull: return .pull
        case .fetch: return .fetch
        }
    }
}

// MARK: - 状態

/// 「リポジトリの状態を得る」の結果。中身は `terrapin status --json` と同じ（docs/CLI.md）。
/// その場かぎりの値なので、後から探せる形（問い合わせ）は持たない（`TransientAppEntity`）。
struct RepositoryStatusEntity: TransientAppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("Repository Status", table: "AppIntents")
    )

    @Property(title: LocalizedStringResource("Summary", table: "AppIntents"))
    var summary: String

    @Property(title: LocalizedStringResource("Repository Folder", table: "AppIntents"))
    var repositoryRoot: String

    /// ブランチ上にいない（detached HEAD）ときは値なし。
    @Property(title: LocalizedStringResource("Branch", table: "AppIntents"))
    var branch: String?

    @Property(title: LocalizedStringResource("Number of Changes", table: "AppIntents"))
    var totalChanges: Int

    @Property(title: LocalizedStringResource("Modified", table: "AppIntents"))
    var modified: Int

    @Property(title: LocalizedStringResource("Added", table: "AppIntents"))
    var added: Int

    @Property(title: LocalizedStringResource("Untracked", table: "AppIntents"))
    var untracked: Int

    @Property(title: LocalizedStringResource("Conflicted", table: "AppIntents"))
    var conflicted: Int

    /// 上流が無いときは値なし。
    @Property(title: LocalizedStringResource("Commits Ahead", table: "AppIntents"))
    var ahead: Int?

    /// 上流が無いときは値なし。最後に取得（fetch）した時点の数。
    @Property(title: LocalizedStringResource("Commits Behind", table: "AppIntents"))
    var behind: Int?

    @Property(title: LocalizedStringResource("Has Changes to Commit", table: "AppIntents"))
    var hasChanges: Bool

    @Property(title: LocalizedStringResource("Has Conflicts", table: "AppIntents"))
    var hasConflicts: Bool

    /// 途中の操作（`merge`・`rebase` など、`terrapin status --json` の `ongoingOperation` と同じ名前）。無ければ値なし。
    @Property(title: LocalizedStringResource("Operation in Progress", table: "AppIntents"))
    var ongoingOperation: String?

    init() {
        summary = ""
        repositoryRoot = ""
        branch = nil
        totalChanges = 0
        modified = 0
        added = 0
        untracked = 0
        conflicted = 0
        ahead = nil
        behind = nil
        hasChanges = false
        hasConflicts = false
        ongoingOperation = nil
    }

    init(_ status: ShortcutStatus) {
        self.init()
        let report = status.report
        summary = status.summary
        repositoryRoot = report.repositoryRoot
        branch = report.branch
        totalChanges = report.changes.total
        modified = report.changes.modified
        added = report.changes.added
        untracked = report.changes.untracked
        conflicted = report.changes.conflicted
        ahead = report.upstream?.ahead
        behind = report.upstream?.behind
        hasChanges = report.hasChanges
        hasConflicts = report.hasConflicts
        ongoingOperation = report.ongoingOperation?.rawValue
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(summary)")
    }
}

// MARK: - インテント

/// フォルダ（またはファイル）を含むリポジトリの状態を返す。読むだけで、リポジトリは変えない。
struct GetRepositoryStatusIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Get Repository Status", table: "AppIntents")

    static let description = IntentDescription(
        LocalizedStringResource(
            "Gets the branch, the number of changes, and how far the branch is ahead of or behind its upstream, for a folder in a Git repository. It only reads the state Terrapin already knows and never changes the repository.",
            table: "AppIntents"
        )
    )

    static var parameterSummary: some ParameterSummary {
        Summary("Get the repository status of \(\.$target)", table: "AppIntents")
    }

    @Parameter(title: LocalizedStringResource("File or Folder", table: "AppIntents"))
    var target: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<RepositoryStatusEntity> {
        do {
            let path = try ShortcutIntentSupport.path(of: target)
            let status = try await ShortcutAgentBridge.status(forPath: path)
            return .result(value: RepositoryStatusEntity(status))
        } catch let error as ShortcutError {
            throw ShortcutIntentError(error: error)
        }
    }
}

/// Terrapin の画面（Commit・Log など）を開く。開いた画面のボタンは人が押す。
struct OpenTerrapinWindowIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Open Terrapin Window", table: "AppIntents")

    static let description = IntentDescription(
        LocalizedStringResource(
            "Opens a Terrapin window, such as Commit or Log, for a file or folder in a Git repository. You press the buttons in the window yourself; the shortcut never commits, pushes or changes the repository.",
            table: "AppIntents"
        )
    )

    static var parameterSummary: some ParameterSummary {
        Summary("Open the \(\.$window) window for \(\.$target)", table: "AppIntents")
    }

    @Parameter(title: LocalizedStringResource("Window", table: "AppIntents"))
    var window: TerrapinWindowOption

    @Parameter(title: LocalizedStringResource("File or Folder", table: "AppIntents"))
    var target: IntentFile

    func perform() async throws -> some IntentResult {
        do {
            let path = try ShortcutIntentSupport.path(of: target)
            try await ShortcutAgentBridge.open(window.window, path: path)
            return .result()
        } catch let error as ShortcutError {
            throw ShortcutIntentError(error: error)
        }
    }
}

// MARK: - 既定のショートカット

/// Spotlight とショートカット App に、設定なしで出すショートカット。数は少なくする。
/// 1 つ目は、アプリを前面に出さないもの（状態を読むだけ）にする。
struct TerrapinShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetRepositoryStatusIntent(),
            phrases: [
                "Get repository status with \(.applicationName)"
            ],
            shortTitle: LocalizedStringResource("Repository Status", table: "AppIntents"),
            systemImageName: "arrow.triangle.branch"
        )
        AppShortcut(
            intent: OpenTerrapinWindowIntent(),
            phrases: [
                "Open a \(.applicationName) window"
            ],
            shortTitle: LocalizedStringResource("Open Window", table: "AppIntents"),
            systemImageName: "macwindow"
        )
    }
}

// MARK: - 補助

enum ShortcutIntentSupport {
    /// ショートカットが渡したファイルの場所。場所を持たないもの（メモリ上のデータ）は断る。中身は読まない。
    static func path(of file: IntentFile) throws -> String {
        guard let url = file.fileURL, url.isFileURL else { throw ShortcutError.noFilePath }
        return url.path
    }
}

/// 失敗の理由を、ショートカット App が出せる形にする。文は TerrapinCore の `ShortcutError.message`（アプリの言語）。
struct ShortcutIntentError: Error, CustomLocalizedStringResourceConvertible {
    let error: ShortcutError

    var localizedStringResource: LocalizedStringResource {
        "\(error.message)"
    }
}
