import Foundation

/// Rebase 画面で 1 行ごとに選ぶ扱い。`RebaseAction` と違い、reword のメッセージは行の側に持つ。
public enum RebaseChoice: String, CaseIterable, Hashable, Sendable {
    case pick
    case reword
    case squash
    case fixup
    case edit
    case drop

    /// 画面に出す名前（Git の用語のまま）。
    public var title: String {
        switch self {
        case .pick: return "Pick"
        case .reword: return "Reword"
        case .squash: return "Squash"
        case .fixup: return "Fixup"
        case .edit: return "Edit"
        case .drop: return "Drop"
        }
    }

    /// 何が起きるかの短い説明。
    public var explanation: String {
        switch self {
        case .pick: return "そのまま取り込みます。"
        case .reword: return "取り込んで、メッセージを書き換えます。"
        case .squash: return "1 つ前のコミットにまとめます（メッセージは両方をつなげます）。"
        case .fixup: return "1 つ前のコミットにまとめます（このコミットのメッセージは捨てます）。"
        case .edit: return "取り込んだところで止めます。修正してから続行します。"
        case .drop: return "取り込みません（このコミットは消えます）。"
        }
    }
}

/// Rebase 画面の 1 行（1 コミット）。
public struct RebaseEditorRow: Identifiable, Equatable, Sendable {
    /// コミットの完全なハッシュ。
    public let id: String
    public let shortHash: String
    public let subject: String
    /// 元のメッセージ全文（reword の初期値）。
    public let originalMessage: String
    public var choice: RebaseChoice
    /// reword のときに使うメッセージ。
    public var message: String

    public init(id: String, shortHash: String, subject: String, originalMessage: String, choice: RebaseChoice = .pick, message: String? = nil) {
        self.id = id
        self.shortHash = shortHash
        self.subject = subject
        self.originalMessage = originalMessage
        self.choice = choice
        self.message = message ?? originalMessage
    }
}

/// Rebase の指示が実行できない理由。
public enum RebaseEditorProblem: Equatable, Sendable {
    /// 対象のコミットが 1 件もない。
    case noCommits
    /// すべて Drop になっている。
    case nothingKept
    /// 最初に残すコミットが Squash / Fixup になっている（まとめる相手がいない）。
    case firstKeptCannotCombine(shortHash: String, choice: RebaseChoice)
    /// Reword のメッセージが空。
    case emptyRewordMessage(shortHash: String)

    /// 画面に出す説明。
    public var message: String {
        switch self {
        case .noCommits:
            return "載せ替えるコミットがありません。"
        case .nothingKept:
            return "すべてのコミットが Drop になっています。少なくとも 1 件は残してください。"
        case .firstKeptCannotCombine(let shortHash, let choice):
            return "最初に残すコミット（\(shortHash)）は \(choice.title) にできません。まとめる相手になる 1 つ前のコミットがないためです。"
        case .emptyRewordMessage(let shortHash):
            return "\(shortHash) の Reword のメッセージが空です。"
        }
    }
}

/// Rebase 画面の行の並べ替え・検証・指示への変換。画面に依存しない純粋な計算。
public enum RebaseEditor {
    /// `git log` の結果（新しい順）から、適用される順（古い順）の行を作る。
    /// マージコミットは対話式リベースの指示に含めない（git も並べない）ので除く。
    public static func rows(newestFirst commits: [Commit]) -> [RebaseEditorRow] {
        commits.filter { $0.parents.count <= 1 }.reversed().map { commit in
            RebaseEditorRow(
                id: commit.hash, shortHash: commit.shortHash, subject: commit.subject,
                originalMessage: LogDisplay.fullMessage(commit)
            )
        }
    }

    /// 除いたマージコミットの数（画面で注記する）。
    public static func mergeCount(newestFirst commits: [Commit]) -> Int {
        commits.filter { $0.parents.count > 1 }.count
    }

    /// `id` の行を `offset` だけ動かせるか（負は上へ）。
    public static func canMove(_ rows: [RebaseEditorRow], id: String, by offset: Int) -> Bool {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return false }
        let target = index + offset
        return offset != 0 && target >= 0 && target < rows.count
    }

    /// `id` の行を `offset` だけ動かした並び。動かせなければそのまま返す。
    public static func moved(_ rows: [RebaseEditorRow], id: String, by offset: Int) -> [RebaseEditorRow] {
        guard canMove(rows, id: id, by: offset), let index = rows.firstIndex(where: { $0.id == id }) else { return rows }
        var result = rows
        let row = result.remove(at: index)
        result.insert(row, at: index + offset)
        return result
    }

    /// 実行できない理由の一覧。空なら実行できる。
    public static func problems(_ rows: [RebaseEditorRow]) -> [RebaseEditorProblem] {
        guard !rows.isEmpty else { return [.noCommits] }
        var problems: [RebaseEditorProblem] = []
        if let firstKept = rows.first(where: { $0.choice != .drop }) {
            if firstKept.choice == .squash || firstKept.choice == .fixup {
                problems.append(.firstKeptCannotCombine(shortHash: firstKept.shortHash, choice: firstKept.choice))
            }
        } else {
            problems.append(.nothingKept)
        }
        for row in rows where row.choice == .reword {
            if row.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                problems.append(.emptyRewordMessage(shortHash: row.shortHash))
            }
        }
        return problems
    }

    /// すべて Pick で、並びも元のまま（通常の rebase で足りる）か。
    /// - Parameter originalOrder: 読み込んだときの行の id の並び。
    public static func isUnchanged(_ rows: [RebaseEditorRow], originalOrder: [String]) -> Bool {
        rows.map(\.id) == originalOrder && rows.allSatisfy { $0.choice == .pick }
    }

    /// 行から対話式リベースの指示を作る。
    public static func plan(_ rows: [RebaseEditorRow], upstream: String, onto: String? = nil) -> RebasePlan {
        let steps = rows.map { row -> RebaseStep in
            let action: RebaseAction
            switch row.choice {
            case .pick: action = .pick
            case .reword: action = .reword(message: row.message)
            case .squash: action = .squash
            case .fixup: action = .fixup
            case .edit: action = .edit
            case .drop: action = .drop
            }
            return RebaseStep(commit: row.id, action: action)
        }
        return RebasePlan(upstream: upstream, onto: onto, steps: steps)
    }

    /// 選んだ扱いの件数のまとめ（例: 「Pick 3・Squash 1・Drop 1」）。0 件の扱いは出さない。
    public static func summary(_ rows: [RebaseEditorRow]) -> String {
        RebaseChoice.allCases.compactMap { choice -> String? in
            let count = rows.filter { $0.choice == choice }.count
            return count == 0 ? nil : "\(choice.title) \(count)"
        }.joined(separator: "・")
    }
}
