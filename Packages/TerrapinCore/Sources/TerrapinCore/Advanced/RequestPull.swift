import Foundation

/// プルリクエストの依頼文（`git request-pull`）の画面に最初に入れておく値。
public struct RequestPullDefaults: Equatable, Sendable {
    /// 現在のブランチ。ブランチ上にいない（detached）ときは nil。
    public let currentBranch: String?
    /// 現在のブランチの上流（`origin/main` など）。設定されていなければ nil。
    public let upstream: String?
    /// 現在の HEAD と上流のマージベース（完全なハッシュ）。上流が無い、または共通の祖先が無いときは nil。
    public let mergeBase: String?
    /// リモートの一覧（設定ファイルに書かれた順）。
    public let remotes: [HistoryOperations.Remote]

    public init(currentBranch: String?, upstream: String?, mergeBase: String?, remotes: [HistoryOperations.Remote]) {
        self.currentBranch = currentBranch
        self.upstream = upstream
        self.mergeBase = mergeBase
        self.remotes = remotes
    }

    /// 終点の既定。現在のブランチ、ブランチ上にいなければ HEAD。
    public var defaultEnd: String { currentBranch ?? "HEAD" }

    /// 開始点の既定。上流とのマージベース。無ければ空（利用者に入れてもらう）。
    public var defaultStart: String { mergeBase ?? "" }

    /// URL の既定として選ぶリモート。上流のリモート、無ければ origin、無ければ最初のリモート。無ければ nil。
    public var defaultRemote: HistoryOperations.Remote? {
        Self.chooseRemote(remotes, upstream: upstream)
    }

    /// 上流の名前（`origin/main`）から、そのリモートを選ぶ。リモート名に `/` が入ることがあるので、
    /// いちばん長く一致するものを選ぶ。
    public static func chooseRemote(
        _ remotes: [HistoryOperations.Remote], upstream: String?
    ) -> HistoryOperations.Remote? {
        if let upstream {
            let matches = remotes.filter { upstream.hasPrefix($0.name + "/") }
            if let best = matches.max(by: { $0.name.count < $1.name.count }) { return best }
        }
        return remotes.first(where: { $0.name == "origin" }) ?? remotes.first
    }

    /// 保存するときのファイル名の候補（`request-pull-feature-cart.txt`）。`/` は `-` にする。
    public static func suggestedFileName(end: String) -> String {
        let trimmed = end.trimmingCharacters(in: .whitespaces)
        let name = trimmed.isEmpty ? "HEAD" : trimmed
        return "request-pull-" + name.replacingOccurrences(of: "/", with: "-") + ".txt"
    }
}

/// プルリクエストの依頼文を作るための読み込みと実行。依頼文そのものは `PatchService.requestPull` が作る。
public struct RequestPullService: Sendable {
    private let runner: GitRunner
    private let root: String

    public init(runner: GitRunner, root: String) {
        self.runner = runner
        self.root = root
    }

    /// 画面の既定値を読む。
    public func loadDefaults() async throws -> RequestPullDefaults {
        let branches = try await LogService(runner: runner).branches(root: root)
        let upstream = branches.local.first(where: { $0.isCurrent })?.upstream
        let remotes = try await HistoryOperations(root: root, runner: runner).remotes()
        var mergeBase: String?
        if let upstream {
            mergeBase = try await self.mergeBase("HEAD", upstream)
        }
        return RequestPullDefaults(
            currentBranch: branches.current, upstream: upstream, mergeBase: mergeBase, remotes: remotes
        )
    }

    /// 2 つのコミットのマージベース。共通の祖先が無いときは nil（`git merge-base` は終了コード 1 を返す）。
    /// それ以外の失敗（参照が無いなど）は `GitError` のまま投げる。
    public func mergeBase(_ first: String, _ second: String) async throws -> String? {
        let left = try ToolsSupport.requireRevision(first, label: tr("比べるコミット"))
        let right = try ToolsSupport.requireRevision(second, label: tr("比べるコミット"))
        do {
            let result = try await runner.run(["merge-base", left, right], in: root, readOnly: true)
            let hash = ToolsSupport.trimmed(result.stdout)
            return hash.isEmpty ? nil : hash
        } catch let error as GitError where error.exitCode == 1 && error.kind != .launchFailed && error.stderr.isEmpty {
            return nil
        }
    }

    /// 依頼文を作る。終点がその URL に公開済みでないと git が失敗する（標準エラーに理由が出る）。
    public func generate(start: String, url: String, end: String) async throws -> String {
        try await PatchService(runner: runner).requestPull(
            root: root,
            start: start.trimmingCharacters(in: .whitespaces),
            url: url.trimmingCharacters(in: .whitespaces),
            end: end.trimmingCharacters(in: .whitespaces)
        )
    }
}
