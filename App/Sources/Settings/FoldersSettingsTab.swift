import SwiftUI

/// 「フォルダ」タブ: 監視フォルダの一覧と追加・削除。
struct FoldersSettingsTab: View {
    let model: SettingsModel

    var body: some View {
        Form {
            Section("監視フォルダ") {
                if model.folders.isEmpty {
                    Text("まだありません。バッジを表示したいフォルダを追加してください。")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.folders, id: \.self) { path in
                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(path)
                        Spacer(minLength: 8)
                        Button {
                            model.remove(path)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("監視をやめる")
                    }
                }
                Button("フォルダを追加…") { model.addFolder() }
                if let message = model.message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
    }
}
