import Foundation

/// Clone 画面で使う、URL の判定とフォルダ名の決め方。
public enum CloneURL {
    /// git の URL らしい文字列か。
    /// `https://…` `http://…` `ssh://…` `git://…` `file://…`、`git@host:path` 形式、または末尾が `.git` のもの。
    /// 空白や改行を含む文字列は URL とみなさない。
    public static func looksLikeGitURL(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(where: { $0.isWhitespace || $0.isNewline }) else { return false }
        let lower = value.lowercased()
        for scheme in ["https://", "http://", "ssh://", "git://", "file://"] where lower.hasPrefix(scheme) {
            return value.count > scheme.count
        }
        if isScpLike(value) { return true }
        if lower.hasSuffix(".git"), value.count > 4, value.contains("/") || value.contains(":") { return true }
        return false
    }

    /// クリップボードの文字列から、Clone に入れる URL を取り出す。URL らしくなければ nil。
    public static func candidate(fromClipboard text: String?) -> String? {
        guard let text else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return looksLikeGitURL(value) ? value : nil
    }

    /// URL から、保存先の既定のフォルダ名を決める（末尾の `/` と `.git` を除いた最後の部分）。決められなければ nil。
    public static func defaultFolderName(for url: String) -> String? {
        var value = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        if value.lowercased().hasSuffix(".git") { value = String(value.dropLast(4)) }
        while value.hasSuffix("/") { value.removeLast() }
        // `git@host:repo` のように `/` が無いときは `:` の後ろ、`/` があるときは最後の `/` の後ろ。
        let separators: Set<Character> = ["/", ":", "\\"]
        let name: String
        if let index = value.lastIndex(where: { separators.contains($0) }) {
            name = String(value[value.index(after: index)...])
        } else {
            name = value
        }
        return isUsableFolderName(name) ? name : nil
    }

    /// フォルダ名として使えるか（空、`.` `..`、区切り文字や NUL を含むものは不可）。
    public static func isUsableFolderName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else { return false }
        return !trimmed.contains(where: { $0 == "/" || $0 == "\0" || $0 == ":" })
    }

    private static func isScpLike(_ value: String) -> Bool {
        // user@host:path（user・host・path が空でなく、`://` ではない）
        guard !value.contains("://"), let at = value.firstIndex(of: "@"),
              let colon = value[at...].firstIndex(of: ":") else { return false }
        let user = value[..<at]
        let host = value[value.index(after: at)..<colon]
        let path = value[value.index(after: colon)...]
        return !user.isEmpty && !host.isEmpty && !path.isEmpty && !host.contains("/")
    }
}

/// `.gitignore` に足すパターンの候補。
public struct IgnoreCandidate: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case fileName
        case fileExtension
        case folder
    }

    public let kind: Kind
    /// `.gitignore` に書く行。
    public let pattern: String
    /// 画面に出す説明（日本語）。
    public let summary: String

    public init(kind: Kind, pattern: String, summary: String) {
        self.kind = kind
        self.pattern = pattern
        self.summary = summary
    }
}

public enum IgnorePatterns {
    /// 1 つのパスに対する候補。
    /// - Parameters:
    ///   - path: リポジトリの最上位からの相対パス。
    ///   - isDirectory: フォルダか。
    public static func candidates(forRelativePath path: String, isDirectory: Bool) -> [IgnoreCandidate] {
        var clean = path
        while clean.hasSuffix("/") { clean.removeLast() }
        while clean.hasPrefix("/") { clean.removeFirst() }
        guard !clean.isEmpty else { return [] }
        let name = clean.split(separator: "/").last.map(String.init) ?? clean
        var result: [IgnoreCandidate] = []

        if isDirectory {
            result.append(IgnoreCandidate(
                kind: .folder, pattern: "/" + escape(clean) + "/", summary: tr("このフォルダごと（\(clean)/）")
            ))
            if name != clean {
                result.append(IgnoreCandidate(
                    kind: .folder, pattern: escape(name) + "/",
                    summary: tr("どこにあっても「\(name)」という名前のフォルダ")
                ))
            }
            return result
        }

        result.append(IgnoreCandidate(
            kind: .fileName, pattern: escape(name), summary: tr("このファイル名だけ（\(name)）")
        ))
        if let ext = fileExtension(of: name) {
            result.append(IgnoreCandidate(
                kind: .fileExtension, pattern: "*." + escape(ext), summary: tr("同じ拡張子すべて（*.\(ext)）")
            ))
        }
        if let slash = clean.lastIndex(of: "/") {
            let folder = String(clean[..<slash])
            result.append(IgnoreCandidate(
                kind: .folder, pattern: "/" + escape(folder) + "/", summary: tr("入っているフォルダごと（\(folder)/）")
            ))
        }
        return result
    }

    /// 拡張子（先頭が `.` だけのファイル名や、`.` で終わる名前には無い）。
    static func fileExtension(of name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let ext = String(name[name.index(after: dot)...])
        return ext.isEmpty ? nil : ext
    }

    /// パターンの特殊文字（`* ? [ ] \`）と、行頭の `#` `!` ・空白、行末の空白を、文字どおりの意味にする。
    public static func escape(_ text: String) -> String {
        var result = ""
        for character in text {
            if "*?[]\\".contains(character) { result.append("\\") }
            result.append(character)
        }
        if result.hasPrefix("#") || result.hasPrefix("!") || result.hasPrefix(" ") {
            result = "\\" + result
        }
        // 行末の空白は git に無視されるので、`\ ` にして残す。
        var trailing = 0
        for character in result.reversed() {
            if character == " " { trailing += 1 } else { break }
        }
        if trailing > 0 {
            result.removeLast(trailing)
            result += String(repeating: "\\ ", count: trailing)
        }
        return result
    }
}

/// Revert の対象を決める。
public enum RevertTargets {
    /// 選んだパスの下にある、変更されたファイル（追跡中のもの）。未追跡と無視は含めない。
    /// - Parameters:
    ///   - selected: リポジトリの最上位からの相対パス。空文字列はリポジトリ全体。末尾の `/` は無視する。
    ///   - entries: `StatusParser` が返した一覧。
    public static func changedEntries(selected: [String], entries: [StatusEntry]) -> [StatusEntry] {
        let roots = selected.map { path -> String in
            var value = path.precomposedStringWithCanonicalMapping
            while value.hasSuffix("/") { value.removeLast() }
            return value
        }
        var seen = Set<String>()
        var result: [StatusEntry] = []
        for entry in entries where entry.state != .untracked && entry.state != .ignored {
            let covered = roots.contains { root in
                root.isEmpty || entry.path == root || entry.path.hasPrefix(root + "/")
            }
            if covered, seen.insert(entry.path).inserted { result.append(entry) }
        }
        return result.sorted { $0.path < $1.path }
    }
}
