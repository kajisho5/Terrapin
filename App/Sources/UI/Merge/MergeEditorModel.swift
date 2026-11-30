import Foundation
import Observation
import TerrapinCore

/// 上段（相手側・自分側）と下段（結果）に並べる 1 行。
struct MergeLineCell: Equatable {
    /// その側のファイルでの行番号（1 から）。
    let number: Int
    let text: String
}

/// 上段の 1 行。相手側と自分側（と、出すときは共通の元）を横に並べる。
struct MergePaneRow: Identifiable, Equatable {
    enum Kind: Equatable {
        /// 両方の側で同じ行。
        case common
        /// 競合の塊の見出し（選択のボタンを置く）。
        case header(conflict: Int)
        /// 競合の塊の中の行。片方が短ければ、その側は nil。
        case conflict(conflict: Int)
    }

    let id: Int
    let kind: Kind
    let theirs: MergeLineCell?
    /// 共通の元（base）の行。共通の元の面を出さないときは常に nil。
    let base: MergeLineCell?
    let ours: MergeLineCell?
}

/// 下段（ボタンで選ぶモード）の 1 行。
struct MergeResultRow: Identifiable, Equatable {
    enum Kind: Equatable {
        case common
        case header(conflict: Int)
        /// 選んだ側から来た行。
        case chosen(conflict: Int, fromOurs: Bool)
        /// まだ選んでいない塊。
        case unresolved(conflict: Int)
    }

    let id: Int
    let kind: Kind
    /// 結果のファイルでの行番号。未解決の塊と見出しは nil。
    let number: Int?
    let text: String
}

/// 結果の欄の扱い方。
enum MergeResultMode: String, CaseIterable, Identifiable {
    /// 塊ごとのボタンで選ぶ。結果の欄は読むだけ。
    case choose
    /// 結果の欄を手で編集する。塊ごとのボタンは使えない。
    case edit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .choose: return tr("塊ごとに選ぶ")
        case .edit: return tr("手で編集")
        }
    }
}

/// 保存を試みた結果。
enum MergeSaveOutcome: Equatable {
    case saved
    /// 手で編集した結果に競合の印に見える行が残っている。確認してから `allowMarkers: true` で保存し直す。
    case needsMarkerConfirmation(String)
    case failed
}

/// 3 者比較のマージエディタの状態。
@Observable
final class MergeEditorModel {
    let root: String
    let path: String

    private(set) var session: MergeSession?
    private(set) var isLoading = true
    /// 開けなかった理由（削除と変更の競合・バイナリなど）。
    private(set) var loadErrorText: String?
    private(set) var errorText: String?
    private(set) var isWorking = false

    private(set) var choices: [MergeChoice] = []
    private(set) var mode: MergeResultMode = .choose
    /// 手で編集しているときの結果。
    var editedText = ""
    /// 手で編集を始めたときの結果（変えたかどうかを見分けるため）。
    private(set) var editStartText = ""

    /// 「前の競合／次の競合」で選んでいる塊。
    private(set) var currentConflict: Int?
    /// 3 面を競合へ移動させる合図。値が変わったら、各面が `currentConflict` へ動く。
    private(set) var scrollRequest = 0

    private(set) var paneRows: [MergePaneRow] = []
    /// 上段に共通の元（base）の面を出すか（3 面 ⇄ 4 面）。変えるときは `setShowsBase(_:)` を使う。
    private(set) var showsBase = false

    private let service: MergeEditorService
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue, path: String) {
        self.root = root
        self.path = path
        self.service = MergeEditorService(root: root, runner: runner)
        self.queue = queue
    }

    var fileName: String { (path as NSString).lastPathComponent }
    var conflictCount: Int { session?.document.conflictCount ?? 0 }
    var unresolvedCount: Int { MergeText.unresolvedCount(choices) }
    var isEditedDirty: Bool { mode == .edit && editedText != editStartText }
    /// 開いてから何か変えたか（閉じる前の確認に使う）。
    var hasChanges: Bool { isEditedDirty || choices.contains { $0 != .unresolved } }

    var canSave: Bool {
        guard session != nil, !isWorking else { return false }
        return mode == .edit || unresolvedCount == 0
    }

    var unresolvedText: String {
        if mode == .edit { return tr("手で編集中") }
        if conflictCount == 0 { return tr("競合はありません") }
        return unresolvedCount == 0 ? tr("すべて選びました（\(conflictCount) 件）") : tr("未解決 \(unresolvedCount) / \(conflictCount) 件")
    }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        isLoading = true
        loadErrorText = nil
        let service = self.service
        let path = self.path
        do {
            let loaded = try await queue.read(root: root) { try await service.load(path: path) }
            session = loaded
            choices = loaded.document.initialChoices
            paneRows = Self.paneRows(loaded.document, includeBase: showsBase)
            mode = .choose
            currentConflict = loaded.document.conflictCount > 0 ? 0 : nil
            scrollRequest += 1
        } catch {
            loadErrorText = Self.describe(error)
        }
        isLoading = false
    }

    /// 共通の元（base）の面を出す・隠す。上段の行を並べ直す。
    func setShowsBase(_ value: Bool) {
        guard value != showsBase else { return }
        showsBase = value
        if let document = session?.document {
            paneRows = Self.paneRows(document, includeBase: value)
        }
    }

    // MARK: - 選択

    func choice(for conflict: Int) -> MergeChoice {
        choices.indices.contains(conflict) ? choices[conflict] : .unresolved
    }

    /// 塊の選択を変える。手で編集しているあいだは変えない（ボタンも押せないようにしてある）。
    func choose(_ choice: MergeChoice, for conflict: Int) {
        guard mode == .choose, choices.indices.contains(conflict) else { return }
        choices[conflict] = choice
        currentConflict = conflict
    }

    // MARK: - 移動

    func goToPrevious() {
        guard conflictCount > 0 else { return }
        let current = currentConflict ?? conflictCount
        currentConflict = max(current - 1, 0)
        scrollRequest += 1
    }

    func goToNext() {
        guard conflictCount > 0 else { return }
        let current = currentConflict ?? -1
        currentConflict = min(current + 1, conflictCount - 1)
        scrollRequest += 1
    }

    /// まだ選んでいない次の塊へ（なければ何もしない）。
    func goToNextUnresolved() {
        let start = (currentConflict ?? -1) + 1
        let order = Array(start..<conflictCount) + Array(0..<min(start, conflictCount))
        guard let next = order.first(where: { choices[$0] == .unresolved }) else { return }
        currentConflict = next
        scrollRequest += 1
    }

    func goTo(_ conflict: Int) {
        guard (0..<conflictCount).contains(conflict) else { return }
        currentConflict = conflict
        scrollRequest += 1
    }

    var canGoPrevious: Bool { conflictCount > 0 && (currentConflict ?? conflictCount) > 0 }
    var canGoNext: Bool { conflictCount > 0 && (currentConflict ?? -1) < conflictCount - 1 }

    // MARK: - 結果

    /// いまの選択で組み立てた結果（未解決の塊は印つき）。
    func composedText() -> String? {
        guard let session else { return nil }
        do {
            return try MergeText.compose(session.document, choices: choices)
        } catch {
            errorText = Self.describe(error)
            return nil
        }
    }

    var resultRows: [MergeResultRow] {
        guard let document = session?.document else { return [] }
        return Self.resultRows(document, choices: choices)
    }

    // MARK: - モード

    /// 手で編集するモードにする。いまの選択で組み立てた結果（未解決の塊は印つき）から始める。
    func startEditing() {
        guard mode == .choose, let text = composedText() else { return }
        editedText = text
        editStartText = text
        mode = .edit
    }

    /// 塊ごとに選ぶモードへ戻す。手で編集した内容は捨てる（呼ぶ前に確認を出すこと）。
    func discardEditing() {
        editedText = ""
        editStartText = ""
        mode = .choose
    }

    // MARK: - 保存

    /// 結果を作業ツリーに書いて解決済みにする。
    /// - Parameter allowMarkers: 手で編集した結果に印に見える行が残っていても保存する（利用者が確認したとき）。
    @MainActor
    func save(allowMarkers: Bool = false) async -> MergeSaveOutcome {
        guard let session, !isWorking else { return .failed }
        isWorking = true
        errorText = nil
        let service = self.service
        let path = self.path
        let outcome: MergeSaveOutcome
        do {
            switch mode {
            case .choose:
                let document = session.document
                let choices = self.choices
                try await queue.write(root: root) {
                    try await service.save(path: path, document: document, choices: choices)
                }
            case .edit:
                let text = editedText
                let markerSize = session.document.markerSize
                try await queue.write(root: root) {
                    try await service.saveEdited(
                        path: path, text: text, markerSize: markerSize, allowConflictMarkers: allowMarkers
                    )
                }
            }
            outcome = .saved
        } catch let error as MergeEditorError {
            if case .conflictMarkersRemain = error {
                outcome = .needsMarkerConfirmation(error.message)
            } else {
                errorText = error.message
                outcome = .failed
            }
        } catch {
            errorText = Self.describe(error)
            outcome = .failed
        }
        isWorking = false
        return outcome
    }

    // MARK: - 表示用の行

    static func describe(_ error: Error) -> String {
        if let merge = error as? MergeEditorError { return merge.message }
        if let document = error as? MergeDocumentError { return MergeEditorError.document(document).message }
        return HistoryText.describe(error)
    }

    /// 上段の行。並べ方は `MergeText.alignedRows` に任せる（共通の元の面を出すときは、その行も並べる）。
    static func paneRows(_ document: MergeDocument, includeBase: Bool) -> [MergePaneRow] {
        func cell(_ cell: MergeAlignedRow.Cell?) -> MergeLineCell? {
            cell.map { MergeLineCell(number: $0.number, text: $0.text) }
        }
        return MergeText.alignedRows(document, includeBase: includeBase).enumerated().map { offset, row in
            let kind: MergePaneRow.Kind
            switch row.kind {
            case .common: kind = .common
            case .header(let conflict): kind = .header(conflict: conflict)
            case .conflict(let conflict): kind = .conflict(conflict: conflict)
            }
            return MergePaneRow(id: offset, kind: kind, theirs: cell(row.theirs), base: cell(row.base), ours: cell(row.ours))
        }
    }

    static func resultRows(_ document: MergeDocument, choices: [MergeChoice]) -> [MergeResultRow] {
        var rows: [MergeResultRow] = []
        var number = 0
        var conflict = 0
        func append(_ kind: MergeResultRow.Kind, _ line: String) {
            number += 1
            rows.append(MergeResultRow(id: rows.count, kind: kind, number: number, text: MergeText.content(of: line)))
        }
        for segment in document.segments {
            switch segment {
            case .common(let lines):
                for line in lines { append(.common, line) }
            case .conflict(let block):
                let choice = choices.indices.contains(conflict) ? choices[conflict] : .unresolved
                rows.append(MergeResultRow(id: rows.count, kind: .header(conflict: conflict), number: nil, text: ""))
                let parts: [(lines: [String], fromOurs: Bool)]
                switch choice {
                case .unresolved: parts = []
                case .ours: parts = [(block.ours, true)]
                case .theirs: parts = [(block.theirs, false)]
                case .oursThenTheirs: parts = [(block.ours, true), (block.theirs, false)]
                case .theirsThenOurs: parts = [(block.theirs, false), (block.ours, true)]
                }
                if choice == .unresolved {
                    rows.append(MergeResultRow(id: rows.count, kind: .unresolved(conflict: conflict), number: nil, text: ""))
                }
                for part in parts {
                    for line in part.lines { append(.chosen(conflict: conflict, fromOurs: part.fromOurs), line) }
                }
                conflict += 1
            }
        }
        return rows
    }
}

extension MergeChoice {
    /// ボタンの文言。
    var buttonTitle: String {
        switch self {
        case .unresolved: return tr("未解決に戻す")
        case .ours: return tr("自分側を使う")
        case .theirs: return tr("相手側を使う")
        case .oursThenTheirs: return tr("自分→相手の順で両方")
        case .theirsThenOurs: return tr("相手→自分の順で両方")
        }
    }

    /// 識別子の一部。
    var identifierName: String {
        switch self {
        case .unresolved: return "unresolved"
        case .ours: return "ours"
        case .theirs: return "theirs"
        case .oursThenTheirs: return "ours-then-theirs"
        case .theirsThenOurs: return "theirs-then-ours"
        }
    }

    /// 結果の欄の見出しに出す説明。
    var resultLabel: String {
        switch self {
        case .unresolved: return tr("未解決")
        case .ours: return tr("自分側")
        case .theirs: return tr("相手側")
        case .oursThenTheirs: return tr("自分側 → 相手側")
        case .theirsThenOurs: return tr("相手側 → 自分側")
        }
    }
}
