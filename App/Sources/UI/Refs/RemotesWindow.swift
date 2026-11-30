import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// リモートの管理画面の状態。
@Observable
final class RemotesWindowModel {
    struct Item: Identifiable, Equatable {
        let id: String          // リモート名
        let fetchURL: String
        let pushURL: String
    }

    private(set) var items: [Item] = []
    private(set) var selection: String?
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?
    var editName = ""
    var editFetchURL = ""
    /// 空なら Fetch URL と同じ。
    var editPushURL = ""

    let root: String
    private let history: HistoryOperations
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.history = HistoryOperations(root: root, runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var selectedItem: Item? {
        guard let selection else { return nil }
        return items.first { $0.id == selection }
    }

    var isAdding: Bool { selectedItem == nil }

    var trimmedName: String { editName.trimmingCharacters(in: .whitespaces) }
    var trimmedFetchURL: String { editFetchURL.trimmingCharacters(in: .whitespaces) }
    var trimmedPushURL: String { editPushURL.trimmingCharacters(in: .whitespaces) }

    var nameProblem: String? {
        guard !editName.isEmpty else { return nil }
        let others = items.map(\.id).filter { $0 != selection }
        return RefNameValidator.problem(trimmedName, kind: .remote, existing: others)?.message
    }

    var fetchURLProblem: String? {
        guard !editFetchURL.isEmpty else { return nil }
        return Self.urlProblem(trimmedFetchURL)
    }

    var pushURLProblem: String? {
        guard !trimmedPushURL.isEmpty else { return nil }
        return Self.urlProblem(trimmedPushURL)
    }

    static func urlProblem(_ url: String) -> String? {
        if url.hasPrefix("-") { return tr("「-」で始まる URL は使えません。") }
        if url.contains(where: { $0.isNewline || $0 == "\0" }) { return tr("改行は使えません。") }
        return nil
    }

    /// 選んでいるリモートの、送信用 URL として画面に出す値（Fetch URL と同じなら空）。
    private static func pushField(_ item: Item) -> String {
        item.pushURL == item.fetchURL ? "" : item.pushURL
    }

    var hasChanges: Bool {
        guard let item = selectedItem else { return true }
        return trimmedName != item.id || trimmedFetchURL != item.fetchURL || trimmedPushURL != Self.pushField(item)
    }

    var canSave: Bool {
        if isWorking || isLoading || trimmedName.isEmpty || trimmedFetchURL.isEmpty { return false }
        if nameProblem != nil || fetchURLProblem != nil || pushURLProblem != nil { return false }
        return hasChanges
    }

    // MARK: - 選択

    func select(_ id: String?) {
        selection = id
        if let item = selectedItem {
            editName = item.id
            editFetchURL = item.fetchURL
            editPushURL = Self.pushField(item)
        } else {
            startNew()
        }
    }

    func startNew() {
        selection = nil
        editName = ""
        editFetchURL = ""
        editPushURL = ""
    }

    // MARK: - 読み込み・操作

    @MainActor
    func load() async {
        errorText = nil
        await reload()
    }

    @MainActor
    private func reload() async {
        isLoading = true
        do {
            items = try await history.remotes().map { Item(id: $0.name, fetchURL: $0.fetchURL, pushURL: $0.pushURL) }
        } catch {
            errorText = CommitWindowModel.describe(error)
        }
        isLoading = false
        // 消えたものを選んだままにしない。入力欄の中身はここでは変えない（失敗したときに入力を残すため）。
        if selection != nil && selectedItem == nil { selection = nil }
    }

    /// 追加、または選んでいるリモートの変更を保存する。
    @MainActor
    func save() async {
        guard canSave else { return }
        isWorking = true
        errorText = nil
        let history = self.history
        let name = trimmedName
        let fetchURL = trimmedFetchURL
        let pushURL = trimmedPushURL
        let original = selectedItem
        do {
            try await queue.write(root: root) {
                guard let original else {
                    try await history.addRemote(name: name, url: fetchURL)
                    if !pushURL.isEmpty && pushURL != fetchURL {
                        try await history.setRemoteURL(name: name, url: pushURL, push: true)
                    }
                    return
                }
                // 名前の変更は最後に行う（それまでの変更は元の名前で指定する）。
                if fetchURL != original.fetchURL {
                    try await history.setRemoteURL(name: original.id, url: fetchURL)
                }
                // 送信用の欄が空（または取得用と同じ）なら「取得用と同じ」の意味なので、送信用の指定は書き込まない。
                // 書き込むと、あとで取得用の URL だけを変えたときに送信先が古いまま残ってしまう。
                let hadExplicitPush = original.pushURL != original.fetchURL
                if pushURL.isEmpty || pushURL == fetchURL {
                    if hadExplicitPush { try await history.clearRemotePushURL(name: original.id) }
                } else if pushURL != original.pushURL {
                    try await history.setRemoteURL(name: original.id, url: pushURL, push: true)
                }
                if name != original.id {
                    try await history.renameRemote(original.id, to: name)
                }
            }
            isWorking = false
            await reload()
            select(name)
        } catch {
            errorText = CommitWindowModel.describe(error)
            isWorking = false
            await reload()
        }
    }

    /// リモートを消す。取り消せないので、呼ぶ前に確認を出すこと。
    @MainActor
    func remove(_ name: String) async {
        isWorking = true
        errorText = nil
        let history = self.history
        do {
            try await queue.write(root: root) { try await history.removeRemote(name) }
            isWorking = false
            await reload()
            startNew()
        } catch {
            errorText = CommitWindowModel.describe(error)
            isWorking = false
            await reload()
        }
    }
}

struct RemotesWindowView: View {
    @Bindable var model: RemotesWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            RefDialogHeader(
                title: "Remote — \(model.repositoryName)",
                explanation: tr("取得（Fetch）・送信（Push）の相手になるリモートを管理します。")
            )
            Divider()
            RemoteList(model: model)
            Divider()
            RemoteEditor(model: model)
            if let errorText = model.errorText {
                Divider()
                RefErrorBox(text: errorText)
            }
            Divider()
            footer
        }
        .task { await model.load() }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("削除...") { confirmRemove() }
                .disabled(model.isAdding || model.isWorking)
                .accessibilityIdentifier("remote-remove-button")
            Spacer()
            if model.isWorking {
                ProgressView().controlSize(.small)
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
            Button(model.isAdding ? tr("追加") : tr("保存")) { Task { await model.save() } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canSave)
                .accessibilityIdentifier("remote-save-button")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func confirmRemove() {
        guard let item = model.selectedItem else { return }
        guard RefPrompts.confirm(
            title: tr("リモート「\(item.id)」を削除しますか？"),
            message: tr("このリモートの設定と、手元にあるリモートのブランチ（\(item.id)/…）の記録、追跡の設定が消えます。サーバー上のリポジトリは消えません。"),
            actionTitle: tr("削除")
        ) else { return }
        Task { await model.remove(item.id) }
    }
}

private struct RemoteList: View {
    @Bindable var model: RemotesWindowModel

    var body: some View {
        if model.isLoading && model.items.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.items.isEmpty {
            Text("リモートは登録されていません。下の欄から追加できます。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: Binding(
                get: { model.selection },
                set: { id in model.select(id) }
            )) {
                ForEach(model.items) { item in
                    RemoteRow(item: item)
                }
            }
            .listStyle(.plain)
        }
    }
}

private struct RemoteRow: View {
    let item: RemotesWindowModel.Item

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.id)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityIdentifier("remote-row-\(item.id)")
            urlLine(label: "Fetch", url: item.fetchURL)
            urlLine(label: "Push", url: item.pushURL)
        }
        .padding(.vertical, 3)
    }

    private func urlLine(label: String, url: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .leading)
            Text(url)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(url)
        }
    }
}

private struct RemoteEditor: View {
    @Bindable var model: RemotesWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.isAdding ? tr("新しいリモートを追加") : tr("「\(model.selection ?? "")」を編集"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if !model.isAdding {
                    Button("新規") { model.startNew() }
                        .controlSize(.small)
                        .accessibilityIdentifier("remote-new-button")
                }
            }
            field(
                title: tr("名前"), placeholder: tr("例: origin"), text: $model.editName, problem: model.nameProblem,
                identifier: "remote-name"
            )
            field(
                title: "Fetch URL", placeholder: tr("例: https://git.example.invalid/sample-shop.git"),
                text: $model.editFetchURL, problem: model.fetchURLProblem, identifier: "remote-fetch-url"
            )
            field(
                title: "Push URL", placeholder: tr("空なら Fetch URL と同じ"),
                text: $model.editPushURL, problem: model.pushURLProblem, identifier: "remote-push-url"
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func field(
        title: String, placeholder: String, text: Binding<String>, problem: String?, identifier: String
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .frame(width: 72, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                TextField(placeholder, text: text)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .accessibilityIdentifier(identifier)
                RefValidationText(text: problem)
            }
        }
    }
}
