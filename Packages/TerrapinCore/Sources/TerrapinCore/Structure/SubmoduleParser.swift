import Foundation

/// サブモジュールの状態。
public enum SubmoduleState: Equatable, Sendable {
    /// まだ展開されていない（`git submodule status` の先頭が `-`）。
    case uninitialized
    /// 記録されているコミットにいて、中にも変更がない。
    case upToDate
    /// 親が記録しているのとは別のコミットにいる（先頭が `+`）。
    case differentCommit
    /// 中に未コミットの変更または未追跡のファイルがある。
    case dirty
    /// 親側で競合している（先頭が `U`）。
    case conflict
}

/// サブモジュール 1 件。
public struct Submodule: Equatable, Sendable {
    /// 親リポジトリの最上位からの相対パス。
    public let path: String
    /// `.gitmodules` に書かれた名前。`.gitmodules` に無ければ nil。
    public let name: String?
    public let url: String?
    /// `.gitmodules` で指定されたブランチ。
    public let branch: String?
    /// 親の索引に記録されているコミット。競合中は nil。
    public let recordedCommit: String?
    /// いま展開されているコミット。未初期化・競合中は nil。
    public let checkedOutCommit: String?
    public let state: SubmoduleState

    public init(
        path: String, name: String?, url: String?, branch: String?,
        recordedCommit: String?, checkedOutCommit: String?, state: SubmoduleState
    ) {
        self.path = path
        self.name = name
        self.url = url
        self.branch = branch
        self.recordedCommit = recordedCommit
        self.checkedOutCommit = checkedOutCommit
        self.state = state
    }
}

/// `git submodule status` の 1 行。
public struct SubmoduleStatusLine: Equatable, Sendable {
    /// 先頭の 1 文字。`-`（未初期化）`+`（記録と違うコミット）`U`（競合）または空白。
    public let prefix: Character
    public let commit: String
    public let path: String
}

/// `.gitmodules` の 1 件。
public struct SubmoduleConfig: Equatable, Sendable {
    public let name: String
    public let path: String
    public let url: String?
    public let branch: String?
}

/// 親の `git status --porcelain=v2` の `<sub>` 欄（`S<c><m><u>`）から読んだ、サブモジュールの中の状態。
public struct SubmoduleWorkState: Equatable, Sendable {
    /// `<c>`: 記録と違うコミットにいる。
    public let commitChanged: Bool
    /// `<m>`: 追跡しているファイルに変更がある。
    public let trackedModified: Bool
    /// `<u>`: 未追跡のファイルがある。
    public let hasUntracked: Bool

    public var isDirty: Bool { trackedModified || hasUntracked }
}

/// 索引に入っているサブモジュール（モード 160000）。
public struct Gitlink: Equatable, Sendable {
    public let path: String
    public let commit: String
    /// 0 以外は競合中の段。
    public let stage: Int
}

public struct SubmoduleParseError: Error, Equatable {
    public let line: String
}

public enum SubmoduleParser {
    /// `git submodule status` の出力を読む。
    /// 先頭の 1 文字に続けてコミット、空白、パス。展開済みのときは末尾に ` (describe)` が付く。
    public static func parseStatus(_ text: String) throws -> [SubmoduleStatusLine] {
        var result: [SubmoduleStatusLine] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let prefix = line.first, " -+U".contains(prefix) else { throw SubmoduleParseError(line: String(line)) }
            let rest = line.dropFirst()
            guard let space = rest.firstIndex(of: " "), space != rest.startIndex else {
                throw SubmoduleParseError(line: String(line))
            }
            let commit = String(rest[..<space])
            var path = String(rest[rest.index(after: space)...])
            // 未初期化（-）の行には describe が付かない。それ以外は末尾の「 (…)」を取り除く。
            if prefix != "-", path.hasSuffix(")"), let open = path.range(of: " (", options: .backwards),
               !path[open.upperBound...].contains(" ") {
                path = String(path[..<open.lowerBound])
            }
            result.append(SubmoduleStatusLine(prefix: prefix, commit: commit, path: path))
        }
        return result
    }

    /// `git config -f .gitmodules --list -z` の出力を読む。各項目は `キー\n値` を NUL で区切ったもの。
    public static func parseGitmodules(_ data: Data) -> [SubmoduleConfig] {
        var order: [String] = []
        var values: [String: [String: String]] = [:]
        for record in data.split(separator: 0, omittingEmptySubsequences: true) {
            let text = String(decoding: record, as: UTF8.self)
            let key: String
            let value: String
            if let newline = text.firstIndex(of: "\n") {
                key = String(text[..<newline])
                value = String(text[text.index(after: newline)...])
            } else {
                key = text
                value = ""
            }
            // `submodule.<名前>.<項目>`。名前に `.` が含まれてもよいので、最後の `.` で切る。
            guard key.hasPrefix("submodule.") else { continue }
            let rest = key.dropFirst("submodule.".count)
            guard let dot = rest.lastIndex(of: "."), dot != rest.startIndex else { continue }
            let name = String(rest[..<dot])
            let item = String(rest[rest.index(after: dot)...]).lowercased()
            if values[name] == nil { order.append(name) }
            values[name, default: [:]][item] = value
        }
        return order.compactMap { name in
            guard let path = values[name]?["path"] else { return nil }
            return SubmoduleConfig(name: name, path: path, url: values[name]?["url"], branch: values[name]?["branch"])
        }
    }

    /// `git ls-files -s -z` の出力から、サブモジュール（モード 160000）だけを取り出す。
    public static func parseGitlinks(_ data: Data) -> [Gitlink] {
        data.split(separator: 0, omittingEmptySubsequences: true).compactMap { record in
            let text = String(decoding: record, as: UTF8.self)
            guard let tab = text.firstIndex(of: "\t") else { return nil }
            let head = text[..<tab].split(separator: " ")
            guard head.count == 3, head[0] == "160000", let stage = Int(head[2]) else { return nil }
            return Gitlink(path: String(text[text.index(after: tab)...]), commit: String(head[1]), stage: stage)
        }
    }

    /// 親の `git status --porcelain=v2 -z` の出力から、サブモジュールごとの中の状態を読む。
    /// `<sub>` 欄が `N...`（サブモジュールではない）の行は読み飛ばす。
    public static func parseWorkStates(_ data: Data) throws -> [String: SubmoduleWorkState] {
        var result: [String: SubmoduleWorkState] = [:]
        let records = data.split(separator: 0, omittingEmptySubsequences: true).map { String(decoding: $0, as: UTF8.self) }
        var index = 0
        while index < records.count {
            let record = records[index]
            index += 1
            // `1 XY sub mH mI mW hH hI path` / `2 XY sub mH mI mW hH hI Xscore path`（元のパスが次の項目）/
            // `u XY sub m1 m2 m3 mW h1 h2 h3 path`
            let maxSplits: Int
            switch record.first {
            case "1": maxSplits = 8
            case "2": maxSplits = 9
            case "u": maxSplits = 10
            default: continue
            }
            let parts = record.split(separator: " ", maxSplits: maxSplits, omittingEmptySubsequences: false)
            guard parts.count == maxSplits + 1 else { throw SubmoduleParseError(line: record) }
            if record.first == "2" { index += 1 }   // 元のパスの項目
            let sub = parts[2]
            guard sub.count == 4, sub.first == "S" else { continue }
            let flags = Array(sub)
            result[String(parts[maxSplits])] = SubmoduleWorkState(
                commitChanged: flags[1] == "C", trackedModified: flags[2] == "M", hasUntracked: flags[3] == "U"
            )
        }
        return result
    }

    /// 4 つの情報源を 1 つのサブモジュール一覧にまとめる。
    public static func assemble(
        status: [SubmoduleStatusLine], configs: [SubmoduleConfig],
        gitlinks: [Gitlink], workStates: [String: SubmoduleWorkState]
    ) -> [Submodule] {
        let configByPath = Dictionary(configs.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let recordedByPath = Dictionary(
            gitlinks.filter { $0.stage == 0 }.map { ($0.path, $0.commit) }, uniquingKeysWith: { first, _ in first }
        )
        return status.map { line in
            let config = configByPath[line.path]
            let state: SubmoduleState
            switch line.prefix {
            case "U": state = .conflict
            case "-": state = .uninitialized
            default:
                if workStates[line.path]?.isDirty == true {
                    state = .dirty
                } else {
                    state = line.prefix == "+" ? .differentCommit : .upToDate
                }
            }
            let checkedOut: String?
            switch state {
            case .uninitialized, .conflict: checkedOut = nil
            default: checkedOut = line.commit
            }
            // 未初期化の行のコミットは、記録されているコミットそのもの。
            let recorded = recordedByPath[line.path] ?? (line.prefix == "-" ? line.commit : nil)
            return Submodule(
                path: line.path, name: config?.name, url: config?.url, branch: config?.branch,
                recordedCommit: state == .conflict ? nil : recorded, checkedOutCommit: checkedOut, state: state
            )
        }
    }
}
