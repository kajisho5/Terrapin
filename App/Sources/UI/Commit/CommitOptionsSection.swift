import SwiftUI
import TerrapinCore

/// Commit 画面の「詳細」: コミットのオプション（Sign-off、署名、作者、作者の日時、空のコミット、フックを飛ばす）。
struct CommitOptionsSection: View {
    @Bindable var model: CommitWindowModel

    var body: some View {
        DisclosureGroup(isExpanded: $model.showsDetails) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 18) {
                    Toggle("Sign-off を付ける（--signoff）", isOn: $model.signOff)
                        .accessibilityIdentifier("commit-signoff")
                    Toggle("空のコミットを許可（--allow-empty）", isOn: $model.allowEmpty)
                        .accessibilityIdentifier("commit-allow-empty")
                    Toggle("フックを飛ばす（--no-verify）", isOn: $model.noVerify)
                        .help("pre-commit・commit-msg フックを実行しません")
                        .accessibilityIdentifier("commit-no-verify")
                }
                HStack(spacing: 10) {
                    Toggle("署名する（-S）", isOn: $model.sign)
                        .help("GPG か SSH のどちらで署名するかは、git の設定（gpg.format）に従います")
                        .accessibilityIdentifier("commit-sign")
                        .frame(width: 170, alignment: .leading)
                    TextField("鍵（空欄なら git の設定 user.signingKey）", text: $model.signingKey)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 300)
                        .disabled(!model.sign)
                        .accessibilityIdentifier("commit-signing-key")
                }
                HStack(spacing: 10) {
                    Toggle("作者を指定", isOn: $model.overridesAuthor)
                        .accessibilityIdentifier("commit-author-toggle")
                        .frame(width: 170, alignment: .leading)
                    TextField("名前 <メール>", text: $model.authorText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 300)
                        .disabled(!model.overridesAuthor)
                        .accessibilityIdentifier("commit-author")
                }
                HStack(spacing: 10) {
                    Toggle("作者の日時を指定", isOn: $model.overridesAuthorDate)
                        .accessibilityIdentifier("commit-author-date-toggle")
                        .frame(width: 170, alignment: .leading)
                    DatePicker(tr("作者の日時"), selection: $model.authorDate, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .fixedSize()
                        .disabled(!model.overridesAuthorDate)
                        .accessibilityIdentifier("commit-author-date")
                    Text("この Mac の時間帯で記録します")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                Text("詳細")
                if !model.showsDetails && model.hasCustomOptions {
                    Text("オプションを指定しています")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        // 子の部品（Sign-off など）の識別子を残す。これが無いと、まとまりの識別子が子に上書きされ、
        // 画面テストから commit-signoff などが見つからなかった（PR #112 の実行 47085378876）。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commit-options")
    }
}
