import Foundation
import TerrapinIPC

/// ファイルの状態を親フォルダへ伝える計算。
public enum RollUp {
    public struct Result: Equatable, Sendable {
        public let badges: [String: BadgeState]
        public let inheritedDirectories: [String: BadgeState]
    }

    /// - Parameters:
    ///   - tracked: 追跡中の全ファイル（相対パス）。
    ///   - entries: `git status` の結果。
    ///   - propagateUntracked: 未追跡を親フォルダへ伝えるか。
    public static func compute(tracked: [String], entries: [StatusEntry], propagateUntracked: Bool) -> Result {
        // 最上位はリポジトリである以上、少なくとも「変更なし」。
        var badges: [String: BadgeState] = ["": .clean]
        var inherited: [String: BadgeState] = [:]

        // 1. 追跡中のファイルと、その親フォルダをすべて「変更なし」で埋める。
        for file in tracked {
            badges[file] = .clean
            for ancestor in ancestors(of: file) {
                if badges[ancestor] != nil { break }   // ここまで埋まっていれば、その上も埋まっている
                badges[ancestor] = .clean
            }
        }

        // 2. 状態のあるものを上書きし、優先度の高いものを親へ伝える。
        for entry in entries {
            if let current = badges[entry.path], current != .clean, current < entry.state {
                // 同じパスに複数の行が出た場合は優先度の高いほうを残す。
            } else {
                badges[entry.path] = entry.state
            }
            if entry.isDirectory { inherited[entry.path] = entry.state }

            let propagates: Bool
            switch entry.state {
            case .conflict, .modified, .added: propagates = true
            case .untracked: propagates = propagateUntracked
            case .clean, .ignored, .none: propagates = false
            }
            guard propagates else { continue }
            for ancestor in ancestors(of: entry.path) {
                if let current = badges[ancestor], current <= entry.state { break }   // これより上も同等以上
                badges[ancestor] = entry.state
            }
        }
        return Result(badges: badges, inheritedDirectories: inherited)
    }

    /// 近い順の親フォルダ。最後は最上位（空文字）。例: "a/b/c.txt" → ["a/b", "a", ""]
    public static func ancestors(of path: String) -> [String] {
        guard !path.isEmpty else { return [] }
        var result: [String] = []
        var current = Substring(path)
        while let slash = current.lastIndex(of: "/") {
            current = current[..<slash]
            result.append(String(current))
        }
        result.append("")
        return result
    }
}
