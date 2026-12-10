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
        case .pick: return tr("そのまま取り込みます。")
        case .reword: return tr("取り込んで、メッセージを書き換えます。")
        case .squash: return tr("1 つ前のコミットにまとめます（メッセージは両方をつなげます）。")
        case .fixup: return tr("1 つ前のコミットにまとめます（このコミットのメッセージは捨てます）。")
        case .edit: return tr("取り込んだところで止めます。修正してから続行します。")
        case .drop: return tr("取り込みません（このコミットは消えます）。")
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

/// マージを保つ Rebase（`--rebase-merges`）の一覧の 1 行。扱いは変えられないので、見せるだけ。
public struct RebaseMergeRow: Identifiable, Equatable, Sendable {
    /// コミットの完全なハッシュ。
    public let id: String
    public let shortHash: String
    public let subject: String
    /// マージコミット（親が 2 つ以上）。git がマージを作り直す行。
    public let isMerge: Bool
    /// 現在のブランチの最初の親をたどる道の外（取り込んだブランチの側）のコミット。一覧では字下げする。
    public let isOnMergedBranch: Bool

    public init(id: String, shortHash: String, subject: String, isMerge: Bool, isOnMergedBranch: Bool) {
        self.id = id
        self.shortHash = shortHash
        self.subject = subject
        self.isMerge = isMerge
        self.isOnMergedBranch = isOnMergedBranch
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
            return tr("載せ替えるコミットがありません。")
        case .nothingKept:
            return tr("すべてのコミットが Drop になっています。少なくとも 1 件は残してください。")
        case .firstKeptCannotCombine(let shortHash, let choice):
            return tr("最初に残すコミット（\(shortHash)）は \(choice.title) にできません。まとめる相手になる 1 つ前のコミットがないためです。")
        case .emptyRewordMessage(let shortHash):
            return tr("\(shortHash) の Reword のメッセージが空です。")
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

    /// マージを保つときの一覧の行（マージの行も含む）。
    /// - Parameters:
    ///   - commits: `upstream..HEAD` のコミット（順は問わない）。
    ///   - order: 並べる順のハッシュ（`git rev-list --topo-order --reverse` の順。親が子より先）。`commits` に無いハッシュは飛ばし、
    ///     `order` に無いコミットは出さない。
    ///   - head: 現在のブランチの先端。そこから最初の親をたどった道にないコミットを、取り込んだブランチの側とする。
    public static func mergeRows(_ commits: [Commit], order: [String], head: String?) -> [RebaseMergeRow] {
        let byHash = Dictionary(commits.map { ($0.hash, $0) }, uniquingKeysWith: { first, _ in first })
        var mainline = Set<String>()
        var current = head.flatMap { byHash[$0] }
        while let commit = current, mainline.insert(commit.hash).inserted {
            current = commit.parents.first.flatMap { byHash[$0] }
        }
        return order.compactMap { hash in
            guard let commit = byHash[hash] else { return nil }
            return RebaseMergeRow(
                id: commit.hash, shortHash: commit.shortHash, subject: commit.subject,
                isMerge: commit.parents.count > 1, isOnMergedBranch: !mainline.contains(commit.hash)
            )
        }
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

    // MARK: - autosquash

    /// git の `--autosquash` と同じ規則で、`fixup! ` / `squash! ` で始まるコミットを対象のコミットの
    /// すぐ後ろへ動かし、扱いを Fixup / Squash にした並び。対象が見つからない行と、Pick 以外の行はそのまま。
    ///
    /// 規則（git-rebase の `--autosquash` の説明と、git の sequencer.c の `todo_list_rearrange_squash` に合わせる）:
    /// - 件名が `fixup! `・`squash! `・`amend! ` で始まれば、その後ろ（同じ印が続けば全部飛ばした残り）が対象の指定。
    ///   扱いは最初の印で決まる（`fixup!` → Fixup、`squash!` → Squash）。
    /// - 対象は自分より前の行から探す。件名が指定と完全に一致する行（同じ件名が複数あれば最初の行。
    ///   まとめられる側になった行の件名は数えない）→ 指定がハッシュならそのハッシュの行 → 件名が指定で始まる最初の行、の順。
    /// - 同じ対象への行は、元の並び順で対象の後ろに続ける。
    ///
    /// git と違う点: `amend! ` は git では `fixup -C`（メッセージを置き換えてまとめる）になるが、この画面の扱いには
    /// 無いため動かさない。指定のハッシュは一覧の行のハッシュ（4 文字以上の先頭一致）だけを見て、ブランチ名などは解かない。
    public static func autosquashed(_ rows: [RebaseEditorRow]) -> [RebaseEditorRow] {
        let count = rows.count
        var next = Array(repeating: -1, count: count)
        var tail = Array(repeating: -1, count: count)
        var attached = Array(repeating: false, count: count)
        var result = rows
        var firstBySubject: [String: Int] = [:]

        for index in 0..<count {
            let subject = rows[index].subject
            let marker = rows[index].choice == .pick ? autosquashMarker(subject) : nil
            guard let marker, let choice = marker.choice,
                  let target = autosquashTarget(marker.specifier, in: rows, before: index, firstBySubject: firstBySubject)
            else {
                if firstBySubject[subject] == nil { firstBySubject[subject] = index }
                continue
            }
            result[index].choice = choice
            attached[index] = true
            let after = tail[target] < 0 ? target : tail[target]
            next[index] = next[after]
            next[after] = index
            tail[target] = index
        }

        var ordered: [RebaseEditorRow] = []
        for index in 0..<count where !attached[index] {
            var current = index
            while current >= 0 {
                ordered.append(result[current])
                current = next[current]
            }
        }
        return ordered
    }

    /// 件名の印。`choice` が nil の印（`amend!`）は動かさない。
    static func autosquashMarker(_ subject: String) -> (choice: RebaseChoice?, specifier: String)? {
        let prefixes: [(String, RebaseChoice?)] = [("fixup! ", .fixup), ("amend! ", nil), ("squash! ", .squash)]
        guard let first = prefixes.first(where: { subject.hasPrefix($0.0) }) else { return nil }
        var rest = Substring(subject).dropFirst(first.0.count)
        while let again = prefixes.first(where: { rest.hasPrefix($0.0) }) {
            rest = rest.dropFirst(again.0.count)
        }
        return (first.1, String(rest))
    }

    private static func autosquashTarget(
        _ specifier: String, in rows: [RebaseEditorRow], before index: Int, firstBySubject: [String: Int]
    ) -> Int? {
        if let exact = firstBySubject[specifier] { return exact }
        let isHash = specifier.count >= 4 && specifier.allSatisfy(\.isHexDigit)
        if isHash, let hashed = rows[..<index].firstIndex(where: { $0.id.lowercased().hasPrefix(specifier.lowercased()) }) {
            return hashed
        }
        guard !specifier.isEmpty else { return nil }
        return rows[..<index].firstIndex { $0.subject.hasPrefix(specifier) }
    }

    /// 選んだ扱いの件数のまとめ（例: 「Pick 3・Squash 1・Drop 1」）。0 件の扱いは出さない。
    public static func summary(_ rows: [RebaseEditorRow]) -> String {
        RebaseChoice.allCases.compactMap { choice -> String? in
            let count = rows.filter { $0.choice == choice }.count
            return count == 0 ? nil : "\(choice.title) \(count)"
        }.joined(separator: tr("・"))
    }
}
