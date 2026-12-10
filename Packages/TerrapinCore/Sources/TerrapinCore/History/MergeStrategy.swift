import Foundation

// Merge の戦略（`-s`）と戦略のオプション（`-X`）。Issue #41、設計は docs/design/batch-67/DESIGN.md の 3 章。
//
// 根拠（git の公式文書）:
// - https://git-scm.com/docs/git-merge の `-s <strategy>`・`-X <option>`、https://git-scm.com/docs/merge-strategies 。
// - `-X ours` / `-X theirs` は競合した箇所だけを片方の内容にし、競合しない変更は両方から取り込む。
//   `-s ours` は相手の変更を 1 つも取り込まない（`-X ours` とは別物）。
// - subtree は「modified ort strategy」で、ort と同じオプションを受け取る。resolve と ours は `-X` のオプションを持たない
//   （merge-strategies の文書でオプションが書かれているのは ort だけ）。
// - ours と subtree は、早送りできる相手でも早送りせずにマージコミットを作る。git の builtin/merge.c の表で
//   `{ "ours", NO_FAST_FORWARD | NO_TRIVIAL }`・`{ "subtree", NO_FAST_FORWARD | NO_TRIVIAL }` とされ、
//   `--ff-only` を付けても `fast_forward = FF_NO` で上書きされる（v2.39.0 と master で同じ）。git 2.39.5 と 2.43.0 で
//   `-s ours --ff-only`・`-s subtree --ff-only` がマージコミットを作ることを試した。
// - octopus は出さない（この窓はマージ元が 1 つ）。recursive は 2.50.0 から ort の別名なので出さない。

extension HistoryOperations {
    /// Merge の戦略（`-s`）。
    public enum MergeStrategy: String, CaseIterable, Equatable, Sendable {
        case ort
        case resolve
        case ours
        case subtree

        /// git に渡す名前（画面にもこの名前で出す）。
        public var name: String { rawValue }

        /// 戦略のオプション（`-X`）を受け取るか。ort と、その変形の subtree だけ。
        public var acceptsOptions: Bool {
            switch self {
            case .ort, .subtree: return true
            case .resolve, .ours: return false
            }
        }

        /// 早送りできる相手でも、必ずマージコミットを作るか（`--ff-only` を付けても早送りしない）。
        public var alwaysCreatesMergeCommit: Bool {
            switch self {
            case .ours, .subtree: return true
            case .ort, .resolve: return false
            }
        }

        /// 確かめずに相手の変更を捨てるか。
        public var discardsChanges: Bool { self == .ours }

        /// やりたいことの言葉での説明（ours は `warning` で出すので nil）。
        public var explanation: String? {
            switch self {
            case .ort: return nil
            case .resolve: return tr("古い 3 方向のマージです。名前の変更は見つけません。")
            case .ours: return nil
            case .subtree: return tr("相手の木を、こちらのフォルダの 1 つ（サブツリー）に合わせてから取り込みます。")
            }
        }
    }

    /// 戦略のオプション（`-X`）。入力欄にはせず、決まった値だけを選ばせる。
    public enum MergeStrategyOption: String, CaseIterable, Equatable, Sendable {
        case ours
        case theirs
        case ignoreSpaceChange
        case ignoreAllSpace
        case renormalize
        case patience

        /// `-X` の後ろに渡す文字（画面にもこの名前で出す）。
        public var argument: String {
            switch self {
            case .ours: return "ours"
            case .theirs: return "theirs"
            case .ignoreSpaceChange: return "ignore-space-change"
            case .ignoreAllSpace: return "ignore-all-space"
            case .renormalize: return "renormalize"
            case .patience: return "diff-algorithm=patience"
            }
        }

        /// 競合した箇所を、確かめずに片方の内容にするか。
        public var discardsChanges: Bool { self == .ours || self == .theirs }

        /// やりたいことの言葉での説明。
        public var explanation: String {
            switch self {
            case .ours, .theirs: return tr("競合しない変更は、両方の側から取り込みます。")
            case .ignoreSpaceChange: return tr("空白の量だけが違う行は、変わっていないものとして合わせます。")
            case .ignoreAllSpace: return tr("空白だけが違う行は、変わっていないものとして合わせます。")
            case .renormalize: return tr("改行コードなどの変換（.gitattributes）をかけ直してから比べます。")
            case .patience:
                return tr("patience のやり方で差分を取ります。関係のない似た行（かっこだけの行など）で、ずれて合わさることを減らせます。")
            }
        }
    }
}

extension HistoryDisplay {
    /// 戦略とオプションを選んだときに、何が起きるかを伝える注意（橙の文）。変更を捨てない選択なら nil。
    /// - Parameter ref: マージ元（空ならマージ元という言葉で書く）。
    public static func mergeStrategyWarning(
        strategy: HistoryOperations.MergeStrategy?, option: HistoryOperations.MergeStrategyOption?, ref: String
    ) -> String? {
        let name = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        if strategy == .ours {
            return name.isEmpty
                ? tr("マージ元の変更は 1 つも取り込みません。マージしたという記録だけが残ります。")
                : tr("\(name) の変更は 1 つも取り込みません。マージしたという記録だけが残ります。")
        }
        // オプションを受け取らない戦略では、オプションは付けない（`MergeOptions` の説明）。
        guard strategy?.acceptsOptions ?? true, let option else { return nil }
        switch option {
        case .theirs:
            return name.isEmpty
                ? tr("競合した箇所は、確かめずにマージ元の側の内容になります。")
                : tr("競合した箇所は、確かめずに \(name) の側の内容になります。")
        case .ours:
            return tr("競合した箇所は、確かめずに現在のブランチの内容になります。")
        default:
            return nil
        }
    }
}
