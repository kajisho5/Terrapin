import Foundation

/// 途中で止まっている操作の種類。続行・スキップ・中止の振り分けに使う。
public enum OngoingOperation: Equatable, Sendable {
    case merge
    case rebase
    case cherryPick
    case revert

    /// 画面に出す名前（Git の用語のまま）。
    public var title: String {
        switch self {
        case .merge: return "Merge"
        case .rebase: return "Rebase"
        case .cherryPick: return "Cherry-pick"
        case .revert: return "Revert"
        }
    }

    /// 「スキップ」を出すか（rebase と cherry-pick のみ）。
    public var canSkip: Bool {
        self == .rebase || self == .cherryPick
    }
}

/// 履歴を作り替える操作の画面で使う、表示用の文字と入力の検証。
public enum HistoryDisplay {
    /// 続行・中止できる途中の操作。それ以外（途中の操作がない、bisect、git am）は nil。
    public static func ongoingOperation(_ state: RepositoryState) -> OngoingOperation? {
        switch state {
        case .merging: return .merge
        case .rebasing: return .rebase
        case .cherryPicking: return .cherryPick
        case .reverting: return .revert
        case .normal, .applyingPatches, .bisecting: return nil
        }
    }

    /// いまの状態の見出し（例: 「リベース中（5 件中 2 件目）」）。
    public static func stateTitle(_ state: RepositoryState) -> String {
        switch state {
        case .normal: return tr("途中の操作はありません")
        case .merging: return tr("マージ中")
        case .rebasing(let progress):
            if let current = progress.current, let total = progress.total {
                return tr("リベース中（\(total) 件中 \(current) 件目）")
            }
            return tr("リベース中")
        case .applyingPatches: return tr("パッチの適用中（git am）")
        case .cherryPicking: return tr("Cherry-pick 中")
        case .reverting: return tr("Revert 中")
        case .bisecting: return tr("Bisect 中")
        }
    }

    /// 「自分側」「相手側」が何を指すかの注記。rebase 中は意味が逆になる。
    public static func oursTheirsNote(_ state: RepositoryState) -> String? {
        switch ongoingOperation(state) {
        case .rebase:
            return tr("リベース中は意味が逆になります。「自分側（ours）」は載せ替え先（upstream 側）、「相手側（theirs）」はいま載せ替えている自分のコミットです。")
        case .merge, .cherryPick, .revert:
            return tr("「自分側（ours）」は現在のブランチ、「相手側（theirs）」は取り込もうとしているコミットです。")
        case nil:
            return nil
        }
    }

    /// Reset の各モードで何が起きるかの 1 行の説明。
    public static func resetExplanation(_ mode: HistoryOperations.ResetMode) -> String {
        switch mode {
        case .soft:
            return tr("ブランチの先端だけを動かします。取り消したコミットの変更は、ステージ済みとして残ります。")
        case .mixed:
            return tr("ブランチの先端と索引を動かします。取り消したコミットの変更は、未ステージの変更として残ります。")
        case .hard:
            return tr("ブランチの先端・索引・作業ツリーをすべて合わせます。コミットされていない変更が失われ、取り消せません。")
        case .keep:
            return tr("ブランチの先端と索引を動かし、コミットされていない変更は残します。その変更が戻す先との差と重なるときは、何も変えずに止まります。")
        }
    }

    /// Reset のモードの名前（Git の用語のまま）。
    public static func resetTitle(_ mode: HistoryOperations.ResetMode) -> String {
        switch mode {
        case .soft: return "Soft"
        case .mixed: return "Mixed"
        case .hard: return "Hard"
        case .keep: return "Keep"
        }
    }

    /// 短いハッシュ（先頭 7 文字）。
    public static func shortHash(_ hash: String, length: Int = 7) -> String {
        String(hash.prefix(length))
    }

    /// reflog の操作の説明。空なら代わりの文字。
    public static func reflogDescription(_ message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? tr("（説明なし）") : trimmed
    }

    /// Merge の入力が実行できない理由。実行できるなら nil。
    public static func mergeProblem(source: String, options: HistoryOperations.MergeOptions) -> String? {
        if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return tr("マージ元を選ぶか入力してください。")
        }
        if options.squash && options.fastForward == .never {
            return tr("Squash と No fast-forward は同時に使えません。")
        }
        if options.squash && options.fastForward == .only {
            return tr("Squash と Fast-forward only は同時に使えません。")
        }
        // ours は相手の変更を取り込まないので、Squash では何も変わらない。ours と subtree は --ff-only を付けても
        // 早送りせずにマージコミットを作る（`MergeStrategy.alwaysCreatesMergeCommit`）。どちらも利用者の意図と違う結果になる。
        if options.strategy == .ours && (options.squash || options.fastForward == .only) {
            return tr("ours を選んだときは、Squash と Fast-forward only は使えません。")
        }
        if options.strategy == .subtree && options.fastForward == .only {
            return tr("subtree を選んだときは、Fast-forward only は使えません。")
        }
        if let message = options.message, message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return tr("メッセージが空です。指定しないときはチェックを外してください。")
        }
        return nil
    }

    /// マージ元の候補: 現在のブランチ以外のローカルブランチ、リモートのブランチ、タグの順。
    public static func mergeSources(branches: BranchList, tagNames: [String]) -> [String] {
        var names = branches.local.filter { $0.name != branches.current }.map(\.name)
        names += branches.remote.map(\.name)
        names += tagNames
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    /// Cherry-pick / Revert で選べる親の番号。マージコミットが無ければ空（親の指定は不要）。
    /// - Parameter parentCounts: 対象のコミットそれぞれの親の数。
    public static func mainlineChoices(parentCounts: [Int]) -> [Int] {
        let merges = parentCounts.filter { $0 > 1 }
        guard let maximum = merges.max() else { return [] }
        return Array(1...maximum)
    }

    /// 親の指定が実行できない理由。実行できるなら nil。
    ///
    /// git 2.21 以降は `-m N` をマージではないコミットにも付けられるが、その N 番目の親が
    /// すべてのコミットにある必要がある（マージではないコミットなら N = 1 のみ）。
    public static func mainlineProblem(parentCounts: [Int], mainline: Int?) -> String? {
        let hasMerge = parentCounts.contains { $0 > 1 }
        guard let mainline else {
            return hasMerge ? tr("マージコミットが含まれています。どの親を基準にするかを選んでください。") : nil
        }
        if mainline < 1 { return tr("親の番号は 1 以上です。") }
        if parentCounts.contains(where: { $0 < mainline }) {
            if parentCounts.contains(where: { $0 <= 1 }) && mainline > 1 {
                return tr("マージではないコミットと一緒に扱うときは、親は 1 番目しか選べません。")
            }
            return tr("\(mainline) 番目の親を持たないコミットがあります。")
        }
        return nil
    }

    /// 古い順（適用する順）に並んだ Cherry-pick の対象へ、コミットを 1 つ足す位置。
    ///
    /// 足すコミットの子孫のうち最初のものの前に入れる（子孫が無ければ末尾）。並びが古い順を保っていれば、
    /// 足すコミットの祖先はすべてその子孫より前にあるので、足した後も古い順のまま。祖先・子孫の関係が無い
    /// コミットどうしは、足した順のまま。
    /// - Parameter isAncestorOfExisting: 足すコミットが、一覧の i 番目のコミットの祖先か。
    public static func oldestFirstInsertionIndex(isAncestorOfExisting: [Bool]) -> Int {
        isAncestorOfExisting.firstIndex(of: true) ?? isAncestorOfExisting.count
    }

    /// `HistoryError` を画面に出す文にする。
    public static func message(for error: HistoryError) -> String {
        switch error {
        case .branchNotFullyMerged(let branch, let underlying):
            return tr("ブランチ「\(branch)」はまだマージされていません。\n") + underlying.stderr
        case .invalidRebasePlan(let reason):
            return tr("Rebase の指示を実行できません: \(reason)")
        case .resetKeepBlocked(let paths, _):
            return tr("Keep で止まりました。何も変わっていません。まだコミットしていない変更のあるファイルが、戻す先との差と重なっています: ")
                + paths.joined(separator: ", ")
                + tr("\nこの変更を Commit するか Stash Save で退避してから、もう一度実行してください。")
        }
    }
}
