import AppKit
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 履歴の全体図（Revision Graph）と、コミットのファイルを見る画面（Repository Browser）を開く処理。
extension AppDelegate {
    func showRevisionGraph(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        let root = context.root
        let runner = context.runner
        let name = (root as NSString).lastPathComponent
        let model = RevisionGraphWindowModel(root: root, runner: runner)
        dialogs.show(
            key: "revision-graph:\(root)", title: "Revision Graph — \(name)",
            size: NSSize(width: 1000, height: 680), minSize: NSSize(width: 680, height: 420)
        ) { _ in
            RevisionGraphWindowView(
                model: model,
                onShowCommit: { [weak self] hash in
                    self?.showCommitDiff(root: root, runner: runner, commit: hash)
                },
                onCompare: { [weak self] base, target in
                    self?.showCompareDiff(root: root, runner: runner, base: base, target: target)
                },
                onShowLog: { [weak self] revision in
                    // 選んだ節点（参照があればその参照、無ければハッシュ）を起点に履歴を開く。
                    self?.showLog(for: request, ref: revision)
                },
                onBrowse: { [weak self] hash in
                    self?.showRepoBrowser(root: root, runner: runner, revision: hash, request: request)
                },
                onSwitch: { [weak self] hash in
                    // 切り替えの確認と、未コミットの変更があったときの案内は Switch / Checkout 画面に任せる。
                    self?.showSwitch(for: request, commit: hash)
                },
                onSwitchRef: { [weak self] choice in
                    // 節に付いたブランチへの切り替え。確認と案内は、同じく Switch / Checkout 画面に任せる。
                    self?.showSwitch(for: request, ref: choice.switchItemID)
                },
                onCreateBranch: { [weak self, weak model] commit in
                    guard let queue = self?.writeQueue else { return }
                    Task { @MainActor in
                        await LogCommitActions.createBranch(
                            at: commit, root: root, runner: runner, queue: queue,
                            onCreated: { Task { await model?.load() } }
                        )
                    }
                }
            )
        }
        Log.host.notice("revision-graph window opened")
    }

    func showRepoBrowser(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        showRepoBrowser(root: context.root, runner: context.runner, revision: "HEAD", request: request)
    }

    /// - Parameter revision: 最初に開く参照。リビジョングラフや履歴画面から開くときはコミットのハッシュ。
    func showRepoBrowser(root: String, runner: GitRunner, revision: String, request: ActionRequest) {
        let name = (root as NSString).lastPathComponent
        let model = RepoBrowserWindowModel(root: root, runner: runner, revision: revision)
        let title = revision == "HEAD" ? "Repository Browser — \(name)" : "Repository Browser \(String(revision.prefix(8))) — \(name)"
        dialogs.show(
            key: "repo-browser:\(root):\(revision)", title: title,
            size: NSSize(width: 980, height: 640), minSize: NSSize(width: 640, height: 400)
        ) { _ in
            RepoBrowserWindowView(
                model: model,
                onShowHistory: { [weak self] path, isFolder in
                    // 表示中の参照を起点に、そのファイル（フォルダ）の履歴を開く。HEAD は現在のブランチとして開く。
                    let shown = model.shownRevision
                    self?.showLog(
                        for: request, ref: shown == "HEAD" ? nil : shown,
                        pathFilter: LogPathFilter(path: path, isFolder: isFolder)
                    )
                },
                onBlame: { [weak self] path, commit in
                    // 表示中のコミットの中身で調べる（作業ツリーに無いファイルでも開ける）。
                    self?.showBlame(root: root, runner: runner, path: path, revision: commit)
                }
            )
        }
        Log.host.notice("repo-browser window opened")
    }
}
