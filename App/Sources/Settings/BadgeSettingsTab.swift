import SwiftUI

/// 「バッジ」タブ: Finder に出すバッジの扱い。
struct BadgeSettingsTab: View {
    let model: SettingsModel

    var body: some View {
        Form {
            Section("バッジ") {
                Toggle("未追跡ファイルがあるフォルダにも「未追跡」を表示", isOn: Binding(
                    get: { model.propagateUntracked },
                    set: { model.setPropagateUntracked($0) }
                ))
                .accessibilityIdentifier("settings-propagate-untracked")
                Toggle("無視されたファイルのバッジを表示する", isOn: Binding(
                    get: { model.showIgnoredBadge },
                    set: { model.setShowIgnoredBadge($0) }
                ))
                .accessibilityIdentifier("settings-show-ignored-badge")
                Text("オフにすると、.gitignore で無視されているファイルにはバッジを付けません。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
