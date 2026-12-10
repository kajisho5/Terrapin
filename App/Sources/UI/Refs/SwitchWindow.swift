import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Switch / Checkout 画面の状態。
@Observable
final class SwitchWindowModel {
    enum TargetKind: Equatable {
        case local
        case remote
        case tag
    }

    struct Item: Identifiable, Equatable {
        let id: String          // 種類つきの名前（例: "remote:origin/feature/cart-badge"）
        let kind: TargetKind
        let name: String
        let hash: String
        let isCurrent: Bool
    }

    private(set) var locals: [Item] = []
    private(set) var remotes: [Item] = []
    private(set) var tags: [Item] = []
    private(set) var currentBranch: String?
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var hint: String?
    private(set) var selection: String?
    private(set) var commitText = ""
    var filter = ""
    /// リモートのブランチを選んだときに作る、手元のブランチ名。
    var localName = ""

    let root: String
    private let runner: GitRunner
    private let operations: RepositoryOperations
    private let history: HistoryOperations
    private let queue: RepositoryQueue
    private var remoteNames: [String] = []
    /// 読み込みが終わったときに選ぶ項目の ID（`preselect(id:)`）。選んだら（見つからなくても）nil に戻す。
    private var pendingSelection: String?

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.runner = runner
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.history = HistoryOperations(root: root, runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var visibleLocals: [Item] { RefNames.filtered(locals, by: filter, name: { $0.name }) }
    var visibleRemotes: [Item] { RefNames.filtered(remotes, by: filter, name: { $0.name }) }
    var visibleTags: [Item] { RefNames.filtered(tags, by: filter, name: { $0.name }) }

    var selectedItem: Item? {
        guard let selection else { return nil }
        return (locals + remotes + tags).first { $0.id == selection }
    }

    var trimmedCommit: String { commitText.trimmingCharacters(in: .whitespaces) }

    /// 切り替えるとブランチから離れた状態（detached HEAD）になるか。
    var leadsToDetachedHead: Bool {
        if !trimmedCommit.isEmpty { return true }
        return selectedItem?.kind == .tag
    }

    /// リモートのブランチを選んでいるときの、手元のブランチ名のだめな理由。
    var localNameProblem: String? {
        guard trimmedCommit.isEmpty, selectedItem?.kind == .remote else { return nil }
        return RefNameValidator.problem(localName, kind: .branch, existing: locals.map(\.name))?.message
    }

    var canSwitch: Bool {
        if isWorking || isLoading { return false }
        if !trimmedCommit.isEmpty { return true }
        guard let item = selectedItem else { return false }
        switch item.kind {
        case .local: return !item.isCurrent
        case .remote: return localNameProblem == nil
        case .tag: return true
        }
    }

    // MARK: - 選択

    func select(_ id: String?) {
        selection = id
        if id != nil { commitText = "" }
        if let item = selectedItem, item.kind == .remote {
            localName = RefNames.splitRemoteBranch(item.name, remotes: remoteNames)?.branch ?? item.name
        }
    }

    /// 読み込みが終わったときに、その項目（`local:<名前>` / `remote:<名前>`）を選ぶ。Reflog や Revision Graph の
    /// 「ブランチ “…” へ Switch...」から開くとき。項目が無ければ何も選ばず、理由を `hint` に出す。
    func preselect(id: String) {
        pendingSelection = id
    }

    func setCommitText(_ text: String) {
        commitText = text
        if !text.trimmingCharacters(in: .whitespaces).isEmpty { selection = nil }
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        hint = nil
        do {
            let list = try await LogService(runner: runner).branches(root: root)
            let tagList = try await history.tags()
            remoteNames = try await history.remotes().map(\.name)
            currentBranch = list.current
            locals = list.local.map {
                Item(id: "local:" + $0.name, kind: .local, name: $0.name, hash: $0.commitHash, isCurrent: $0.isCurrent)
            }
            remotes = list.remote.map {
                Item(id: "remote:" + $0.name, kind: .remote, name: $0.name, hash: $0.commitHash, isCurrent: false)
            }
            tags = tagList.map {
                Item(id: "tag:" + $0.name, kind: .tag, name: $0.name, hash: $0.targetHash, isCurrent: false)
            }
            applyPendingSelection()
        } catch {
            errorText = CommitWindowModel.describe(error)
        }
        if selectedItem == nil { selection = nil }
        isLoading = false
    }

    /// `preselect(id:)` で頼まれた項目を選ぶ。読み込みに成功したときに 1 回だけ。
    private func applyPendingSelection() {
        guard let id = pendingSelection else { return }
        pendingSelection = nil
        if (locals + remotes + tags).contains(where: { $0.id == id }) {
            select(id)
        } else {
            let name = id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? id
            hint = tr("「\(name)」が一覧に見つかりません。消されたか名前が変わった可能性があります。一覧から選び直してください。")
        }
    }

    // MARK: - 切り替え

    /// - Returns: 切り替えられたら true。
    @MainActor
    func performSwitch() async -> Bool {
        guard canSwitch else { return false }
        isWorking = true
        errorText = nil
        hint = nil
        defer { isWorking = false }
        let operations = self.operations
        let commit = trimmedCommit
        let item = selectedItem
        let newName = localName
        do {
            try await queue.write(root: root) {
                if !commit.isEmpty {
                    try await operations.switchDetached(to: commit)
                    return
                }
                guard let item else { return }
                switch item.kind {
                case .local:
                    try await operations.switchBranch(name: item.name)
                case .remote:
                    _ = try await operations.createTrackingBranch(remoteBranch: item.name, localName: newName, switchTo: true)
                case .tag:
                    try await operations.switchDetached(to: "refs/tags/" + item.name)
                }
            }
            return true
        } catch {
            errorText = CommitWindowModel.describe(error)
            if error is GitError, await refsRepositoryHasLocalChanges(root: root, runner: runner) {
                hint = tr("未コミットの変更があるため切り替えられなかった可能性があります。先に Stash か Commit をしてください。")
            }
            return false
        }
    }
}

struct SwitchWindowView: View {
    @Bindable var model: SwitchWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            RefDialogHeader(
                title: "Switch / Checkout — \(model.repositoryName)",
                explanation: tr("切り替え先のブランチ・タグを選びます。手元のファイルは切り替え先の内容になります。")
            )
            Divider()
            TextField("名前で絞り込み", text: $model.filter)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("switch-filter")
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            SwitchTargetList(model: model)
            Divider()
            SwitchDetailPanel(model: model)
            if let errorText = model.errorText {
                Divider()
                RefErrorBox(text: errorText, hint: model.hint)
            } else if let hint = model.hint {
                // 頼まれた項目が一覧に無かったときの知らせ（エラーではないので赤い枠は出さない）。
                Divider()
                Label(hint, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("switch-hint")
            }
            Divider()
            footer
        }
        .task { await model.load() }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            BranchPill(name: model.currentBranch)
            Spacer()
            if model.isWorking {
                ProgressView().controlSize(.small)
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("switch-close")
            Button("Switch") { performSwitch() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canSwitch)
                .accessibilityIdentifier("switch-button")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func performSwitch() {
        Task {
            guard await model.performSwitch() else { return }
            onClose()
        }
    }
}

private struct SwitchTargetList: View {
    @Bindable var model: SwitchWindowModel

    var body: some View {
        if model.isLoading && model.locals.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: Binding(
                get: { model.selection },
                set: { id in model.select(id) }
            )) {
                section(title: tr("ローカルブランチ"), items: model.visibleLocals)
                section(title: tr("リモートブランチ"), items: model.visibleRemotes)
                section(title: tr("タグ"), items: model.visibleTags)
            }
            .listStyle(.plain)
            .accessibilityIdentifier("switch-list")
        }
    }

    @ViewBuilder
    private func section(title: String, items: [SwitchWindowModel.Item]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    SwitchTargetRow(item: item)
                }
            } header: {
                Text(tr("\(title)（\(items.count)）"))
            }
        }
    }
}

private struct SwitchTargetRow: View {
    let item: SwitchWindowModel.Item

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(item.name)
                .font(Theme.monospaced)
                .fontWeight(item.isCurrent ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(item.name)
            if item.isCurrent {
                Text("現在")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: 1))
            }
            Spacer(minLength: 8)
            Text(RefNames.shortHash(item.hash))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .frame(height: 22)
    }

    private var symbol: String {
        switch item.kind {
        case .local: return item.isCurrent ? "checkmark.circle.fill" : "arrow.triangle.branch"
        case .remote: return "network"
        case .tag: return "tag"
        }
    }
}

/// 選んだものに応じた説明と入力欄（手元のブランチ名、コミットの指定、detached の注意）。
private struct SwitchDetailPanel: View {
    @Bindable var model: SwitchWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("コミットを指定")
                    .font(.system(size: 12))
                TextField("ハッシュなど（一覧から選ぶときは空のまま）", text: Binding(
                    get: { model.commitText },
                    set: { model.setCommitText($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(Theme.monospaced)
                .accessibilityIdentifier("switch-commit")
            }
            if model.trimmedCommit.isEmpty, let item = model.selectedItem, item.kind == .remote {
                trackingFields(for: item)
            }
            if model.leadsToDetachedHead {
                Label(
                    "ブランチから離れた状態（detached HEAD）になります。この状態で作ったコミットは、ブランチを作らないと見失いやすくなります。",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            } else if let item = model.selectedItem, item.kind == .local, item.isCurrent {
                Text("いま使っているブランチです。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func trackingFields(for item: SwitchWindowModel.Item) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("「\(item.name)」を追跡するローカルブランチを作って切り替えます。"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text("ローカルの名前")
                    .font(.system(size: 12))
                TextField("ブランチ名", text: $model.localName)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .accessibilityIdentifier("switch-local-name")
            }
            RefValidationText(text: model.localNameProblem)
        }
    }
}
