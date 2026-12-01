import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// 設定画面「フック」タブの「git が動かすフック」の状態（Issue #88）。リポジトリを 1 つ選んで、git 自身が動かすフックを並べる。
/// 見るだけで、フックのファイルを書き換えない・実行しない。読み取りは `git rev-parse`・`git config`・`git version` と
/// フォルダの読み取りだけ（`GitHooksService`）。画面に関わる変更はメインスレッドで行う。
@Observable
final class GitHooksSectionModel {
    /// 選べるリポジトリ（「高速化」タブと同じ、監視中のリポジトリ）。
    private(set) var repositories: [String] = []
    private(set) var selectedRoot: String?
    /// 選んだリポジトリの一覧（読めたとき）。
    private(set) var inventory: GitHooksInventory?
    /// 読めなかった理由。
    private(set) var errorText: String?
    private(set) var isLoading = false

    private let store: WatchedFolderStore
    private let repositoryStore: RepositoryStore
    private let queue: RepositoryQueue
    private var cachedEnvironment: [String: String]?
    private var loadGeneration = 0

    init(store: WatchedFolderStore, repositories: RepositoryStore, queue: RepositoryQueue) {
        self.store = store
        self.repositoryStore = repositories
        self.queue = queue
    }

    /// 選択肢に出す名前。フォルダの名前が重なるときはパスで見分ける。
    func title(for root: String) -> String {
        let name = (root as NSString).lastPathComponent
        let sameName = repositories.filter { ($0 as NSString).lastPathComponent == name }
        return sameName.count > 1 ? (root as NSString).abbreviatingWithTildeInPath : name
    }

    /// リポジトリの一覧を作り直し、選んでいるリポジトリ（なければ先頭）の一覧を読む。
    @MainActor
    func reload() async {
        let known = await repositoryStore.knownRoots()
        let candidates = FSMonitorCandidates.collect(watchedFolders: store.folders, known: known)
        repositories = candidates.repositories
        let unreadable = candidates.unreadableFolders.sorted { $0.key < $1.key }
            .map { tr("監視フォルダ「\($0.key)」の中を読めませんでした: \($0.value)") }
        guard let root = selectedRoot.flatMap({ repositories.contains($0) ? $0 : nil }) ?? repositories.first else {
            loadGeneration += 1
            selectedRoot = nil
            inventory = nil
            isLoading = false
            errorText = unreadable.isEmpty ? nil : unreadable.joined(separator: "\n")
            return
        }
        await load(root: root, notices: unreadable)
    }

    /// リポジトリを選び直して、その一覧を読む。
    @MainActor
    func select(_ root: String) async {
        guard root != selectedRoot, repositories.contains(root) else { return }
        await load(root: root, notices: [])
    }

    @MainActor
    private func load(root: String, notices: [String]) async {
        loadGeneration += 1
        let generation = loadGeneration
        if selectedRoot != root { inventory = nil }
        selectedRoot = root
        isLoading = true
        defer { if generation == loadGeneration { isLoading = false } }

        guard let service = await makeService() else {
            guard generation == loadGeneration else { return }
            inventory = nil
            errorText = ([tr("git が見つからないため、フックの一覧を読めません。")] + notices).joined(separator: "\n")
            return
        }
        do {
            let loaded = try await queue.read(root: root) { try await service.inventory(root: root) }
            guard generation == loadGeneration else { return }
            inventory = loaded
            errorText = notices.isEmpty ? nil : notices.joined(separator: "\n")
        } catch {
            guard generation == loadGeneration else { return }
            Log.host.error("git hooks inventory failed: \(String(describing: error), privacy: .public)")
            inventory = nil
            errorText = ([tr("フックの一覧を読めませんでした: \(Self.describe(error))")] + notices).joined(separator: "\n")
        }
    }

    /// フックの置き場所を Finder で見せる。
    func revealInFinder() {
        guard let inventory, inventory.directoryExists else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: inventory.directory, isDirectory: true)])
    }

    /// git の場所と実行環境を決めて、読み取りの道具を作る。git が見つからなければ nil。
    @MainActor
    private func makeService() async -> GitHooksService? {
        let userPath = Preferences.gitPath
        let gitPath = await Task.detached(priority: .utility) { GitBinaryLocator().locate(userPath: userPath) }.value
        guard let gitPath else { return nil }
        let environment: [String: String]
        if let cachedEnvironment {
            environment = cachedEnvironment
        } else {
            // 常駐サービスから起動されたときは PATH が最小限なので、ログインシェルの PATH を引き継ぐ（初回だけ調べる）。
            let captured = await LoginEnvironment.capture()
            environment = LoginEnvironment.merge(current: ProcessInfo.processInfo.environment, captured: captured)
            cachedEnvironment = environment
        }
        return GitHooksService(runner: GitRunner(gitPath: gitPath, environment: environment))
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? GitHooksError { return error.description }
        // フォルダを読めなかったとき（権限がない、など）は、システムの説明をそのまま出す。
        if error is CocoaError { return error.localizedDescription }
        return GitSettingsModel.describe(error)
    }
}

/// 「フック」タブの中の「git が動かすフック」: リポジトリを選ぶ行、置き場所、フックの行、見本の数、説明。
struct GitHooksSections: View {
    let model: GitHooksSectionModel

    var body: some View {
        Section("git が動かすフック") {
            if model.repositories.isEmpty {
                Text(model.isLoading ? tr("確認中…") : tr("まだありません。「フォルダ」タブで監視するフォルダを追加すると、その中のリポジトリが出ます。"))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-githook-empty")
            } else {
                Picker("リポジトリ", selection: Binding(
                    get: { model.selectedRoot ?? "" },
                    set: { root in Task { await model.select(root) } }
                )) {
                    ForEach(model.repositories, id: \.self) { root in
                        Text(model.title(for: root)).tag(root)
                    }
                }
                .accessibilityIdentifier("settings-githook-repository")
                .help(model.selectedRoot ?? "")
                if let inventory = model.inventory, let root = model.selectedRoot {
                    inventoryRows(inventory, root: root)
                } else if model.isLoading {
                    Text("確認中…")
                        .foregroundStyle(.secondary)
                }
            }
            if let error = model.errorText {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings-githook-error")
            }
        }
        Section {
            Text("git 自身が動かすフックの一覧です。ここでは見るだけで、Terrapin はこれらのファイルを書き換えません。pre-commit と commit-msg は、Commit の画面の「フックを飛ばす（--no-verify）」で飛ばせます。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings-githook-description")
        }
    }

    @ViewBuilder
    private func inventoryRows(_ inventory: GitHooksInventory, root: String) -> some View {
        LabeledContent("場所") {
            HStack(spacing: 8) {
                Text(Self.abbreviated(inventory.locationText(root: root)))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(inventory.directory)
                    .accessibilityIdentifier("settings-githook-location")
                Button("Finder で表示") { model.revealInFinder() }
                    .disabled(!inventory.directoryExists)
                    .accessibilityIdentifier("settings-githook-reveal")
            }
        }
        if let scope = inventory.hooksPathScope {
            Text(tr("core.hooksPath（設定の範囲: \(Self.scopeName(scope))）の指す先です。.git/hooks のフックは使われません。"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings-githook-hookspath")
        }
        ForEach(inventory.entries) { entry in
            GitHookRow(entry: entry)
        }
        if inventory.sampleCount > 0 {
            HStack(spacing: 10) {
                GitHookStateDot(color: .gray)
                Text(tr("見本のファイル（.sample）が \(count: inventory.sampleCount) 個あります。見本は実行されません。"))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-githook-samples")
            }
        }
        if !inventory.directoryExists {
            Text("フックの置き場所のフォルダがありません。")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings-githook-empty")
        } else if inventory.entries.isEmpty, inventory.sampleCount == 0 {
            Text("このリポジトリには、git が動かすフックはありません。")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings-githook-empty")
        }
    }

    /// ホームの中の絶対パスは `~` で短くする。相対パスはそのまま。
    private static func abbreviated(_ path: String) -> String {
        path.hasPrefix("/") ? (path as NSString).abbreviatingWithTildeInPath : path
    }

    /// git の設定の範囲（local・global など）の、画面での呼び方。
    static func scopeName(_ scope: String) -> String {
        switch scope {
        case "local": return tr("リポジトリ")
        case "worktree": return tr("ワークツリー")
        case "global": return tr("利用者")
        case "system": return tr("システム")
        case "command": return tr("コマンドの指定")
        default: return scope
        }
    }
}

/// 状態を表す丸。色だけに頼らないよう、横に必ず文を書く。
private struct GitHookStateDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

/// フック 1 つの行: 丸、名前、状態の文、いつ動くか。
private struct GitHookRow: View {
    let entry: GitHookEntry

    var body: some View {
        HStack(spacing: 10) {
            GitHookStateDot(color: dotColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.event)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(stateText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-githook-state-\(entry.id)")
            }
            Spacer(minLength: 8)
            if let timing = GitHookCatalog.timing(for: entry.event) {
                Text(timing)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .help(entry.path ?? "")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings-githook-row-\(entry.id)")
    }

    private var dotColor: Color {
        switch entry.state {
        case .runs: return .green
        case .notExecutable: return .orange
        case .disabledByConfig, .serverSide, .unknownName: return .gray
        }
    }

    private var stateText: String {
        let state: String
        switch entry.state {
        case .runs: state = tr("実行されます")
        case .notExecutable: state = tr("実行権がないので、git は無視します")
        case .disabledByConfig: state = tr("git の設定で止められています")
        case .serverSide: state = tr("Push を受け取る側で動くフックです。手元の操作では動きません")
        case .unknownName: state = tr("git の知らない名前なので、動きません")
        }
        guard case .config(let scope, let friendlyName) = entry.source else { return state }
        return tr("\(state)　設定（\(GitHooksSections.scopeName(scope))）: \(friendlyName)")
    }
}
