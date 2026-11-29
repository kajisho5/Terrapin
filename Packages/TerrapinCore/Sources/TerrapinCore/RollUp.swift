import Foundation
import TerrapinIPC

/// ファイルの状態を親フォルダへ伝える計算。
///
/// 計算は 2 層に分かれる。
/// - 土台（`CleanBase`）: 追跡中の全ファイルとその親フォルダを「変更なし」で埋めたもの。追跡ファイルの一覧だけで決まるので、
///   索引が変わらない間は作り直さずに共有する（`TrackedFileCache` が覚える）。
/// - 差分（`Layered.overlay`）: `git status` に出た項目と、その親フォルダへの伝播ぶんだけ。毎回作るが小さい。
public enum RollUp {
    public struct Result: Equatable, Sendable {
        public let badges: [String: BadgeState]
        public let inheritedDirectories: [String: BadgeState]
    }

    /// 追跡中の全ファイルと、その親フォルダ（最上位の空文字を含む）。どれも「変更なし」。作った後は変えない。
    final class CleanBase: Sendable {
        let paths: Set<String>

        /// 最上位すら持たない土台。外から辞書で渡されたバッジを、すべて差分として持つときに使う。
        static let vacant = CleanBase(paths: [])

        private init(paths: Set<String>) {
            self.paths = paths
        }

        /// - Parameter tracked: 追跡中の全ファイル（相対パス）。
        convenience init(tracked: [String]) {
            // 最上位はリポジトリである以上、少なくとも「変更なし」。
            var paths: Set<String> = [""]
            paths.reserveCapacity(tracked.count + tracked.count / 8 + 1)
            // `git ls-files` は並んで出るので、直前のファイルと親フォルダが同じことが多い。同じなら親をたどらない。
            var previousParent: Substring?
            for file in tracked {
                paths.insert(file)
                guard let parent = RollUp.parent(of: Substring(file)) else { continue }
                if let previousParent, previousParent == parent { continue }
                previousParent = parent
                var current = parent
                while true {
                    // ここまで埋まっていれば、その上も埋まっている。
                    guard paths.insert(String(current)).inserted else { break }
                    guard let next = RollUp.parent(of: current) else { break }
                    current = next
                }
            }
            self.init(paths: paths)
        }

        var count: Int { paths.count }

        func contains(_ path: String) -> Bool { paths.contains(path) }
    }

    /// 土台と差分の 2 層で表した計算結果。
    struct Layered: Sendable {
        let base: CleanBase
        /// status に出た項目と、伝播で値が付いた親フォルダ。土台と同じ「変更なし」が混じることがある
        /// （`RepoSnapshot` に入れるときに取り除く）。
        let overlay: [String: BadgeState]
        let inheritedDirectories: [String: BadgeState]
    }

    /// - Parameters:
    ///   - tracked: 追跡中の全ファイル（相対パス）。
    ///   - entries: `git status` の結果。
    ///   - propagateUntracked: 未追跡を親フォルダへ伝えるか。
    public static func compute(tracked: [String], entries: [StatusEntry], propagateUntracked: Bool) -> Result {
        let layered = overlay(on: CleanBase(tracked: tracked), entries: entries, propagateUntracked: propagateUntracked)
        return Result(badges: flatten(base: layered.base, overlay: layered.overlay), inheritedDirectories: layered.inheritedDirectories)
    }

    /// 土台の上に、状態のあるものとその親フォルダへの伝播ぶんだけを重ねる。土台は変えない。
    static func overlay(on base: CleanBase, entries: [StatusEntry], propagateUntracked: Bool) -> Layered {
        var overlay: [String: BadgeState] = [:]
        var inherited: [String: BadgeState] = [:]

        func current(_ path: String) -> BadgeState? {
            if let value = overlay[path] { return value }
            return base.contains(path) ? .clean : nil
        }

        // 状態のあるものを上書きし、優先度の高いものを親へ伝える。
        for entry in entries {
            if let existing = current(entry.path), existing != .clean, existing < entry.state {
                // 同じパスに複数の行が出た場合は優先度の高いほうを残す。
            } else {
                overlay[entry.path] = entry.state
            }
            if entry.isDirectory { inherited[entry.path] = entry.state }

            let propagates: Bool
            switch entry.state {
            case .conflict, .modified, .added: propagates = true
            case .untracked: propagates = propagateUntracked
            case .clean, .ignored, .none: propagates = false
            }
            guard propagates else { continue }
            // 親を 1 つずつ求め、すでに同等以上の状態なら止める（これより上も同等以上）。
            var path = Substring(entry.path)
            while let parent = parent(of: path) {
                let key = String(parent)
                if let existing = current(key), existing <= entry.state { break }
                overlay[key] = entry.state
                path = parent
            }
        }

        return Layered(base: base, overlay: overlay, inheritedDirectories: inherited)
    }

    /// 2 層を 1 つの辞書にまとめる。土台の大きさぶんの辞書を作るので、毎回の読み取りでは使わない。
    static func flatten(base: CleanBase, overlay: [String: BadgeState]) -> [String: BadgeState] {
        var badges: [String: BadgeState] = [:]
        badges.reserveCapacity(base.count + overlay.count)
        for path in base.paths { badges[path] = .clean }
        for (path, state) in overlay { badges[path] = state }
        return badges
    }

    /// すぐ上の親フォルダ。最上位の直下なら空文字、最上位（空文字）なら nil。例: "a/b/c.txt" → "a/b"
    static func parent(of path: Substring) -> Substring? {
        guard !path.isEmpty else { return nil }
        if let slash = path.lastIndex(of: "/") { return path[..<slash] }
        return path[path.startIndex..<path.startIndex]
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
