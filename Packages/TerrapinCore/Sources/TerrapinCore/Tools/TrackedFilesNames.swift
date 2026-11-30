import Foundation

/// 名前変更・移動の前に、移動先の名前がぶつからないかを調べる（git は呼ばない）。
///
/// macOS の既定のファイルシステム（APFS の大文字小文字を区別しない設定）では、
/// `README.md` と `readme.md` は同じ名前として扱われる。git は区別するので、
/// そのまま進めると「移動先が既にある」で失敗するか、大文字小文字だけが違う 2 つのファイルが記録されてしまう。
public enum TrackedFileNames {
    /// 移動先の名前の衝突。
    public enum Conflict: Equatable, Sendable {
        /// まったく同じ名前が既にある。
        case sameName(existing: String)
        /// 大文字小文字だけが違う名前が既にある。
        case caseOnly(existing: String)

        public var existing: String {
            switch self {
            case .sameName(let existing), .caseOnly(let existing): return existing
            }
        }

        /// 画面に出す説明（どのフォルダかは呼び出し側で添える）。
        public func message(for newName: String) -> String {
            switch self {
            case .sameName(let existing):
                return tr("同じ名前の「\(existing)」が既にあります。")
            case .caseOnly(let existing):
                return tr("大文字小文字だけが違う「\(existing)」が既にあります。")
                    + tr("macOS の既定のファイルシステムでは「\(newName)」と同じ名前として扱われるため、このままでは変更できません。")
            }
        }
    }

    /// 2 つの名前が、大文字小文字を区別しないファイルシステムで同じ名前になるか。
    /// Unicode の正規化の違い（濁点が合成済みか分解済みか）も同じとみなす（APFS と同じ扱い）。
    public static func isSameOnCaseInsensitiveFileSystem(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive]) == .orderedSame
    }

    /// 1 つの名前が、移動先にある名前とぶつかるか。
    /// - Parameters:
    ///   - newName: 移動・変更後の名前（フォルダ部分を含まない）。
    ///   - existingNames: 移動先のフォルダにある名前（作業ツリーと索引の両方）。
    ///   - ownName: 同じフォルダの中で名前を変えるときの、いまの名前。自分自身とはぶつからないものとして扱う
    ///     （大文字小文字だけの名前変更のため）。別のフォルダへ移すときは nil。
    public static func conflict(newName: String, existingNames: [String], ownName: String? = nil) -> Conflict? {
        let others = existingNames.filter { name in
            guard let ownName else { return true }
            return name != ownName
        }
        if let same = others.first(where: { $0 == newName }) {
            return .sameName(existing: same)
        }
        if let similar = others.first(where: { isSameOnCaseInsensitiveFileSystem($0, newName) }) {
            return .caseOnly(existing: similar)
        }
        return nil
    }

    /// 移動の計画で見つかった問題。
    public enum MoveProblem: Equatable, Sendable {
        /// 移す先が、移すフォルダ自身かその中。
        case intoItself(source: String)
        /// すでに移動先のフォルダにある。
        case alreadyInFolder(source: String)
        /// 移動先の名前とぶつかる。
        case conflict(source: String, Conflict)
        /// 選んだものどうしが、移動先で同じ名前（または大文字小文字だけ違う名前）になる。
        case sourcesCollide(first: String, second: String)

        public var message: String {
            switch self {
            case .intoItself(let source):
                return tr("「\(source)」を、そのフォルダ自身やその中へは移せません。")
            case .alreadyInFolder(let source):
                return tr("「\(source)」はすでに移動先のフォルダにあります。")
            case .conflict(let source, let conflict):
                return tr("「\(source)」: 移動先のフォルダに") + conflict.message(for: TrackedFileNames.name(of: source))
            case .sourcesCollide(let first, let second):
                return tr("「\(first)」と「\(second)」は、移動先で同じ名前になります（macOS の既定では大文字小文字を区別しません）。")
            }
        }
    }

    /// パスの最後の名前。
    public static func name(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    /// パスのフォルダ部分（最上位なら空文字列）。
    public static func folder(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// フォルダへ移したあとのパス。`folder` が空なら最上位。
    public static func destinationPath(source: String, folder: String) -> String {
        folder.isEmpty ? name(of: source) : folder + "/" + name(of: source)
    }

    /// 移動の前の検査。問題が無ければ空。
    /// - Parameters:
    ///   - sources: 移すもの（リポジトリの最上位からの相対パス）。
    ///   - folder: 移動先のフォルダ（`normalizeFolder` を通したもの。最上位は空文字列）。
    ///   - existingNames: 移動先のフォルダにある名前。
    public static func moveProblems(sources: [String], folder: String, existingNames: [String]) -> [MoveProblem] {
        var problems: [MoveProblem] = []
        var accepted: [String] = []
        for source in sources {
            if folder == source || folder.hasPrefix(source + "/") {
                problems.append(.intoItself(source: source))
                continue
            }
            if Self.folder(of: source) == folder {
                problems.append(.alreadyInFolder(source: source))
                continue
            }
            let newName = name(of: source)
            if let conflict = conflict(newName: newName, existingNames: existingNames) {
                problems.append(.conflict(source: source, conflict))
                continue
            }
            if let earlier = accepted.first(where: { isSameOnCaseInsensitiveFileSystem(name(of: $0), newName) }) {
                problems.append(.sourcesCollide(first: earlier, second: source))
                continue
            }
            accepted.append(source)
        }
        return problems
    }

    /// 入力された移動先のフォルダ（リポジトリの最上位からの相対パス）を整える。
    /// 前後の空白と `/` を除き、続いた `/` を 1 つにまとめる。最上位は空文字列。
    /// - Throws: `..` や `.git` を含む、絶対パスなど、リポジトリの中を指さないとき `ToolsInputError`。
    public static func normalizeFolder(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            throw ToolsInputError(tr("移動先はリポジトリの最上位からの相対パスで入力してください: \(trimmed)"))
        }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        for component in components {
            if component == "." || component == ".." {
                throw ToolsInputError(tr("移動先に . や .. は使えません: \(trimmed)"))
            }
            if isSameOnCaseInsensitiveFileSystem(component, ".git") {
                throw ToolsInputError(tr("移動先に .git は使えません: \(trimmed)"))
            }
        }
        return components.joined(separator: "/")
    }

    /// `git ls-files -z` の出力から、追跡中のファイルを含むフォルダの一覧を作る（途中のフォルダも含む）。
    /// 最上位（空文字列）は含めない。並びは名前の順。
    public static func trackedFolders(lsFilesOutput data: Data) -> [String] {
        var folders = Set<String>()
        for record in data.split(separator: 0, omittingEmptySubsequences: true) {
            var folder = Self.folder(of: String(decoding: record, as: UTF8.self))
            while !folder.isEmpty, folders.insert(folder).inserted {
                folder = Self.folder(of: folder)
            }
        }
        return folders.sorted()
    }

    /// `git ls-files -z -- <フォルダ>/` の出力から、そのフォルダの直下にある名前を取り出す。
    /// - Parameter folder: フォルダ（最上位は空文字列）。
    public static func childNames(lsFilesOutput data: Data, folder: String) -> [String] {
        let prefix = folder.isEmpty ? "" : folder + "/"
        var names: [String] = []
        var seen = Set<String>()
        for record in data.split(separator: 0, omittingEmptySubsequences: true) {
            let path = String(decoding: record, as: UTF8.self)
            guard path.hasPrefix(prefix) else { continue }
            let rest = path.dropFirst(prefix.count)
            guard let first = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true).first else { continue }
            let name = String(first)
            if seen.insert(name).inserted { names.append(name) }
        }
        return names
    }
}
