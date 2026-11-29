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
                onCompare: { base, target in
                    // 2 つのコミットの差分を見せる画面はまだ無いので、求められたことをログに残すだけにする。
                    Log.host.notice(
                        "revision-graph compare requested: \(base, privacy: .public)..\(target, privacy: .public)"
                    )
                },
                onShowLog: { [weak self] revision in
                    // 履歴画面は開くときに範囲を指定できないので、リポジトリ全体の履歴を開く。
                    Log.host.notice("revision-graph log requested: \(revision, privacy: .public)")
                    self?.showLog(for: request)
                },
                onBrowse: { [weak self] hash in
                    self?.showRepoBrowser(root: root, runner: runner, revision: hash, request: request)
                }
            )
        }
        Log.host.notice("revision-graph window opened")
    }

    func showRepoBrowser(for request: ActionRequest) {
        guard let context = repositoryContext(for: request) else { return }
        showRepoBrowser(root: context.root, runner: context.runner, revision: "HEAD", request: request)
    }

    /// - Parameter revision: 最初に開く参照。リビジョングラフから開くときは節点のハッシュ。
    private func showRepoBrowser(root: String, runner: GitRunner, revision: String, request: ActionRequest) {
        let name = (root as NSString).lastPathComponent
        let model = RepoBrowserWindowModel(root: root, runner: runner, revision: revision)
        let title = revision == "HEAD" ? "Repository Browser — \(name)" : "Repository Browser \(String(revision.prefix(8))) — \(name)"
        dialogs.show(
            key: "repo-browser:\(root):\(revision)", title: title,
            size: NSSize(width: 980, height: 640), minSize: NSSize(width: 640, height: 400)
        ) { _ in
            RepoBrowserWindowView(
                model: model,
                onShowHistory: { [weak self] path in
                    // 履歴画面はファイルで絞り込めないので、リポジトリ全体の履歴を開く。
                    Log.host.notice("repo-browser history requested: \(path, privacy: .public)")
                    self?.showLog(for: request)
                },
                onBlame: { [weak self] path, commit in
                    // Blame 画面は作業ツリーのファイルから始まる（コミットを指定して開けない）。
                    Log.host.notice("repo-browser blame requested at \(commit, privacy: .public)")
                    let absolute = (root as NSString).appendingPathComponent(path)
                    self?.showBlame(for: ActionRequest(
                        name: MenuAction.blame.rawValue, targetPath: root, selectedPaths: [absolute]
                    ))
                }
            )
        }
        Log.host.notice("repo-browser window opened")
    }
}
