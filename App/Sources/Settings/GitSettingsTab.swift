import Observation
import SwiftUI
import TerrapinCore

/// 「Git」タブ: git の場所、バージョン、Git LFS、利用者の設定（global）。
struct GitSettingsTab: View {
    @Bindable var model: GitSettingsModel

    var body: some View {
        Form {
            GitLocationSection(model: model)
            GitVersionSection(model: model)
            GitUserSection(model: model)
        }
        .formStyle(.grouped)
        .task { await model.reload() }
    }
}

private struct GitLocationSection: View {
    @Bindable var model: GitSettingsModel

    var body: some View {
        Section("git の場所") {
            LabeledContent("使用中") {
                if let path = model.effectivePath {
                    Text(path).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        .accessibilityIdentifier("settings-git-effective-path")
                } else {
                    Text(model.pathChecked ? tr("見つかりません") : tr("確認中…")).foregroundStyle(.secondary)
                }
            }
            LabeledContent("自動検出") {
                Text(model.detectedPath ?? tr("見つかりません"))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            TextField("手動で指定（空欄なら自動）", text: $model.pathInput)
                .onSubmit { Task { await model.applyPath() } }
                .accessibilityIdentifier("settings-git-path-input")
            HStack(spacing: 8) {
                Button("選択…") { Task { await model.chooseGitFile() } }
                    .accessibilityIdentifier("settings-git-choose")
                Button("適用") { Task { await model.applyPath() } }
                Button("自動に戻す") { Task { await model.resetPathToAutomatic() } }
            }
            if let problem = model.pathProblem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("settings-git-path-problem")
            }
        }
    }
}

private struct GitVersionSection: View {
    let model: GitSettingsModel

    var body: some View {
        Section("バージョン") {
            LabeledContent("git") {
                if let version = model.version {
                    StatusLabel(ok: version.isSupported, text: SettingsSupport.versionText(version))
                        .accessibilityIdentifier("settings-git-version")
                } else if let error = model.versionError {
                    Text(error).foregroundStyle(.orange).textSelection(.enabled)
                } else {
                    Text(model.isLoading ? tr("確認中…") : tr("不明")).foregroundStyle(.secondary)
                }
            }
            if let notice = model.versionNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            LabeledContent("Git LFS") {
                if let text = model.lfsText {
                    StatusLabel(ok: model.lfsAvailable, text: text)
                } else {
                    Text(model.isLoading ? tr("確認中…") : tr("不明")).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct GitUserSection: View {
    @Bindable var model: GitSettingsModel

    var body: some View {
        Section("利用者の設定（全体 = global）") {
            if let error = model.settingsError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings-git-settings-error")
            }
            TextField("user.name", text: $model.form.userName)
                .accessibilityIdentifier("settings-git-user-name")
            TextField("user.email", text: $model.form.userEmail)
                .accessibilityIdentifier("settings-git-user-email")
            TextField("init.defaultBranch", text: $model.form.defaultBranch)
                .accessibilityIdentifier("settings-git-default-branch")
            Picker("pull.rebase", selection: $model.form.pullRebase) {
                Text("未設定").tag(PullRebaseChoice.unset)
                Text("merge").tag(PullRebaseChoice.merge)
                Text("rebase").tag(PullRebaseChoice.rebase)
                if model.form.pullRebase == .other {
                    Text("その他（変更しない）").tag(PullRebaseChoice.other)
                }
            }
            .accessibilityIdentifier("settings-git-pull-rebase")
            Picker("core.autocrlf", selection: $model.form.autoCRLF) {
                Text("未設定").tag(AutoCRLFChoice.unset)
                Text("true").tag(AutoCRLFChoice.enabled)
                Text("false").tag(AutoCRLFChoice.disabled)
                Text("input").tag(AutoCRLFChoice.input)
            }
            .accessibilityIdentifier("settings-git-autocrlf")
            Text("空欄にして保存すると、その項目は設定から削除されます。ここに無い項目（署名鍵など）は変わりません。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let problem = model.formProblem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                Button("保存") { Task { await model.saveSettings() } }
                    .disabled(!model.hasChanges || model.formProblem != nil || model.isSaving)
                    .accessibilityIdentifier("settings-git-save")
                Button("元に戻す") { model.revertForm() }
                    .disabled(!model.hasChanges || model.isSaving)
                    .accessibilityIdentifier("settings-git-revert")
            }
            if let message = model.saveMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings-git-save-message")
            }
        }
    }
}
