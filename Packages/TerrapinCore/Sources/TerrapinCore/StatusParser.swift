import Foundation
import TerrapinIPC

/// `git status --porcelain=v2 -z` の 1 件。
public struct StatusEntry: Equatable, Sendable {
    /// リポジトリの最上位からの相対パス（末尾の `/` は除いてある）。
    public let path: String
    public let state: BadgeState
    /// 未追跡・無視のフォルダ（git が中身を列挙せずフォルダ 1 行で返したもの）。
    public let isDirectory: Bool
    /// 索引側と作業ツリー側の状態を表す 2 文字（未追跡は "??"、無視は "!!"）。
    public let xy: String
    /// リネーム・コピーのときの元のパス。
    public let originalPath: String?
    /// サブモジュールの行のとき、その中の状態（`<sub>` 欄 `S<c><m><u>`）。サブモジュールでなければ nil。
    public let submodule: SubmoduleWorkState?

    public init(
        path: String, state: BadgeState, isDirectory: Bool = false, xy: String, originalPath: String? = nil,
        submodule: SubmoduleWorkState? = nil
    ) {
        self.path = path
        self.state = state
        self.isDirectory = isDirectory
        self.xy = xy
        self.originalPath = originalPath
        self.submodule = submodule
    }
}

public struct StatusReport: Equatable, Sendable {
    /// 現在のブランチ名。ブランチ上にいない（detached）ときは nil。
    public var branch: String?
    public var entries: [StatusEntry]
    /// 上流との差（`# branch.ab +<ahead> -<behind>`）。上流が無い・見つからないときは git がこの行を出さないので nil。
    public var ahead: Int?
    public var behind: Int?

    public init(branch: String? = nil, entries: [StatusEntry] = [], ahead: Int? = nil, behind: Int? = nil) {
        self.branch = branch
        self.entries = entries
        self.ahead = ahead
        self.behind = behind
    }
}

public struct StatusParseError: Error, Equatable {
    public let record: String
}

public enum StatusParser {
    /// NUL 区切りの出力を読む。
    public static func parse(_ data: Data) throws -> StatusReport {
        var report = StatusReport()
        // 区切りと ASCII の判定はバイト列のまま行う。ASCII だけの行は、後でパスを正規化するときに Foundation を通さない。
        var records: [String] = []
        var asciiFlags: [Bool] = []
        NULSeparatedRecords.forEach(in: data) { bytes, isASCII in
            records.append(NULSeparatedRecords.string(bytes))
            asciiFlags.append(isASCII)
        }
        var index = 0
        while index < records.count {
            let record = records[index]
            let isASCII = asciiFlags[index]
            index += 1
            guard let kind = record.first else { continue }
            switch kind {
            case "#":
                if record.hasPrefix("# branch.head ") {
                    let name = String(record.dropFirst("# branch.head ".count))
                    report.branch = name == "(detached)" ? nil : name
                } else if record.hasPrefix("# branch.ab ") {
                    let counts = try aheadBehind(record)
                    report.ahead = counts.ahead
                    report.behind = counts.behind
                }
            case "1":
                let fields = try split(record, fieldCount: 8)
                report.entries.append(changed(
                    path: fields.rest, xy: fields.head[1], sub: fields.head[2], originalPath: nil, isASCII: isASCII
                ))
            case "2":
                let fields = try split(record, fieldCount: 9)
                guard index < records.count else { throw StatusParseError(record: record) }
                let original = normalize(records[index], isASCII: asciiFlags[index])
                index += 1
                report.entries.append(changed(
                    path: fields.rest, xy: fields.head[1], sub: fields.head[2], originalPath: original, isASCII: isASCII
                ))
            case "u":
                let fields = try split(record, fieldCount: 10)
                report.entries.append(StatusEntry(
                    path: normalize(fields.rest, isASCII: isASCII), state: .conflict, xy: fields.head[1],
                    submodule: submoduleState(fields.head[2])
                ))
            case "?":
                report.entries.append(listed(record, state: .untracked, xy: "??", isASCII: isASCII))
            case "!":
                report.entries.append(listed(record, state: .ignored, xy: "!!", isASCII: isASCII))
            default:
                throw StatusParseError(record: record)
            }
        }
        return report
    }

    /// `# branch.ab +2 -1` を読む。
    private static func aheadBehind(_ record: String) throws -> (ahead: Int, behind: Int) {
        let parts = record.dropFirst("# branch.ab ".count).split(separator: " ")
        guard parts.count == 2, parts[0].hasPrefix("+"), parts[1].hasPrefix("-"),
              let ahead = Int(parts[0].dropFirst()), let behind = Int(parts[1].dropFirst()), ahead >= 0, behind >= 0
        else { throw StatusParseError(record: record) }
        return (ahead, behind)
    }

    /// 先頭の `fieldCount` 個を空白で切り出し、残り全部をパスとして返す（パスに空白があってもよい）。
    private static func split(_ record: String, fieldCount: Int) throws -> (head: [String], rest: String) {
        let parts = record.split(separator: " ", maxSplits: fieldCount, omittingEmptySubsequences: false)
        guard parts.count == fieldCount + 1, parts[1].count == 2 else { throw StatusParseError(record: record) }
        return (parts.prefix(fieldCount).map(String.init), String(parts[fieldCount]))
    }

    private static func changed(
        path: String, xy: String, sub: String, originalPath: String?, isASCII: Bool
    ) -> StatusEntry {
        let submodule = submoduleState(sub)
        // 新規にステージしたものは「追加」、それ以外の変更・削除・リネームは「変更」。
        var state: BadgeState = xy.first == "A" ? .added : .modified
        // サブモジュールの中に未追跡のファイルがあるだけなら、親ではコミットできるものが無いので「未追跡」。
        if let submodule, xy.first == ".", submodule.hasUntracked, !submodule.commitChanged, !submodule.trackedModified {
            state = .untracked
        }
        return StatusEntry(
            path: normalize(path, isASCII: isASCII), state: state, xy: xy, originalPath: originalPath, submodule: submodule
        )
    }

    /// `<sub>` 欄を読む。`N...`（サブモジュールではない）なら nil。
    private static func submoduleState(_ field: String) -> SubmoduleWorkState? {
        let flags = Array(field)
        guard flags.count == 4, flags[0] == "S" else { return nil }
        return SubmoduleWorkState(commitChanged: flags[1] == "C", trackedModified: flags[2] == "M", hasUntracked: flags[3] == "U")
    }

    private static func listed(_ record: String, state: BadgeState, xy: String, isASCII: Bool) -> StatusEntry {
        var path = String(record.dropFirst(2))
        let isDirectory = path.hasSuffix("/")
        if isDirectory { path.removeLast() }
        return StatusEntry(path: normalize(path, isASCII: isASCII), state: state, isDirectory: isDirectory, xy: xy)
    }

    /// パスを正規化（NFC）する。行全体が ASCII だけなら、その一部であるパスも変わらないので Foundation を通さない。
    private static func normalize(_ path: String, isASCII: Bool) -> String {
        NULSeparatedRecords.normalizedPath(path, isASCII: isASCII)
    }
}
