import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// 履歴画面のショートカットメニューから開く、コミットを指定した小さな操作。
enum LogCommitActions {
    /// 名前を聞いて、そのコミットを起点にブランチを作る（作ったブランチには切り替えない）。
    /// 書き込みは `queue` を通す。
    /// - Parameter onCreated: 作れたときに呼ぶ（履歴の読み直しなど）。
    @MainActor
    static func createBranch(
        at commit: Commit, root: String, runner: GitRunner, queue: RepositoryQueue, onCreated: @escaping () -> Void
    ) async {
        let existing: [String]
        do {
            existing = try await LogService(runner: runner).branches(root: root).local.map(\.name)
        } catch {
            HistoryAlerts.showError(title: tr("ブランチの一覧を読めませんでした"), text: CommitWindowModel.describe(error))
            return
        }
        var message = tr("コミット \(commit.shortHash)「\(commit.subject)」を起点に、新しいブランチを作ります。作ったブランチには切り替えません。")
        var initial = ""
        var name: String?
        while name == nil {
            guard let entered = RefPrompts.askText(
                title: tr("このコミットからブランチを作成"), message: message, initial: initial, actionTitle: "Create"
            ) else { return }
            if let problem = RefNameValidator.problem(entered, kind: .branch, existing: existing) {
                // だめな理由を添えて、入力した名前のまま聞き直す。
                message = problem.message
                initial = entered
            } else {
                name = entered
            }
        }
        guard let branchName = name else { return }
        let operations = RepositoryOperations(runner: runner, root: root)
        let hash = commit.hash
        do {
            try await queue.write(root: root) {
                try await operations.createBranch(name: branchName, from: hash, switchTo: false)
            }
            Log.host.notice("branch created from log")
            onCreated()
        } catch {
            Log.host.error("create branch from log failed")
            HistoryAlerts.showError(title: tr("ブランチを作成できませんでした"), text: CommitWindowModel.describe(error))
        }
    }
}

/// あるコミットと作業ツリーの差分の画面の状態。
@Observable
final class LogWorkingTreeDiffModel {
    private(set) var diffs: [FileDiff] = []
    private(set) var isLoading = false
    private(set) var errorText: String?
    var selection: String?
    var mode: DiffMode = .unified

    let root: String
    let commit: Commit
    private let service: LogService

    init(root: String, runner: GitRunner, commit: Commit) {
        self.root = root
        self.commit = commit
        self.service = LogService(runner: runner)
    }

    var selectedDiff: FileDiff? {
        diffs.first { $0.path == selection }
    }

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        do {
            diffs = try await service.workingTreeDiff(root: root, commit: commit.hash)
            if selection == nil || !diffs.contains(where: { $0.path == selection }) { selection = diffs.first?.path }
        } catch {
            diffs = []
            errorText = LogWindowModel.message(for: error)
        }
        isLoading = false
    }
}

/// 「作業ツリーと比較」の画面。左にファイル、右にそのファイルの差分（コミットから作業ツリーへの変更）。
struct LogWorkingTreeDiffView: View {
    @Bindable var model: LogWorkingTreeDiffModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .task { await model.load() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("\(model.commit.shortHash) と作業ツリーの比較"))
                    .font(.system(size: 14, weight: .semibold))
                Text("コミットしていない変更（ステージ済みと未ステージ）も含みます。未追跡のファイルは含みません。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isLoading {
                ProgressView().controlSize(.small)
            }
            Button {
                Task { await model.load() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("読み直す")
            .disabled(model.isLoading)
            .accessibilityIdentifier("log-worktree-diff-reload")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        if let errorText = model.errorText {
            ErrorTextView(text: errorText)
        } else if model.isLoading && model.diffs.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.diffs.isEmpty {
            Text("作業ツリーはこのコミットと同じです。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HSplitView {
                List(model.diffs, id: \.path, selection: $model.selection) { diff in
                    Text(diff.path)
                        .font(Theme.monospaced)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .listStyle(.plain)
                .frame(minWidth: 200, idealWidth: 260)
                .accessibilityIdentifier("log-worktree-diff-files")
                VStack(spacing: 0) {
                    DiffHeaderBar(path: model.selection, mode: $model.mode)
                    Divider()
                    DiffContentView(file: model.selectedDiff, mode: model.mode)
                }
                .frame(minWidth: 320)
            }
        }
    }
}
