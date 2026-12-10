import Foundation

// 合わせる前に、競合しそうかを調べる（Merge・Cherry-pick・Revert・Rebase の画面に 1 行出す）。
//
// 根拠（git の公式文書。https://git-scm.com/docs/git-merge-tree 、2.52.0 の時点の内容）:
// - `git merge-tree --write-tree <branch1> <branch2>` は、マージを行うが、コミットを作らず、
//   作業ツリーと索引を読みも書きもしない（DESCRIPTION）。`git merge` と同じ仕組み（名前の変更の検出、
//   複数のマージの基点の扱いなど）を使う。
// - 終了コード: 競合なし 0、競合あり 1、それ以外は失敗で出力は決まっていない（EXIT STATUS）。
// - 出力: 1 行目（`-z` では NUL まで）が結果の木のハッシュ。競合したときは続いて「Conflicted file info」。
//   `--name-only` でファイルの名前だけ（同じ名前は 1 回だけ）、`-z` で引用符を付けずに NUL で区切る。
//   `--no-messages` で説明の文（人が読む用。機械で読まない）を出さない（OUTPUT・OPTIONS）。
// - 「Conflicted file info」が空でも、終了コードが 1 なら競合（ディレクトリの名前の変更の競合など）。
//   名前の一覧から競合の種類を推し量らない（MISTAKES TO AVOID）。
// - `--merge-base=<コミット>`: マージの基点を自分で指定する。Cherry-pick と Revert はこれで模せる
//   （Cherry-pick は「そのコミットの親」を基点に、Revert は「そのコミット自身」を基点にして親の側を合わせる）。
// - 木やブロブはオブジェクトとして書き込まれる（`--quiet` の説明が「ほとんどのオブジェクトを書かずに済む」と
//   書いているのが裏返しの根拠。手元の git 2.43.0 でも `.git/objects` が増えることを確かめた）。
//   参照（ブランチ・HEAD）は動かさないので、どこからも指されないオブジェクトとして残り、`git gc` で消える。
//
// 導入のバージョン（Documentation/RelNotes）: `--write-tree` は 2.38.0、`--merge-base` は 2.40.0、`-X` は 2.43.0、
// 3 つとも木でよい（コミットでなくてよい）のは 2.45.0。2.45 より前は、木を相手に渡すと
// 「expected commit type」で終了コード 1 になる（手元の 2.43.0 で確かめた）。そのため、出力の先頭が
// 木のハッシュでなければ、終了コードが 1 でも「調べられなかった」と扱う。
//
// 何コミットも順に当てる操作（Cherry-pick の複数・Revert の複数・Rebase）は、1 つ当てた結果を次の
// 「自分の側」にする。2.45 より前の git でも動くよう、結果の木から `git commit-tree` で一時のコミットを作る
// （これもオブジェクトを書くだけで、参照は動かさない）。最初に競合したところで止める。その先は、
// 利用者がどう解決するかで変わるので分からない。
//
// macOS 付属の git（Xcode のコマンドラインツール）: macOS 14 で 2.39.3（Apple Git-146。
// https://stacks.bitrise.io/stack_reports/osx-xcode-15.4.x/ ）、macOS 15 で 2.39.5（Apple の開発者フォーラム
// https://developer.apple.com/forums/thread/756581 ）。どちらも Merge は調べられるが、`--merge-base` の要る
// Cherry-pick・Revert・Rebase は調べられない（何も出さない）。
//
// 正確さの限界（見込みであって、実行の結果を約束しない）:
// - 作業ツリーと索引の未コミットの変更は含めない（merge-tree は読まない）。実行すると、それとぶつかって失敗しうる。
// - Rebase は、既定では上流にすでにある変更（同じパッチ）のコミットを飛ばすが、ここでは飛ばさずに当てる。
//   Squash・Fixup・Reword・Edit は、当てる変更が Pick と同じなので同じに扱う。
// - `.gitattributes` のマージドライバや改行コードの扱い（`core.autocrlf`・`text`・`eol`。作業ツリーとの間の
//   変換）が関わると、実際の操作と結果が違うことがある（**推測**。確かめていない）。
// - サブモジュールは、指しているコミットの食い違いだけを見る。Git LFS のファイルは中身ではなくポインタで比べる
//   （どちらも merge と同じ扱いのはずだが、**推測**。確かめていない）。
// - 名前の変更は `git merge` と同じ仕組みで検出する（文書の事実）。名前の変更を含む競合は、変えた後の名前で
//   出ることを確かめた（統合テスト）。

/// 試し合わせの結果。見込みであって、実行したときの結果を約束するものではない。
public enum MergePreview: Equatable, Sendable {
    /// 競合はなさそう。
    case clean
    /// 競合しそう。
    /// - paths: 競合しそうなファイル（git の出した順、重複なし）。空のこともある（名前に結び付かない競合）。
    /// - commit: 順に当てる操作で、最初に競合しそうなコミット（完全なハッシュ）。Merge は nil。
    case conflicts(paths: [String], commit: String?)
    /// 調べられなかった。画面には何も出さない（「なさそう」とも言わない）。
    case unavailable(MergePreviewUnavailable)
}

/// 調べられなかった理由（画面には出さない。ログとテストのため）。
public enum MergePreviewUnavailable: Equatable, Sendable {
    /// git が古く、必要な機能が無い。
    case gitTooOld(GitVersion, needed: GitVersion)
    /// git のバージョンが読めなかった。
    case unknownGitVersion
    /// この形の操作は模していない（親の無いコミット、親を指定していないマージコミットなど）。
    case unsupported
    /// git が 0・1 以外で終わった、または出力の形が文書どおりでなかった（`exitCode` は git の終了コード）。
    case failed(exitCode: Int32)
    /// 時間切れ。
    case timedOut
    /// 取り消された（相手を選び直したなど）。
    case cancelled
}

/// `git merge-tree --write-tree` で、作業ツリーと索引に触れずに試し合わせる。
///
/// 書き込みの順番待ち（`RepositoryQueue.write`）は通さない。参照・索引・作業ツリーを変えず、
/// 書くのは内容で名前の決まるオブジェクトだけ（同時に他の git が動いても壊れない）。監視は `.git/objects` を
/// 見ないので（`FSEventFilter`）、読み直しも起きない。
public struct MergePreviewService: Sendable {
    /// 既定の時間切れ（秒）。過ぎたら git を止めて `.unavailable(.timedOut)` を返す。
    public static let defaultTimeout: TimeInterval = 10

    public let root: String
    public let runner: GitRunner
    public let timeout: TimeInterval

    public init(root: String, runner: GitRunner, timeout: TimeInterval = defaultTimeout) {
        self.root = root
        self.runner = runner
        self.timeout = timeout
    }

    // MARK: - 操作ごとの入口

    /// 現在のブランチ（HEAD）に `ref` をマージしたら競合しそうか。
    /// - Parameter strategyOption: Merge に付ける戦略のオプション（`-X`）。merge-tree にも同じものを渡す（2.43 から。
    ///   それより前の git では調べない）。merge-tree は ort でしか合わせないので、ort 以外の戦略では呼ばない（呼び出し側）。
    public func merge(_ ref: String, strategyOption: HistoryOperations.MergeStrategyOption? = nil) async -> MergePreview {
        await guarded(needs: strategyOption == nil ? .mergeTreeWriteTree : .mergeTreeStrategyOption) {
            let head = try await resolveCommit("HEAD")
            let other = try await resolveCommit(ref)
            switch try await mergeTree(base: nil, ours: head, theirs: other, strategyOption: strategyOption) {
            case .clean: return .clean
            case .conflicted(let paths): return .conflicts(paths: paths, commit: nil)
            }
        }
    }

    /// `commits` をこの順に Cherry-pick したら競合しそうか（最初に競合しそうなところまで）。
    /// - Parameter mainline: マージコミットの基準にする親の番号（`-m`）。nil のときマージコミットは模さない。
    public func cherryPick(_ commits: [String], mainline: Int? = nil) async -> MergePreview {
        await guarded(needs: .mergeTreeMergeBase) {
            var steps: [Step] = []
            for commit in commits {
                let hash = try await resolveCommit(commit)
                let parent = try await parent(of: hash, mainline: mainline)
                // そのコミットの親から、そのコミットまでの変更を当てる。
                steps.append(Step(commit: hash, base: parent, theirs: hash))
            }
            return try await apply(steps, onto: try await resolveCommit("HEAD"))
        }
    }

    /// `commits` をこの順に Revert したら競合しそうか（最初に競合しそうなところまで）。
    public func revert(_ commits: [String], mainline: Int? = nil) async -> MergePreview {
        await guarded(needs: .mergeTreeMergeBase) {
            var steps: [Step] = []
            for commit in commits {
                let hash = try await resolveCommit(commit)
                let parent = try await parent(of: hash, mainline: mainline)
                // そのコミットから、その親までの変更（＝打ち消し）を当てる。
                steps.append(Step(commit: hash, base: hash, theirs: parent))
            }
            return try await apply(steps, onto: try await resolveCommit("HEAD"))
        }
    }

    /// `commits`（適用する順＝古い順）を `onto` の上に 1 つずつ載せ直したら競合しそうか（最初に競合しそうなところまで）。
    /// マージコミットは渡さない（Rebase の画面の一覧と同じく、マージは直線にして載せ直す前提）。
    public func rebase(onto: String, commits: [String]) async -> MergePreview {
        await guarded(needs: .mergeTreeMergeBase) {
            let base = try await resolveCommit(onto)
            var steps: [Step] = []
            for commit in commits {
                let hash = try await resolveCommit(commit)
                steps.append(Step(commit: hash, base: try await parent(of: hash, mainline: nil), theirs: hash))
            }
            return try await apply(steps, onto: base)
        }
    }

    // MARK: - 中身

    struct Step: Equatable {
        let commit: String
        let base: String
        let theirs: String
    }

    enum TreeResult: Equatable {
        case clean(tree: String)
        case conflicted(paths: [String])
    }

    /// 調べられなかったことを、理由とともに返すための内部のエラー。
    struct Unavailable: Error {
        let reason: MergePreviewUnavailable
    }

    /// バージョンを確かめ、時間切れと取り消しを付けて `body` を実行する。
    private func guarded(
        needs feature: GitFeature, _ body: @escaping @Sendable () async throws -> MergePreview
    ) async -> MergePreview {
        let timeout = self.timeout
        do {
            return try await withThrowingTaskGroup(of: MergePreview.self) { group in
                group.addTask {
                    let version = try await self.gitVersion()
                    guard version.supports(feature) else {
                        throw Unavailable(reason: .gitTooOld(version, needed: feature.minimumVersion))
                    }
                    return try await body()
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(max(timeout, 0) * 1_000_000_000))
                    throw Unavailable(reason: .timedOut)
                }
                // 先に終わった方を答えにし、残りを取り消す（git はそこで止められる）。
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw Unavailable(reason: .cancelled) }
                return first
            }
        } catch let unavailable as Unavailable {
            if Task.isCancelled { return .unavailable(.cancelled) }
            return .unavailable(unavailable.reason)
        } catch is CancellationError {
            return .unavailable(.cancelled)
        } catch let error as GitError {
            if Task.isCancelled { return .unavailable(.cancelled) }
            return .unavailable(.failed(exitCode: error.exitCode))
        } catch {
            if Task.isCancelled { return .unavailable(.cancelled) }
            return .unavailable(.failed(exitCode: -1))
        }
    }

    /// 順に当てる。最初に競合したところで止める。
    func apply(_ steps: [Step], onto start: String) async throws -> MergePreview {
        var ours = start
        for (index, step) in steps.enumerated() {
            switch try await mergeTree(base: step.base, ours: ours, theirs: step.theirs) {
            case .conflicted(let paths):
                return .conflicts(paths: paths, commit: step.commit)
            case .clean(let tree):
                // 最後の 1 つは次が無いので、一時のコミットを作らない。
                if index < steps.count - 1 {
                    ours = try await temporaryCommit(tree: tree, parent: ours)
                }
            }
        }
        return .clean
    }

    /// `git merge-tree --write-tree` を 1 回実行して読む。
    func mergeTree(
        base: String?, ours: String, theirs: String, strategyOption: HistoryOperations.MergeStrategyOption? = nil
    ) async throws -> TreeResult {
        var arguments = ["merge-tree", "--write-tree", "--name-only", "-z", "--no-messages"]
        if let base { arguments.append("--merge-base=" + base) }
        if let strategyOption { arguments += ["-X", strategyOption.argument] }
        // 渡すのは解決済みの完全なハッシュだけなので、オプションと取り違えられることはない。
        arguments += [ours, theirs]
        let result = try await runner.runStreaming(
            arguments, in: root, readOnly: true, acceptedExitCodes: [0, 1]
        ) { _ in }
        guard let parsed = Self.parseMergeTree(stdout: result.stdout, exitCode: result.exitCode) else {
            throw Unavailable(reason: .failed(exitCode: result.exitCode))
        }
        return parsed
    }

    /// `merge-tree --write-tree --name-only -z --no-messages` の出力を読む。形が文書どおりでなければ nil。
    static func parseMergeTree(stdout: Data, exitCode: Int32) -> TreeResult? {
        var records = stdout.split(separator: 0, omittingEmptySubsequences: false).map {
            String(decoding: $0, as: UTF8.self)
        }
        // 最後の NUL の後ろの空の要素を除く。
        if records.last == "" { records.removeLast() }
        guard let tree = records.first, isObjectName(tree) else { return nil }
        switch exitCode {
        case 0:
            guard records.count == 1 else { return nil }
            return .clean(tree: tree)
        case 1:
            var seen = Set<String>()
            var paths: [String] = []
            for path in records.dropFirst() {
                guard !path.isEmpty else { return nil }
                if seen.insert(path).inserted { paths.append(path) }
            }
            return .conflicted(paths: paths)
        default:
            return nil
        }
    }

    /// SHA-1（40 文字）か SHA-256（64 文字）の 16 進。
    static func isObjectName(_ text: String) -> Bool {
        (text.count == 40 || text.count == 64) && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// コミットに解決する（完全なハッシュ）。
    func resolveCommit(_ name: String) async throws -> String {
        let result = try await runner.runStreaming(
            ["rev-parse", "--verify", "--quiet", "--end-of-options", name + "^{commit}"], in: root, readOnly: true
        ) { _ in }
        let hash = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isObjectName(hash) else { throw Unavailable(reason: .failed(exitCode: result.exitCode)) }
        return hash
    }

    /// 基準にする親。マージコミットは `mainline` が要る。親の無いコミットは模さない
    /// （空の木を基点にするには 2.45 以降が要り、手元で確かめられないため）。
    func parent(of commit: String, mainline: Int?) async throws -> String {
        let result = try await runner.runStreaming(
            ["rev-list", "--parents", "-n", "1", commit], in: root, readOnly: true
        ) { _ in }
        let fields = String(decoding: result.stdout, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ").map(String.init)
        let parents = Array(fields.dropFirst())
        if parents.count == 1 {
            // マージでないコミットに -m を付けると git は断るが、それは画面の問題として別に出る。ここでは親を使う。
            return parents[0]
        }
        guard parents.count > 1, let mainline, mainline >= 1, mainline <= parents.count else {
            throw Unavailable(reason: .unsupported)
        }
        return parents[mainline - 1]
    }

    /// 結果の木から、次の手順の「自分の側」にする一時のコミットを作る（参照は動かさない）。
    /// 作者・日時を決め打ちにして、同じ内容なら同じコミットになるようにする（調べ直してもオブジェクトが増えにくい）。
    /// 利用者の名前やメールの設定が無くても動くよう、作者は架空の名前にする。署名はしない。
    func temporaryCommit(tree: String, parent: String) async throws -> String {
        var environment = runner.baseEnvironment
        environment["GIT_AUTHOR_NAME"] = "Terrapin preview"
        environment["GIT_AUTHOR_EMAIL"] = "preview@terrapin.invalid"
        environment["GIT_COMMITTER_NAME"] = "Terrapin preview"
        environment["GIT_COMMITTER_EMAIL"] = "preview@terrapin.invalid"
        environment["GIT_AUTHOR_DATE"] = "@0 +0000"
        environment["GIT_COMMITTER_DATE"] = "@0 +0000"
        let commitRunner = GitRunner(gitPath: runner.gitPath, environment: environment)
        let result = try await commitRunner.runStreaming(
            ["commit-tree", "--no-gpg-sign", "-p", parent, "-m", "Terrapin conflict preview", tree], in: root, readOnly: true
        ) { _ in }
        let hash = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isObjectName(hash) else { throw Unavailable(reason: .failed(exitCode: result.exitCode)) }
        return hash
    }

    func gitVersion() async throws -> GitVersion {
        let result = try await runner.runStreaming(["version"], in: root, readOnly: true) { _ in }
        guard let version = GitVersion(parsing: String(decoding: result.stdout, as: UTF8.self)) else {
            throw Unavailable(reason: .unknownGitVersion)
        }
        return version
    }
}

// MARK: - 画面の言葉

extension MergePreview {
    /// 画面に出す 1 行。見込みであることが伝わる言い方にする。調べられなかったときは nil（何も出さない。
    /// 「なさそう」とも「調べられなかった」とも言わない）。
    public var headline: String? {
        switch self {
        case .clean:
            return tr("競合はなさそうです")
        case .conflicts(let paths, let commit):
            // 英語で数の形（1 file / 2 files）を選べるよう、数だけを差し込む文と、コミットも差し込む文を分ける。
            guard let commit else {
                if paths.isEmpty { return tr("競合しそうです: ファイルの名前は分かりません") }
                return tr("競合しそうです: \(count: paths.count) 個のファイル")
            }
            let hash = HistoryDisplay.shortHash(commit)
            if paths.isEmpty { return tr("競合しそうです: \(hash) でファイルの名前は分かりません") }
            return tr("競合しそうです: \(hash) で \(paths.count) 個のファイル")
        case .unavailable:
            return nil
        }
    }

    /// 一覧の下に添える、調べ方の限界の説明。
    /// - Parameter sequential: 何コミットも順に当てる操作（Cherry-pick・Revert・Rebase）か。
    public static func limitationNote(sequential: Bool) -> String {
        if sequential {
            return tr("実行する前の見込みです。作業ツリーの未コミットの変更は含めていません。順に当てていき、最初に競合しそうなコミットまでを調べています。その先は、競合をどう解決するかで変わります。")
        }
        return tr("実行する前の見込みです。作業ツリーの未コミットの変更は含めていません。")
    }
}
