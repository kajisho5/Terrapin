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
                LogCommitInfoView(commit: commit, model: model)
                    .frame(minHeight: 80, idealHeight: 190)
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

/// ハッシュ・作者（とコミッター）・日時・親・含まれるブランチとタグ・メッセージ全文。文字はどれも選択してコピーできる。
struct LogCommitInfoView: View {
    let commit: Commit
    @Bindable var model: LogWindowModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                infoLine(label: "Commit", value: commit.hash, monospaced: true)
                infoLine(label: tr("作者"), value: person(commit.authorName, commit.authorEmail), monospaced: false)
                infoLine(label: tr("日時"), value: LogDisplay.fullDate(commit.authorDate), monospaced: false)
                if let detail = model.commitDetail {
                    if LogDisplay.committerDiffers(commit, detail) {
                        infoLine(label: tr("コミッター"), value: person(detail.committerName, detail.committerEmail), monospaced: false)
                            .accessibilityIdentifier("log-detail-committer")
                    }
                    if LogDisplay.commitDateDiffers(commit, detail) {
                        infoLine(label: tr("コミット日時"), value: LogDisplay.fullDate(detail.committerDate), monospaced: false)
                            .accessibilityIdentifier("log-detail-commit-date")
                    }
                }
                parentsLine
                childrenLine
                if let notice = model.jumpNotice {
                    Text(notice)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, Self.labelWidth + 8)
                }
                containmentLine
                Divider()
                Text(model.commitDetail?.message ?? LogDisplay.fullMessage(commit))
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("log-detail-message")
            }
            .padding(12)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    static let labelWidth: CGFloat = 72

    private func person(_ name: String, _ email: String) -> String {
        email.isEmpty ? name : name + " <" + email + ">"
    }

    private func infoLine(label: String, value: String, monospaced: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            fieldLabel(label)
            // 欄が狭いときは 2 行に折り返す（下段の左が最小幅でも、ハッシュ・作者・日時が省略されずに読めるように）。
            Text(value)
                .font(monospaced ? Theme.monospaced : .system(size: 12))
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(width: Self.labelWidth, alignment: .leading)
    }

    /// 親。押すとそのコミットへ移る（まだ読み込んでいなければ続きを読む）。
    @ViewBuilder
    private var parentsLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            fieldLabel(tr("親"))
            if commit.parents.isEmpty {
                Text("なし（最初のコミット）")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(commit.parents, id: \.self) { parent in
                    Button(HistoryDisplay.shortHash(parent)) { model.jump(to: parent) }
                        .buttonStyle(.plain)
                        .font(Theme.monospaced)
                        .foregroundStyle(Color.accentColor)
                        .help(tr("このコミットへ移動: \(parent)"))
                        .accessibilityIdentifier("log-detail-parent")
                }
                if model.isJumping {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
    }

    /// 子（このコミットを親に持つコミット）。表示中の範囲（読み込み済みの行）の中だけから探し、git は動かさない。
    /// 押すとそのコミットへ移る。
    @ViewBuilder
    private var childrenLine: some View {
        let children = model.children(of: commit.hash)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            fieldLabel(tr("子"))
            if children.isEmpty {
                Text("表示中の範囲に子のコミットはありません")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("log-detail-no-child")
            } else {
                ForEach(children, id: \.hash) { child in
                    Button(child.shortHash) { model.jump(to: child.hash) }
                        .buttonStyle(.plain)
                        .font(Theme.monospaced)
                        .foregroundStyle(Color.accentColor)
                        .help(tr("このコミットへ移動: \(child.hash)") + "\n" + child.subject)
                        .accessibilityIdentifier("log-detail-child-\(child.hash)")
                }
            }
        }
    }

    /// 含まれるブランチとタグ。調べるのに時間がかかることがあるので、ボタンを押したときだけ読む。
    @ViewBuilder
    private var containmentLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            fieldLabel(tr("含む参照"))
            if let containment = model.containment {
                if containment.isEmpty {
                    Text("どのブランチ・タグにも含まれていません。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    Text(containmentText(containment))
                        .font(.system(size: 12))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("log-detail-containment")
                }
            } else if model.isLoadingContainment {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("ブランチとタグを調べる") { model.loadContainment() }
                    .controlSize(.small)
                    .help("このコミットを含むブランチとタグを調べます（参照が多いと時間がかかります）。")
                    .accessibilityIdentifier("log-detail-load-containment")
            }
        }
        if let error = model.containmentErrorText {
            Text(error)
                .font(Theme.monospaced)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .padding(.leading, Self.labelWidth + 8)
        }
    }

    private func containmentText(_ containment: CommitContainment) -> String {
        var lines: [String] = []
        if !containment.localBranches.isEmpty { lines.append(tr("ブランチ: ") + containment.localBranches.joined(separator: ", ")) }
        if !containment.remoteBranches.isEmpty { lines.append(tr("リモート: ") + containment.remoteBranches.joined(separator: ", ")) }
        if !containment.tags.isEmpty { lines.append(tr("タグ: ") + containment.tags.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }
}

/// 選択中のコミットで変更されたファイル。
struct LogChangedFileList: View {
    @Bindable var model: LogWindowModel

    /// ファイルのショートカットメニュー。リモート（origin）での、このコミットのファイルのページ。
    /// ホスティングの種類が分からないリモートと、このコミットで消したファイルでは出さない（空のメニューは開かない）。
    @ViewBuilder
    private func fileMenu(_ file: ChangedFile) -> some View {
        if let url = model.remoteFileURL(file) {
            Button("リモートでファイルを開く") { model.openRemotePage(url) }
                .accessibilityIdentifier("log-file-menu-open-remote")
            Button("ファイルのリンクをコピー") { model.copyRemoteLink(url) }
                .accessibilityIdentifier("log-file-menu-copy-remote-link")
        }
    }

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
                    .contextMenu { fileMenu(file) }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("log-changed-file-\(file.path)")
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
        case .added: return tr("追加", context: "状態")
        case .modified: return tr("変更")
        case .deleted: return tr("削除", context: "状態")
        case .renamed: return tr("名前の変更")
        case .copied: return tr("コピー", context: "状態")
        case .typeChanged: return tr("種類の変更")
        }
    }
}
