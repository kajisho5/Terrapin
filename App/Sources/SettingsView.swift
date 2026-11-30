import SwiftUI

/// 設定画面。項目が増えても探しやすいよう、タブで分ける。
struct SettingsView: View {
    let model: SettingsModel

    var body: some View {
        TabView {
            GeneralSettingsTab(model: model)
                .tabItem { Label("一般", systemImage: "gearshape") }
            FoldersSettingsTab(model: model)
                .tabItem { Label("フォルダ", systemImage: "folder") }
            BadgeSettingsTab(model: model)
                .tabItem { Label("バッジ", systemImage: "tag") }
            GitSettingsTab(model: model.git)
                .tabItem { Label("Git", systemImage: "arrow.triangle.branch") }
            HooksSettingsTab(model: model.hooks, gitHooks: model.gitHooks)
                .tabItem { Label("フック", systemImage: "terminal") }
            FSMonitorSettingsTab(model: model.fsMonitor, maintenance: model.maintenance)
                .tabItem { Label("高速化", systemImage: "hare") }
        }
        .frame(minWidth: 560, minHeight: 440)
    }
}

/// 状態を「チェック + 文字」か「注意 + 文字」で示す 1 行。
struct StatusLabel: View {
    let ok: Bool
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
            Text(text)
        }
    }
}
