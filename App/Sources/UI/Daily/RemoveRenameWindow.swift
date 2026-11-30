import AppKit
import Observation
import SwiftUI
import TerrapinCore

// MARK: - Git から削除

/// 「Git から削除」画面の状態。
@Observable
final class RemoveWindowModel {
    struct Item: Identifiable, Equatable {
        let id: String              // リポジトリの最上位からの相対パス
        let isDirectory: Bool
    }

    let items: [Item]
    /// true なら、手元のファイルは残して Git の管理だけをやめる。
    var keepWorkingCopy = true
    /// 変更済み・ステージ済みのものも削除する。
    var force = false
    private(set) var isWorking = false
    private(set) var errorText: String?

    let root: String
    private let service: TrackedFileService
    private let queue: RepositoryQueue

    init(root: String, items: [Item], runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.items = items
        self.service = TrackedFileService(runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var canRemove: Bool { !isWorking && !items.isEmpty }

    /// 呼ぶ前に確認を出すこと。
    /// - Returns: 成功したら true。
    @MainActor
    func remove() async -> Bool {
        guard canRemove else { return false }
        isWorking = true
        errorText = nil
        let service = self.service
        let root = self.root
        let paths = items.map(\.id)
        let keep = keepWorkingCopy
        let forced = force && !keepWorkingCopy
        var succeeded = false
        do {
            try await queue.write(root: root) {
                try await service.remove(
                    root: root, paths: paths, keepWorkingCopy: keep, recursive: true, force: forced
                )
            }
            succeeded = true
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isWorking = false
        return succeeded
    }
}

struct RemoveWindowView: View {
    @Bindable var model: RemoveWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(
                title: tr("Git から削除 — \(model.repositoryName)"),
                subtitle: tr("選んだファイルを Git の管理から外します。コミットすると履歴に反映されます。")
            )
            Divider()
            List {
                ForEach(model.items) { item in
                    HStack(spacing: 8) {
                        Image(systemName: item.isDirectory ? "folder" : "doc")
                            .foregroundStyle(.secondary)
                        DailyPathText(path: item.id, isDirectory: item.isDirectory)
                        Spacer(minLength: 6)
                    }
                    .frame(height: 22)
                }
            }
            .listStyle(.plain)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Toggle("手元のファイルは残す（Git の管理だけをやめる）", isOn: $model.keepWorkingCopy)
                    .accessibilityIdentifier("remove-keep-working-copy")
                if !model.keepWorkingCopy {
                    Toggle("変更やステージがあっても強制的に削除する（-f）", isOn: $model.force)
                    Text("手元のファイルも消えます。コミットされていない変更は失われます。")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.orange)
                }
                if let errorText = model.errorText {
                    DailyErrorBox(text: errorText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            DailyFooterBar {
                if model.isWorking { ProgressView().controlSize(.small) }
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("Git から削除") { confirmRemove() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canRemove)
                    .accessibilityIdentifier("remove-button")
            }
        }
    }

    private func confirmRemove() {
        let count = model.items.count
        let message: String
        if model.keepWorkingCopy {
            message = tr("Git の管理から外します。手元のファイルは残ります。")
        } else {
            message = tr("Git の管理から外し、手元のファイルも削除します。この操作は取り消せません。")
        }
        let ok = DailyAlert.confirm(
            title: tr("\(count: count) 個を Git から削除しますか？"),
            message: message,
            actionTitle: tr("削除"),
            isDestructive: !model.keepWorkingCopy
        )
        guard ok else { return }
        Task {
            if await model.remove() { onClose() }
        }
    }
}

// MARK: - 名前を変更

/// 「名前を変更」画面の状態。
@Observable
final class RenameWindowModel {
    var newName: String
    private(set) var isWorking = false
    private(set) var errorText: String?
    /// 同じフォルダにある名前（作業ツリーと索引）。名前の衝突を実行前に知らせるために読む。
    private(set) var siblingNames: [String] = []

    let root: String
    /// 変更前のパス（リポジトリの最上位からの相対パス）。
    let path: String
    private let service: TrackedFileService
    private let queue: RepositoryQueue

    init(root: String, path: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.path = path
        self.service = TrackedFileService(runner: runner)
        self.queue = queue
        self.newName = (path as NSString).lastPathComponent
    }

    var oldName: String { (path as NSString).lastPathComponent }
    var directory: String { (path as NSString).deletingLastPathComponent }
    var trimmedName: String { newName.trimmingCharacters(in: .whitespaces) }

    /// 変更後のパス（リポジトリの最上位からの相対パス）。
    var newPath: String {
        directory.isEmpty ? trimmedName : directory + "/" + trimmedName
    }

    /// 大文字小文字だけが変わるか。
    var isCaseOnly: Bool {
        trimmedName != oldName && trimmedName.caseInsensitiveCompare(oldName) == .orderedSame
    }

    var inputProblem: String? {
        if trimmedName.isEmpty { return nil }
        if trimmedName.contains("/") { return tr("名前に / は使えません。") }
        if trimmedName == "." || trimmedName == ".." { return tr("この名前は使えません。") }
        if trimmedName == oldName { return tr("いまと同じ名前です。") }
        return nil
    }

    /// 同じフォルダにある別のものとの衝突（大文字小文字だけが違うものを含む）。
    /// 自分自身の大文字小文字だけを変える名前変更はぶつからない。
    var nameConflict: TrackedFileNames.Conflict? {
        guard !trimmedName.isEmpty, inputProblem == nil else { return nil }
        return TrackedFileNames.conflict(newName: trimmedName, existingNames: siblingNames, ownName: oldName)
    }

    var canRename: Bool { !isWorking && !trimmedName.isEmpty && inputProblem == nil && nameConflict == nil }

    /// 同じフォルダにある名前を読む。
    @MainActor
    func loadSiblingNames() async {
        do {
            siblingNames = try await service.existingNames(root: root, folder: directory)
        } catch {
            errorText = DailyErrorText.describe(error)
        }
    }

    /// - Returns: 成功したら true。
    @MainActor
    func rename() async -> Bool {
        guard canRename else { return false }
        isWorking = true
        errorText = nil
        // 画面を開いてから増えたものがあるかもしれないので、実行の直前に読み直して確かめる。
        await loadSiblingNames()
        guard errorText == nil, nameConflict == nil else {
            isWorking = false
            return false
        }
        let service = self.service
        let root = self.root
        let from = path
        let to = newPath
        let caseOnly = isCaseOnly
        var succeeded = false
        do {
            try await queue.write(root: root) {
                if caseOnly {
                    try await service.renameChangingCaseOnly(root: root, from: from, to: to)
                } else {
                    try await service.move(root: root, from: from, to: to)
                }
            }
            succeeded = true
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isWorking = false
        return succeeded
    }
}

struct RenameWindowView: View {
    @Bindable var model: RenameWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(
                title: tr("名前を変更 — \((model.root as NSString).lastPathComponent)"),
                subtitle: tr("Git に記録されたまま、ファイルやフォルダの名前を変えます（git mv）。")
            )
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("いまの名前").font(.system(size: 11)).foregroundStyle(.secondary)
                    DailyPathText(path: model.path)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("新しい名前").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("新しい名前", text: $model.newName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { rename() }
                        .accessibilityIdentifier("rename-name")
                }
                if let problem = model.inputProblem {
                    Text(problem)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.orange)
                } else if let conflict = model.nameConflict {
                    Text(conflict.message(for: model.trimmedName))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("rename-conflict")
                } else if model.isCaseOnly {
                    Text("大文字・小文字だけの変更です。一時的な名前を経由して 2 回に分けて変更します。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                if let errorText = model.errorText {
                    DailyErrorBox(text: errorText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            Spacer(minLength: 0)
            Divider()
            DailyFooterBar {
                if model.isWorking { ProgressView().controlSize(.small) }
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("名前を変更") { rename() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canRename)
                    .accessibilityIdentifier("rename-button")
            }
        }
        .task { await model.loadSiblingNames() }
    }

    private func rename() {
        guard model.canRename else { return }
        Task {
            if await model.rename() { onClose() }
        }
    }
}
