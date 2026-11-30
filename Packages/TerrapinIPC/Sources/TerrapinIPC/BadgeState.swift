import Foundation

/// Finder に出すバッジの種類。値が小さいほど優先度が高く、親フォルダへ伝わる。
public enum BadgeState: String, CaseIterable, Codable, Comparable, Sendable {
    case conflict
    case modified
    case added
    case untracked
    case clean
    case ignored
    case none

    public var priority: Int {
        switch self {
        case .conflict: return 1
        case .modified: return 2
        case .added: return 3
        case .untracked: return 4
        case .clean: return 5
        case .ignored: return 6
        case .none: return 7
        }
    }

    public static func < (lhs: BadgeState, rhs: BadgeState) -> Bool {
        lhs.priority < rhs.priority
    }

    /// Finder に登録するバッジ ID（拡張の画像名と共通）。`none` は画像なし。
    public var badgeIdentifier: String { self == .none ? "" : rawValue }

    public var imageName: String? { self == .none ? nil : "badge-\(rawValue)" }

    /// Finder に登録するバッジの名前と、画面のバッジの読み上げの名前（英語）。紹介サイト・README・design-system と同じ語。
    public var label: String {
        switch self {
        case .conflict: return "Conflicted"
        case .modified: return "Modified"
        case .added: return "Added"
        case .untracked: return "Untracked"
        case .clean: return "Unchanged"
        case .ignored: return "Ignored"
        case .none: return ""
        }
    }
}
