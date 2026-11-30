import AppKit
import Observation
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// サブモジュール画面の状態。
@Observable
final class SubmoduleWindowModel {
    struct Row: Identifiable, Equatable {
        let id: String              // 親リポジトリの最上位からの相対パス
        let submodule: Submodule
    }

    enum RemoveResult {
        case removed
        case failed(String)
    }

    private(set) var rows: [Row] = []
    private(set) var isLoading = true
    private(set) var isWorking = false
    /// 実行中の操作の説明（「Update を実行中」など）。
    private(set) var runningText: String?
    private(set) var errorText: String?
    private(set) var hint: String?
    var selection: String?

    // 更新のオプション
    var updateInitialize = true
    var updateRecursive = false
    var updateRemote = false

    // 追加の入力
    var isAdding = false
    var addURL = ""
    var addPath = ""
    var addBranch = ""

    let root: String
    private let service: SubmoduleService
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.service = SubmoduleService(runner: runner, root: root)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var selectedRow: Row? {
        guard let selection else { return nil }
        return rows.first { $0.id == selection }
    }

    var canAdd: Bool {
        !isWorking && !addURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !addPath.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        errorText = nil
        hint = nil
        await reload()
    }

    @MainActor
    private func reload() async {
        isLoading = true
        do {
            let list = try await service.list()
            rows = list.map { Row(id: $0.path, submodule: $0) }
            if let selection, !rows.contains(where: { $0.id == selection }) { self.selection = nil }
        } catch {
            errorText = StructureText.describe(error)
        }
        isLoading = false
    }

    // MARK: - 操作

    /// URL の最後の部分から、置き場所の候補を作る（`https://example.invalid/vendor/sample-lib.git` → `sample-lib`）。
    func suggestPathIfEmpty() {
        guard addPath.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var last = addURL.trimmingCharacters(in: .whitespaces)
        while last.hasSuffix("/") { last.removeLast() }
        if let slash = last.lastIndex(where: { $0 == "/" || $0 == ":" }) {
            last = String(last[last.index(after: slash)...])
        }
        if last.hasSuffix(".git") { last = String(last.dropLast(4)) }
        addPath = last
    }

    @MainActor
    func add() async {
        guard canAdd else { return }
        let url = addURL.trimmingCharacters(in: .whitespaces)
        let path = addPath.trimmingCharacters(in: .whitespaces)
        let branchText = addBranch.trimmingCharacters(in: .whitespaces)
        let branch: String? = branchText.isEmpty ? nil : branchText
        let service = self.service
        let ok = await perform(running: tr("Submodule を追加中")) {
            try await service.add(url: url, path: path, branch: branch)
        }
        if ok {
            isAdding = false
            addURL = ""
            addPath = ""
            addBranch = ""
            hint = tr("「\(path)」を追加しました。.gitmodules と索引に反映されています。Commit 画面でコミットしてください。")
        }
    }

    /// - Parameter paths: 空なら全部。
    @MainActor
    func update(paths: [String]) async {
        let service = self.service
        let initialize = updateInitialize
        let recursive = updateRecursive
        let remote = updateRemote
        let ok = await perform(running: tr("Update を実行中（時間がかかることがあります）")) {
            try await service.update(paths: paths, initialize: initialize, recursive: recursive, remote: remote)
        }
        if ok && remote {
            hint = tr("リモートの最新に切り替えました。親リポジトリで記録を進めるには、Commit 画面でコミットしてください。")
        }
    }

    /// - Parameter paths: 空なら全部。
    @MainActor
    func sync(paths: [String]) async {
        let service = self.service
        let recursive = updateRecursive
        _ = await perform(running: tr("Sync を実行中")) {
            try await service.sync(paths: paths, recursive: recursive)
        }
    }

    @MainActor
    func remove(path: String, force: Bool, removeModulesDirectory: Bool) async -> RemoveResult {
        isWorking = true
        runningText = tr("Submodule を削除中")
        errorText = nil
        hint = nil
        let service = self.service
        var result = RemoveResult.removed
        do {
            try await queue.write(root: root) {
                try await service.remove(path: path, force: force, removeModulesDirectory: removeModulesDirectory)
            }
            hint = tr("「\(path)」を取り除きました。Commit 画面でコミットしてください。")
        } catch {
            result = .failed(StructureText.describe(error))
        }
        isWorking = false
        runningText = nil
        await reload()
        return result
    }

    /// 削除に失敗したことを画面に出す（強制しなかったとき）。
    func showFailure(_ text: String) {
        errorText = text
    }

    /// 書き込みを順番待ちに通して実行し、終わったら一覧を読み直す。
    /// - Returns: 成功したら true。失敗の内容は `errorText` に入れる。
    @MainActor
    private func perform(running: String, _ operation: @escaping @Sendable () async throws -> Void) async -> Bool {
        isWorking = true
        runningText = running
        errorText = nil
        hint = nil
        var succeeded = true
        do {
            try await queue.write(root: root) { try await operation() }
        } catch {
            errorText = StructureText.describe(error)
            succeeded = false
        }
        isWorking = false
        runningText = nil
        await reload()
        return succeeded
    }
}

struct SubmoduleWindowView: View {
    @Bindable var model: SubmoduleWindowModel

    var body: some View {
        VStack(spacing: 0) {
            SubmoduleTopBar(model: model)
            Divider()
            SubmoduleOptionsBar(model: model)
            Divider()
            if model.isAdding {
                SubmoduleAddForm(model: model)
                Divider()
            }
            SubmoduleList(model: model)
            StructureMessageBar(errorText: model.errorText, hint: model.hint)
        }
        .task { await model.load() }
    }
}

private struct SubmoduleTopBar: View {
    @Bindable var model: SubmoduleWindowModel

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Submodules — \(model.repositoryName)")
                    .font(.system(size: 14, weight: .semibold))
                Text("このリポジトリに組み込まれている、別のリポジトリの一覧です。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let running = model.runningText {
                StructureRunningLabel(text: running)
            } else if model.isLoading {
                ProgressView().controlSize(.small)
            }
            Button {
                model.isAdding.toggle()
            } label: {
                Label("追加...", systemImage: "plus")
            }
            .disabled(model.isWorking)
            .accessibilityIdentifier("submodule-add-toggle")
            Button {
                Task { await model.load() }
            } label: {
                Label("再読み込み", systemImage: "arrow.clockwise")
            }
            .disabled(model.isWorking)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct SubmoduleOptionsBar: View {
    @Bindable var model: SubmoduleWindowModel

    var body: some View {
        HStack(spacing: 14) {
            Toggle("未初期化なら初期化（--init）", isOn: $model.updateInitialize)
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("submodule-option-init")
            Toggle("入れ子も（--recursive）", isOn: $model.updateRecursive)
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("submodule-option-recursive")
            Toggle("リモートの最新へ（--remote）", isOn: $model.updateRemote)
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("submodule-option-remote")
            Spacer(minLength: 8)
            Button("選んだものを Update") {
                guard let row = model.selectedRow else { return }
                Task { await model.update(paths: [row.id]) }
            }
            .disabled(model.isWorking || model.selectedRow == nil)
            .accessibilityIdentifier("submodule-update-selected")
            Button("すべて Update") {
                Task { await model.update(paths: []) }
            }
            .disabled(model.isWorking || model.rows.isEmpty)
            .accessibilityIdentifier("submodule-update-all")
            Button("すべて Sync") {
                Task { await model.sync(paths: []) }
            }
            .disabled(model.isWorking || model.rows.isEmpty)
            .accessibilityIdentifier("submodule-sync-all")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.panel)
    }
}

private struct SubmoduleAddForm: View {
    @Bindable var model: SubmoduleWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                RefFieldLabel(text: "URL")
                TextField("https://example.invalid/vendor/sample-lib.git", text: $model.addURL)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .accessibilityIdentifier("submodule-url")
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    RefFieldLabel(text: tr("置き場所（リポジトリの中の相対パス）"))
                    TextField("vendor/sample-lib", text: $model.addPath)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                        .accessibilityIdentifier("submodule-path")
                }
                VStack(alignment: .leading, spacing: 4) {
                    RefFieldLabel(text: tr("ブランチ（省略可）"))
                    TextField("main", text: $model.addBranch)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                }
                .frame(width: 200)
            }
            HStack(spacing: 10) {
                Text("追加したあと、Commit 画面でコミットしてください。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("置き場所を URL から決める") { model.suggestPathIfEmpty() }
                    .disabled(model.addURL.isEmpty)
                Button("キャンセル") { model.isAdding = false }
                Button("追加") { Task { await model.add() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canAdd)
                    .accessibilityIdentifier("submodule-add-button")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private enum SubmoduleColumns {
    static let state: CGFloat = 130
    static let hash: CGFloat = 80
}

private struct SubmoduleList: View {
    @Bindable var model: SubmoduleWindowModel

    var body: some View {
        VStack(spacing: 0) {
            SubmoduleColumnHeader()
            Divider()
            if model.isLoading && model.rows.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.rows.isEmpty {
                Text("Submodule はありません。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $model.selection) {
                    ForEach(model.rows) { row in
                        SubmoduleRowView(submodule: row.submodule)
                            .contextMenu {
                                SubmoduleRowMenu(model: model, row: row)
                            }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}

private struct SubmoduleColumnHeader: View {
    var body: some View {
        HStack(spacing: 8) {
            StructureColumnTitle(text: tr("パス / URL"))
            StructureColumnTitle(text: tr("状態"), width: SubmoduleColumns.state)
            StructureColumnTitle(text: tr("記録"), width: SubmoduleColumns.hash)
            StructureColumnTitle(text: tr("展開中"), width: SubmoduleColumns.hash)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 26)
        .background(Theme.panel)
    }
}

private struct SubmoduleRowView: View {
    let submodule: Submodule

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(submodule.path)
                    .font(Theme.monospaced)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(submodule.path)
                    .accessibilityIdentifier("submodule-row-\(submodule.path)")
                Text(submodule.url ?? tr("（URL が .gitmodules にありません）"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(submodule.url ?? "")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SubmoduleStateLabel(state: submodule.state)
                .accessibilityIdentifier("submodule-state-\(submodule.path)")
                .frame(width: SubmoduleColumns.state, alignment: .leading)
            Text(StructureText.shortHash(submodule.recordedCommit))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: SubmoduleColumns.hash, alignment: .leading)
            Text(StructureText.shortHash(submodule.checkedOutCommit))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: SubmoduleColumns.hash, alignment: .leading)
        }
        .padding(.vertical, 3)
    }
}

private struct SubmoduleStateLabel: View {
    let state: SubmoduleState

    var body: some View {
        StructureMark(text: text, color: color)
    }

    private var text: String {
        switch state {
        case .uninitialized: return tr("未初期化")
        case .upToDate: return tr("最新")
        case .differentCommit: return tr("記録と違うコミット")
        case .dirty: return tr("中に変更あり")
        case .conflict: return tr("競合")
        }
    }

    private var color: Color {
        switch state {
        case .uninitialized: return Theme.badgeColor(.untracked)
        case .upToDate: return Theme.badgeColor(.clean)
        case .differentCommit: return Theme.badgeColor(.added)
        case .dirty: return Theme.badgeColor(.modified)
        case .conflict: return Theme.badgeColor(.conflict)
        }
    }
}

/// 行のショートカットメニューの中身。
private struct SubmoduleRowMenu: View {
    let model: SubmoduleWindowModel
    let row: SubmoduleWindowModel.Row

    var body: some View {
        Button("Update") { Task { await model.update(paths: [row.id]) } }
            .disabled(model.isWorking)
        Button("Sync") { Task { await model.sync(paths: [row.id]) } }
            .disabled(model.isWorking)
        Divider()
        Button("Finder で表示") {
            StructurePrompts.reveal(URL(fileURLWithPath: model.root).appendingPathComponent(row.id).path)
        }
        .disabled(row.submodule.state == .uninitialized)
        Button("パスをコピー") { StructurePrompts.copy(row.id) }
        Button("URL をコピー") { StructurePrompts.copy(row.submodule.url ?? "") }
            .disabled(row.submodule.url == nil)
        Divider()
        Button("削除...") { remove() }
            .disabled(model.isWorking)
    }

    private func remove() {
        let answer = StructurePrompts.confirm(
            title: tr("Submodule「\(row.id)」を取り除きますか？"),
            message: tr("展開されているフォルダと、.gitmodules・索引の登録を取り除きます（コミットはしません）。"),
            actionTitle: tr("削除"),
            checkboxTitle: tr(".git/modules に残る本体も削除する（取り消せません）"),
            checkboxInitial: false
        )
        guard answer.confirmed else { return }
        let model = self.model
        let path = row.id
        let removeModules = answer.checked
        Task { @MainActor in
            let first = await model.remove(path: path, force: false, removeModulesDirectory: removeModules)
            guard case .failed(let output) = first else { return }
            let force = StructurePrompts.askForce(
                title: tr("「\(path)」を取り除けませんでした。強制的に削除しますか？"),
                output: output,
                explanation: tr("中に未コミットの変更などがあると失敗します。強制すると、その変更は失われます。この操作は取り消せません。"),
                actionTitle: tr("強制的に削除")
            )
            if force {
                let second = await model.remove(path: path, force: true, removeModulesDirectory: removeModules)
                if case .failed(let text) = second { model.showFailure(text) }
            } else {
                model.showFailure(output)
            }
        }
    }
}
