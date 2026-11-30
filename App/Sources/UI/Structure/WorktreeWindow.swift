import AppKit
import Observation
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// ワークツリー画面の状態。
@Observable
final class WorktreeWindowModel {
    struct Row: Identifiable, Equatable {
        let id: String              // ワークツリーの絶対パス
        let worktree: Worktree
        /// この画面を開いたワークツリー。
        let isCurrent: Bool

        var folderName: String { (id as NSString).lastPathComponent }
    }

    enum CreateMode: String, CaseIterable, Identifiable {
        case existing = "既存のブランチ" // l10n-ignore（識別用。画面には title を出す）
        case new = "新しいブランチ" // l10n-ignore（識別用。画面には title を出す）

        var id: String { rawValue }

        /// 画面に出す名前。
        var title: String {
            switch self {
            case .existing: return tr("既存のブランチ")
            case .new: return tr("新しいブランチ")
            }
        }
    }

    enum RemoveResult {
        case removed
        case failed(String)
    }

    private(set) var rows: [Row] = []
    private(set) var localBranches: [String] = []
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var hint: String?
    var selection: String?

    // 作成の入力
    var isCreating = false
    var createMode: CreateMode = .existing
    var existingBranch = ""
    var newBranch = ""
    var startPoint = ""
    var parentPath = ""
    var folderName = ""

    let root: String
    private let runner: GitRunner
    private let service: WorktreeService
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.runner = runner
        self.service = WorktreeService(runner: runner, root: root)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var branchChoices: [RefChoice] {
        localBranches.map { RefChoice(id: $0, label: $0) }
    }

    /// 作るブランチ（または展開するブランチ）の名前。
    var chosenBranch: String {
        switch createMode {
        case .existing: return existingBranch
        case .new: return newBranch.trimmingCharacters(in: .whitespaces)
        }
    }

    /// フォルダ名を入れていないときに使う名前（`リポジトリ名-ブランチ名`）。
    var suggestedFolderName: String {
        let branch = chosenBranch.replacingOccurrences(of: "/", with: "-")
        return branch.isEmpty ? repositoryName + "-worktree" : repositoryName + "-" + branch
    }

    var effectiveFolderName: String {
        let typed = folderName.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? suggestedFolderName : typed
    }

    var targetPath: String {
        URL(fileURLWithPath: parentPath, isDirectory: true).appendingPathComponent(effectiveFolderName).path
    }

    var branchProblem: String? {
        switch createMode {
        case .existing:
            return existingBranch.isEmpty ? tr("展開するブランチを選んでください。") : nil
        case .new:
            return RefNameValidator.problem(chosenBranch, kind: .branch, existing: localBranches)?.message
        }
    }

    var locationProblem: String? {
        let name = effectiveFolderName
        if parentPath.isEmpty { return tr("置き場所の親フォルダを選んでください。") }
        if name.contains("/") || name == "." || name == ".." { return tr("フォルダ名に「/」は使えません。") }
        if FileManager.default.fileExists(atPath: targetPath) { return tr("「\(name)」は既にあります。別の名前にしてください。") }
        return nil
    }

    var canCreate: Bool {
        !isWorking && branchProblem == nil && locationProblem == nil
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
            let current = PathKey.normalize(path: root)
            rows = list.map { Row(id: $0.path, worktree: $0, isCurrent: $0.path == current) }
            localBranches = try await LogService(runner: runner).branches(root: root).local.map(\.name)
            if existingBranch.isEmpty || !localBranches.contains(existingBranch) {
                existingBranch = localBranches.first ?? ""
            }
            if parentPath.isEmpty {
                let main = rows.first(where: { $0.worktree.isMain })?.id ?? root
                parentPath = (main as NSString).deletingLastPathComponent
            }
            if let selection, !rows.contains(where: { $0.id == selection }) { self.selection = nil }
        } catch {
            errorText = StructureText.describe(error)
        }
        isLoading = false
    }

    // MARK: - 操作

    @MainActor
    func create() async {
        guard canCreate else { return }
        let service = self.service
        let path = targetPath
        let mode = createMode
        let branch = chosenBranch
        let startText = startPoint.trimmingCharacters(in: .whitespaces)
        let start: String? = startText.isEmpty ? nil : startText
        let ok = await perform {
            switch mode {
            case .existing:
                try await service.add(path: path, existingBranch: branch)
            case .new:
                try await service.add(path: path, newBranch: branch, startPoint: start)
            }
        }
        if ok {
            isCreating = false
            newBranch = ""
            startPoint = ""
            folderName = ""
            hint = tr("「\(path)」に作成しました。")
        }
    }

    @MainActor
    func lock(_ row: Row, reason: String?) async {
        let service = self.service
        _ = await perform { try await service.lock(path: row.id, reason: reason) }
    }

    @MainActor
    func unlock(_ row: Row) async {
        let service = self.service
        _ = await perform { try await service.unlock(path: row.id) }
    }

    @MainActor
    func prune() async {
        let service = self.service
        _ = await perform { try await service.prune() }
    }

    @MainActor
    func remove(_ row: Row, force: Bool) async -> RemoveResult {
        isWorking = true
        errorText = nil
        hint = nil
        let service = self.service
        let path = row.id
        var result = RemoveResult.removed
        do {
            try await queue.write(root: root) { try await service.remove(path: path, force: force) }
        } catch {
            result = .failed(StructureText.describe(error))
        }
        isWorking = false
        await reload()
        return result
    }

    func showFailure(_ text: String) {
        errorText = text
    }

    /// 書き込みを順番待ちに通して実行し、終わったら一覧を読み直す。
    /// - Returns: 成功したら true。失敗の内容は `errorText` に入れる。
    @MainActor
    private func perform(_ operation: @escaping @Sendable () async throws -> Void) async -> Bool {
        isWorking = true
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
        await reload()
        return succeeded
    }
}

struct WorktreeWindowView: View {
    @Bindable var model: WorktreeWindowModel

    var body: some View {
        VStack(spacing: 0) {
            WorktreeTopBar(model: model)
            Divider()
            if model.isCreating {
                WorktreeCreateForm(model: model)
                Divider()
            }
            WorktreeList(model: model)
            StructureMessageBar(errorText: model.errorText, hint: model.hint)
        }
        .task { await model.load() }
    }
}

private struct WorktreeTopBar: View {
    @Bindable var model: WorktreeWindowModel

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Worktrees — \(model.repositoryName)")
                    .font(.system(size: 14, weight: .semibold))
                Text("同じリポジトリの別のブランチを、別のフォルダに展開して並べて使えます。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if model.isWorking || model.isLoading {
                ProgressView().controlSize(.small)
            }
            Button {
                model.isCreating.toggle()
            } label: {
                Label("作成...", systemImage: "plus")
            }
            .disabled(model.isWorking)
            .accessibilityIdentifier("worktree-create-toggle")
            Button("不要な登録を掃除") { prune() }
                .disabled(model.isWorking)
                .accessibilityIdentifier("worktree-prune")
                .help("フォルダが消えたワークツリーの登録を取り除きます（git worktree prune）。")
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

    private func prune() {
        guard RefPrompts.confirm(
            title: tr("不要な登録を掃除しますか？"),
            message: tr("フォルダが見つからないワークツリーの登録を取り除きます。外付けのディスクなど、いま繋がっていない場所にあるワークツリーは、ロックしておかないと登録が消えます。"),
            actionTitle: tr("掃除")
        ) else { return }
        Task { await model.prune() }
    }
}

private struct WorktreeCreateForm: View {
    @Bindable var model: WorktreeWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("ブランチ", selection: $model.createMode) {
                ForEach(WorktreeWindowModel.CreateMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("worktree-create-mode")
            branchFields
            RefValidationText(text: model.branchProblem)
            locationFields
            RefValidationText(text: model.locationProblem)
            HStack(spacing: 10) {
                Text(model.targetPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.targetPath)
                Spacer()
                Button("キャンセル") { model.isCreating = false }
                Button("作成") { Task { await model.create() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canCreate)
                    .accessibilityIdentifier("worktree-create-button")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var branchFields: some View {
        switch model.createMode {
        case .existing:
            RefChoicePicker(title: tr("ブランチ"), choices: model.branchChoices, selection: $model.existingBranch)
        case .new:
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    RefFieldLabel(text: tr("新しいブランチ名"))
                    TextField("例: feature/cart-badge", text: $model.newBranch)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                        .accessibilityIdentifier("worktree-new-branch")
                }
                VStack(alignment: .leading, spacing: 4) {
                    RefFieldLabel(text: tr("作成元（省略すると現在の HEAD）"))
                    TextField("main", text: $model.startPoint)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                }
                .frame(width: 240)
            }
        }
    }

    private var locationFields: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                RefFieldLabel(text: tr("置き場所の親フォルダ"))
                HStack(spacing: 6) {
                    TextField("親フォルダ", text: $model.parentPath)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                        .accessibilityIdentifier("worktree-parent-path")
                    Button("選択...") { chooseParentFolder() }
                        .accessibilityIdentifier("worktree-choose-parent")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                RefFieldLabel(text: tr("フォルダ名"))
                TextField(model.suggestedFolderName, text: $model.folderName)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .accessibilityIdentifier("worktree-folder-name")
            }
            .frame(width: 240)
        }
    }

    private func chooseParentFolder() {
        let chosen = PanelChooser.chooseFolder(
            prompt: tr("選択"),
            directoryURL: URL(fileURLWithPath: model.parentPath, isDirectory: true),
            canCreateDirectories: true
        )
        if let chosen {
            model.parentPath = chosen.path
        }
    }
}

private enum WorktreeColumns {
    static let branch: CGFloat = 180
    static let hash: CGFloat = 80
    static let marks: CGFloat = 170
}

private struct WorktreeList: View {
    @Bindable var model: WorktreeWindowModel

    var body: some View {
        VStack(spacing: 0) {
            WorktreeColumnHeader()
            Divider()
            if model.isLoading && model.rows.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $model.selection) {
                    ForEach(model.rows) { row in
                        WorktreeRowView(row: row)
                            .contextMenu {
                                WorktreeRowMenu(model: model, row: row)
                            }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}

private struct WorktreeColumnHeader: View {
    var body: some View {
        HStack(spacing: 8) {
            StructureColumnTitle(text: tr("場所"))
            StructureColumnTitle(text: tr("ブランチ"), width: WorktreeColumns.branch)
            StructureColumnTitle(text: "HEAD", width: WorktreeColumns.hash)
            StructureColumnTitle(text: "", width: WorktreeColumns.marks)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 26)
        .background(Theme.panel)
    }
}

private struct WorktreeRowView: View {
    let row: WorktreeWindowModel.Row

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.folderName)
                    .font(Theme.monospaced)
                    .fontWeight(row.isCurrent ? .semibold : .regular)
                    .lineLimit(1)
                    .accessibilityIdentifier("worktree-row-\(row.folderName)")
                Text(row.id)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.id)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(branchText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(row.worktree.branchName == nil ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: WorktreeColumns.branch, alignment: .leading)
            Text(StructureText.shortHash(row.worktree.head))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: WorktreeColumns.hash, alignment: .leading)
            WorktreeMarks(row: row)
                .frame(width: WorktreeColumns.marks, alignment: .leading)
        }
        .padding(.vertical, 3)
    }

    private var branchText: String {
        if let name = row.worktree.branchName { return name }
        return row.worktree.isBare ? "(bare)" : "(detached)"
    }
}

private struct WorktreeMarks: View {
    let row: WorktreeWindowModel.Row

    var body: some View {
        HStack(spacing: 4) {
            if row.worktree.isMain {
                StructureMark(text: tr("メイン"), color: Color.accentColor)
            }
            if row.isCurrent {
                StructureMark(text: tr("この画面"), color: Color.accentColor)
            }
            if row.worktree.isDetached {
                StructureMark(text: "detached", color: Theme.badgeColor(.untracked))
            }
            if row.worktree.isLocked {
                StructureMark(text: tr("ロック中"), color: Theme.badgeColor(.modified))
                    .help(row.worktree.lockReason ?? tr("理由は書かれていません。"))
                    .accessibilityIdentifier("worktree-locked-\(row.folderName)")
            }
            if row.worktree.isPrunable {
                StructureMark(text: tr("実体なし"), color: Theme.badgeColor(.conflict))
                    .help(row.worktree.prunableReason ?? tr("フォルダが見つかりません。"))
                    .accessibilityIdentifier("worktree-prunable-\(row.folderName)")
            }
        }
    }
}

/// 行のショートカットメニューの中身。取り消せない操作は確認してから実行する。
private struct WorktreeRowMenu: View {
    let model: WorktreeWindowModel
    let row: WorktreeWindowModel.Row

    var body: some View {
        Button("Finder で表示") { StructurePrompts.reveal(row.id) }
            .disabled(row.worktree.isPrunable)
        Button("パスをコピー") { StructurePrompts.copy(row.id) }
        Divider()
        if row.worktree.isLocked {
            Button("ロックを解除") { Task { await model.unlock(row) } }
                .disabled(model.isWorking)
        } else {
            Button("ロック...") { lock() }
                .disabled(model.isWorking || row.worktree.isMain)
        }
        Divider()
        Button(deleteTitle) { remove() }
            .disabled(model.isWorking || row.worktree.isMain || row.isCurrent || row.worktree.isLocked)
    }

    private var deleteTitle: String {
        if row.worktree.isLocked { return tr("削除...（先にロックを解除してください）") }
        if row.isCurrent { return tr("削除...（この画面のワークツリーは削除できません）") }
        return tr("削除...")
    }

    private func lock() {
        guard let reason = RefPrompts.askText(
            title: tr("「\(row.folderName)」をロック"),
            message: tr("ロックすると、削除や掃除（prune）の対象になりません。理由を書いておけます（省略可）。"),
            initial: "", actionTitle: tr("ロック")
        ) else { return }
        let model = self.model
        let row = self.row
        Task { await model.lock(row, reason: reason.isEmpty ? nil : reason) }
    }

    private func remove() {
        guard RefPrompts.confirm(
            title: tr("ワークツリー「\(row.folderName)」を削除しますか？"),
            message: tr("フォルダ「\(row.id)」を削除します。ブランチとコミットは残ります。"),
            actionTitle: tr("削除")
        ) else { return }
        let model = self.model
        let row = self.row
        Task { @MainActor in
            let first = await model.remove(row, force: false)
            guard case .failed(let output) = first else { return }
            let force = StructurePrompts.askForce(
                title: tr("「\(row.folderName)」を削除できませんでした。強制的に削除しますか？"),
                output: output,
                explanation: tr("未コミットの変更や未追跡のファイルがあると失敗します。強制すると、それらは失われます。この操作は取り消せません。"),
                actionTitle: tr("強制的に削除")
            )
            if force {
                let second = await model.remove(row, force: true)
                if case .failed(let text) = second { model.showFailure(text) }
            } else {
                model.showFailure(output)
            }
        }
    }
}
