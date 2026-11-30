import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Create Tag 画面の状態。
@Observable
final class CreateTagWindowModel {
    var name = ""
    var target: String
    var annotated = true
    var message = ""
    /// 署名つきのタグにする（`git tag -s`。注釈つきのときだけ）。鍵が無いときは git の出力をそのまま見せる。
    var sign = false
    /// 署名の鍵。空欄なら git の設定（user.signingKey）に従う。
    var signingKey = ""
    var pushAfterCreate = false
    var remote = ""

    private(set) var tagNames: [String] = []
    private(set) var remoteNames: [String] = []
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?
    /// タグは作れたが Push に失敗したとき true（もう一度作らせない）。
    private(set) var createdButNotPushed = false

    let root: String
    private let history: HistoryOperations
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue, target: String = "HEAD") {
        self.root = root
        self.target = target
        self.history = HistoryOperations(root: root, runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }
    var trimmedTarget: String { target.trimmingCharacters(in: .whitespaces) }

    var nameProblem: String? {
        guard !name.isEmpty else { return nil }
        return RefNameValidator.problem(trimmedName, kind: .tag, existing: tagNames)?.message
    }

    var targetProblem: String? {
        if trimmedTarget.isEmpty { return tr("対象を入力してください（既定は HEAD）。") }
        if trimmedTarget.hasPrefix("-") { return tr("「-」で始まる指定は使えません。") }
        return nil
    }

    var messageProblem: String? {
        guard annotated, message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return tr("注釈つきのタグにはメッセージが要ります。")
    }

    var canCreate: Bool {
        if isWorking || isLoading || name.isEmpty { return false }
        if nameProblem != nil || targetProblem != nil || messageProblem != nil { return false }
        if pushAfterCreate && remote.isEmpty { return false }
        return true
    }

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        do {
            tagNames = try await history.tags().map(\.name)
            remoteNames = try await history.remotes().map(\.name)
            if !remoteNames.contains(remote) {
                remote = remoteNames.contains("origin") ? "origin" : (remoteNames.first ?? "")
            }
        } catch {
            errorText = CommitWindowModel.describe(error)
        }
        isLoading = false
    }

    /// 作るタグの種類。署名は注釈つきのときだけ。
    var tagKind: HistoryOperations.TagKind {
        guard annotated else { return .lightweight }
        guard sign else { return .annotated(message: message) }
        let key = signingKey.trimmingCharacters(in: .whitespaces)
        return .signed(message: message, keyID: key.isEmpty ? nil : key)
    }

    /// - Returns: 作成（と、選んでいれば Push）まで終わったら true。
    @MainActor
    func create() async -> Bool {
        guard !isWorking, createdButNotPushed || canCreate else { return false }
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        let history = self.history
        let tagName = trimmedName
        let push = pushAfterCreate
        let remoteName = remote

        if !createdButNotPushed {
            let tagTarget = trimmedTarget
            let kind = tagKind
            do {
                try await queue.write(root: root) {
                    try await history.createTag(name: tagName, target: tagTarget, kind: kind)
                }
            } catch {
                errorText = CommitWindowModel.describe(error)
                return false
            }
        }
        guard push else { return true }
        // Push は取り消せない。「直前の操作」を正しく示すために控える（Undo Last Operation）。
        let recorder = OperationRecorder.forApp(root: root, runner: history.runner)
        do {
            try await queue.write(root: root) {
                try await recorder.record(.push) { try await history.pushTag(name: tagName, remote: remoteName) }
            }
            return true
        } catch {
            createdButNotPushed = true
            errorText = tr("タグ「\(tagName)」は作りましたが、Push に失敗しました。\n\n") + CommitWindowModel.describe(error)
            return false
        }
    }
}

struct CreateTagWindowView: View {
    @Bindable var model: CreateTagWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            RefDialogHeader(
                title: "Create Tag — \(model.repositoryName)",
                explanation: tr("コミットに名前（タグ）を付けます。リリースの印などに使います。")
            )
            Divider()
            CreateTagFields(model: model)
            Spacer(minLength: 0)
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
            Spacer()
            if model.isWorking {
                ProgressView().controlSize(.small)
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("create-tag-close")
            Button(model.createdButNotPushed ? tr("もう一度 Push") : "Create") { create() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model.createdButNotPushed ? model.isWorking : !model.canCreate)
                .accessibilityIdentifier("create-tag-button")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func create() {
        Task {
            guard await model.create() else { return }
            onClose()
        }
    }
}

private struct CreateTagFields: View {
    @Bindable var model: CreateTagWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    RefFieldLabel(text: tr("タグ名"))
                    TextField("例: v1.2.0", text: $model.name)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                        .accessibilityIdentifier("create-tag-name")
                    RefValidationText(text: model.nameProblem)
                }
                VStack(alignment: .leading, spacing: 4) {
                    RefFieldLabel(text: tr("対象"))
                    TextField("HEAD", text: $model.target)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                        .accessibilityIdentifier("create-tag-target")
                    RefValidationText(text: model.targetProblem)
                }
                .frame(width: 220)
            }
            .disabled(model.createdButNotPushed)
            Toggle("注釈つきのタグにする（作成者・日時・メッセージを記録する）", isOn: $model.annotated)
                .toggleStyle(.checkbox)
                .disabled(model.createdButNotPushed)
                .accessibilityIdentifier("create-tag-annotated")
            if model.annotated {
                VStack(alignment: .leading, spacing: 4) {
                    TagMessageEditor(text: $model.message)
                        .disabled(model.createdButNotPushed)
                    RefValidationText(text: model.messageProblem)
                }
                HStack(spacing: 10) {
                    Toggle("署名する（-s）", isOn: $model.sign)
                        .toggleStyle(.checkbox)
                        .help("GPG か SSH のどちらで署名するかは、git の設定（gpg.format）に従います")
                        .accessibilityIdentifier("create-tag-sign")
                    TextField("鍵（空欄なら git の設定 user.signingKey）", text: $model.signingKey)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 300)
                        .disabled(!model.sign)
                        .accessibilityIdentifier("create-tag-signing-key")
                }
                .disabled(model.createdButNotPushed)
            }
            pushOptions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var pushOptions: some View {
        if model.remoteNames.isEmpty {
            Text("リモートが登録されていないため、Push はできません。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 8) {
                Toggle("作成後に Push する", isOn: $model.pushAfterCreate)
                    .toggleStyle(.checkbox)
                    .disabled(model.createdButNotPushed)
                    .accessibilityIdentifier("create-tag-push")
                if model.pushAfterCreate {
                    Picker("Remote", selection: $model.remote) {
                        ForEach(model.remoteNames, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }
}

private struct TagMessageEditor: View {
    @Binding var text: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(6)
                .accessibilityIdentifier("create-tag-message")
            if text.isEmpty {
                Text("タグのメッセージ")
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 90)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.separator, lineWidth: 1))
    }
}
