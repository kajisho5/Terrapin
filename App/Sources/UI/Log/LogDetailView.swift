import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 下段の左側: 選択中のコミットの詳細と変更ファイル一覧。
struct LogCommitDetailView: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        if let errorText = model.detailErrorText {
            ErrorTextView(text: errorText)
        } else if let commit = model.selectedCommit {
            VSplitView {
                LogCommitInfoView(commit: commit)
                    .frame(minHeight: 80, idealHeight: 150)
                LogChangedFileList(model: model)
                    .frame(minHeight: 80)
            }
        } else {
            Text("コミットを選ぶと、ここに詳細が表示されます。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// ハッシュ・作者・日時・メッセージ全文。どれも選択してコピーできる。
struct LogCommitInfoView: View {
    let commit: Commit

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                infoLine(label: "Commit", value: commit.hash, monospaced: true)
                infoLine(label: "作者", value: commit.authorName + " <" + commit.authorEmail + ">", monospaced: false)
                infoLine(label: "日時", value: LogDisplay.fullDate(commit.authorDate), monospaced: false)
                Divider()
                Text(LogDisplay.fullMessage(commit))
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func infoLine(label: String, value: String, monospaced: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            Text(value)
                .font(monospaced ? Theme.monospaced : .system(size: 12))
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// 選択中のコミットで変更されたファイル。
struct LogChangedFileList: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        if model.isLoadingDetail && model.changedFiles.isEmpty {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.changedFiles.isEmpty {
            Text("変更されたファイルはありません。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(model.changedFiles, id: \.path, selection: $model.selectedFilePath) { file in
                LogChangedFileRow(file: file)
            }
            .listStyle(.plain)
        }
    }
}

struct LogChangedFileRow: View {
    let file: ChangedFile

    var body: some View {
        HStack(spacing: 8) {
            Text(LogDisplay.statusMark(file.status))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.white)
                .frame(width: 16, height: 16)
                .background(statusColor, in: RoundedRectangle(cornerRadius: 3))
                .help(statusHelp)
            Text(pathText)
                .font(Theme.monospaced)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var pathText: String {
        if let original = file.originalPath {
            return original + " → " + file.path
        }
        return file.path
    }

    private var statusColor: Color {
        switch file.status {
        case .added: return Theme.badgeColor(.added)
        case .modified: return Theme.badgeColor(.modified)
        case .deleted: return Theme.badgeColor(.conflict)
        case .renamed, .copied: return Color(nsColor: .systemPurple)
        case .typeChanged: return Theme.badgeColor(.untracked)
        }
    }

    private var statusHelp: String {
        switch file.status {
        case .added: return "追加"
        case .modified: return "変更"
        case .deleted: return "削除"
        case .renamed: return "名前の変更"
        case .copied: return "コピー"
        case .typeChanged: return "種類の変更"
        }
    }
}
