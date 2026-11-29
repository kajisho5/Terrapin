import Observation
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 単体の差分画面（右クリックの「Diff」、コミット 1 件、2 つのコミットの比較で使う）。
@Observable
final class DiffWindowModel {
    struct Item: Identifiable, Equatable {
        let id: String          // リポジトリの最上位からの相対パス
        var diff: FileDiff?
    }

    private(set) var items: [Item] = []
    private(set) var isLoading = true
    private(set) var errorText: String?
    var selection: String?
    var mode: DiffMode = .unified

    let root: String
    private let relativePaths: [String]
    private let service: DiffService

    /// 見せるコミット。nil のときは、作業ツリーと HEAD の差分を見せる。
    private let commit: String?
    /// 比べる 2 つのコミット。あるときは `commit` より優先して、その間の差分を見せる。
    private let comparison: (base: String, target: String)?

    /// 選んだファイルについて、作業ツリーと HEAD の差分を見せる。
    init(root: String, relativePaths: [String], runner: GitRunner) {
        self.root = root
        self.relativePaths = relativePaths
        self.commit = nil
        self.comparison = nil
        self.service = DiffService(runner: runner)
    }

    /// コミット 1 件で変わった内容を見せる。
    init(root: String, commit: String, runner: GitRunner) {
        self.root = root
        self.relativePaths = []
        self.commit = commit
        self.comparison = nil
        self.service = DiffService(runner: runner)
    }

    /// 2 つのコミット（または参照）の間の差分を、`base` から `target` への変更として見せる。
    init(root: String, base: String, target: String, runner: GitRunner) {
        self.root = root
        self.relativePaths = []
        self.commit = nil
        self.comparison = (base, target)
        self.service = DiffService(runner: runner)
    }

    /// 2 つのコミットを比べているか。
    var isComparison: Bool { comparison != nil }

    var selectedDiff: FileDiff? {
        items.first { $0.id == selection }?.diff
    }

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        var loaded: [Item] = []
        do {
            let revisionDiffs: [FileDiff]?
            if let comparison {
                revisionDiffs = try await service.compareDiff(root: root, base: comparison.base, target: comparison.target)
            } else if let commit {
                revisionDiffs = try await service.commitDiff(root: root, commit: commit)
            } else {
                revisionDiffs = nil
            }
            if let revisionDiffs {
                loaded = revisionDiffs.map { Item(id: $0.path, diff: $0) }
                items = loaded
                if selection == nil || !loaded.contains(where: { $0.id == selection }) { selection = loaded.first?.id }
                isLoading = false
                return
            }
            // どのファイルが未追跡かを先に調べる（未追跡は git の差分に出ないため、直接読んで見せる）。
            let snapshot = try await StatusService(runner: service.runner).snapshot(root: root)
            for path in relativePaths {
                if snapshot.badge(forRelativePath: path) == .untracked {
                    loaded.append(Item(id: path, diff: try await service.untrackedDiff(root: root, path: path)))
                } else {
                    let diffs = try await service.diffAgainstHead(root: root, path: path)
                    if diffs.isEmpty {
                        loaded.append(Item(id: path, diff: FileDiff(oldPath: path, newPath: path, kind: .modified)))
                    } else {
                        loaded.append(contentsOf: diffs.map { Item(id: $0.path, diff: $0) })
                    }
                }
            }
        } catch let error as GitError {
            errorText = error.stderr.isEmpty ? "git の実行に失敗しました（終了コード \(error.exitCode)）。" : error.stderr
        } catch {
            errorText = String(describing: error)
        }
        items = loaded
        if selection == nil || !loaded.contains(where: { $0.id == selection }) { selection = loaded.first?.id }
        isLoading = false
    }
}

struct DiffWindowView: View {
    @Bindable var model: DiffWindowModel

    var body: some View {
        VStack(spacing: 0) {
            DiffHeaderBar(path: model.selection, mode: $model.mode)
            Divider()
            if let errorText = model.errorText {
                ErrorTextView(text: errorText)
            } else if model.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.isComparison && model.items.isEmpty {
                Text("2 つのコミットの間に差分はありません。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    if model.items.count > 1 {
                        List(model.items, selection: $model.selection) { item in
                            Text(item.id)
                                .font(Theme.monospaced)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .frame(width: 260)
                        Divider()
                    }
                    DiffContentView(file: model.selectedDiff, mode: model.mode)
                }
            }
        }
        .task { await model.load() }
    }
}

/// git の出力などを、選択・コピーできる形でそのまま見せる。
struct ErrorTextView: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(Theme.monospaced)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
