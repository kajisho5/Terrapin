import Foundation

/// 掃除の対象の種類。
public enum CleanupTarget: Equatable, Sendable {
    /// 未追跡のファイルだけ（無視設定に当たるものは残す）。
    case untracked
    /// 無視設定に当たるファイルだけ（ビルドの生成物など。`-X`）。
    case ignoredOnly
    /// 未追跡と無視されたものの両方（`-x`）。
    case untrackedAndIgnored
}

/// 掃除の指定。
public struct CleanupOptions: Equatable, Sendable {
    public var target: CleanupTarget
    /// 未追跡のフォルダも対象にする（`-d`）。
    public var includeDirectories: Bool
    /// 取り出し済みのサブモジュール（入れ子も含む）の中も、同じ指定で掃除する。
    /// 既定は含めない（親のリポジトリの `git clean` はサブモジュールの中に入らない）。
    public var includeSubmodules: Bool

    public init(target: CleanupTarget = .untracked, includeDirectories: Bool = false, includeSubmodules: Bool = false) {
        self.target = target
        self.includeDirectories = includeDirectories
        self.includeSubmodules = includeSubmodules
    }
}

/// 消える（消えた）ものの 1 件。
public struct CleanupEntry: Equatable, Sendable {
    /// リポジトリの最上位からの相対パス（フォルダのときも末尾の `/` は含まない）。
    public let path: String
    public let isDirectory: Bool

    public init(path: String, isDirectory: Bool) {
        self.path = path
        self.isDirectory = isDirectory
    }
}

/// `git clean` の出力を読む。
public enum CleanupParser {
    /// 1 行分の出力から、`prefix`（`Would remove ` など）に続くパスを取り出す。prefix で始まらない行は nil。
    /// 空白や日本語はそのまま出力されるが、`"` `\` や制御文字を含むパスだけは C 言語風の引用（`"a\"b"`）になるので戻す。
    static func entry(fromLine line: String, prefix: String) -> CleanupEntry? {
        guard line.hasPrefix(prefix) else { return nil }
        var raw = String(line.dropFirst(prefix.count))
        if raw.count >= 2, raw.hasPrefix("\""), raw.hasSuffix("\"") {
            raw = unquote(String(raw.dropFirst().dropLast()))
        }
        guard !raw.isEmpty else { return nil }
        let isDirectory = raw.hasSuffix("/")
        if isDirectory { raw.removeLast() }
        return CleanupEntry(path: raw, isDirectory: isDirectory)
    }

    /// お試し実行（`git clean -n`）の出力。`Would remove <path>` の行だけを拾う
    /// （入れ子の別リポジトリを飛ばす `Would skip repository …` は消えないので含めない）。
    public static func parseDryRun(_ data: Data) -> [CleanupEntry] {
        ToolsSupport.lines(data).compactMap { entry(fromLine: $0, prefix: "Would remove ") }
    }

    /// 実行（`git clean -f`）の出力。`Removing <path>` の行だけを拾う。
    public static func parseRemoved(_ data: Data) -> [CleanupEntry] {
        ToolsSupport.lines(data).compactMap { entry(fromLine: $0, prefix: "Removing ") }
    }

    /// git の C 風の引用（`\\` `\"` `\t` `\n` と 8 進数 `\303\244`）を元に戻す。
    static func unquote(_ text: String) -> String {
        var bytes: [UInt8] = []
        let source = Array(text.utf8)
        var index = 0
        while index < source.count {
            let byte = source[index]
            guard byte == 0x5C, index + 1 < source.count else {
                bytes.append(byte)
                index += 1
                continue
            }
            let next = source[index + 1]
            switch next {
            case UInt8(ascii: "a"): bytes.append(0x07); index += 2
            case UInt8(ascii: "b"): bytes.append(0x08); index += 2
            case UInt8(ascii: "f"): bytes.append(0x0C); index += 2
            case UInt8(ascii: "n"): bytes.append(0x0A); index += 2
            case UInt8(ascii: "r"): bytes.append(0x0D); index += 2
            case UInt8(ascii: "t"): bytes.append(0x09); index += 2
            case UInt8(ascii: "v"): bytes.append(0x0B); index += 2
            case UInt8(ascii: "0")...UInt8(ascii: "7"):
                var value = 0
                var length = 0
                while length < 3, index + 1 + length < source.count,
                      (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(source[index + 1 + length]) {
                    value = value * 8 + Int(source[index + 1 + length] - UInt8(ascii: "0"))
                    length += 1
                }
                bytes.append(UInt8(truncatingIfNeeded: value))
                index += 1 + length
            default:
                bytes.append(next)   // `\\` と `\"`
                index += 2
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

public struct CleanupService: Sendable {
    /// 出力の「Would remove」「Removing」は翻訳されるため、`LC_ALL=C` の実行役で読む。
    private let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = ToolsSupport.englishRunner(from: runner)
    }

    /// お試し実行。何も消さずに、消える予定のものの一覧を返す（`git clean -n` 相当）。
    /// 別のリポジトリが入れ子になったフォルダは、実行しても消えないので一覧に含まれない。
    /// `includeSubmodules` のときは、サブモジュールの中のものも、最上位からの相対パス（`vendor/sample-lib/tmp.txt`）で含める。
    public func preview(root: String, options: CleanupOptions = CleanupOptions()) async throws -> [CleanupEntry] {
        var entries: [CleanupEntry] = []
        for prefix in try await cleanRoots(root: root, options: options) {
            let folder = prefix.isEmpty ? root : (root as NSString).appendingPathComponent(prefix)
            let result = try await runner.run(Self.arguments(options, dryRun: true), in: folder, readOnly: true)
            entries += CleanupParser.parseDryRun(result.stdout).map { Self.prefixed($0, with: prefix) }
        }
        return entries
    }

    /// 実際に消す（`git clean -f`）。**取り消せない**: 未追跡・無視されたファイルは git の履歴に無いので、
    /// 消えたものは git では戻せない。「ゴミ箱へ移す」のような安全策は呼び出し側（画面）で、
    /// `preview` の一覧を使って行うこと。消したものの一覧を返す。
    @discardableResult
    public func execute(root: String, options: CleanupOptions = CleanupOptions()) async throws -> [CleanupEntry] {
        var entries: [CleanupEntry] = []
        for prefix in try await cleanRoots(root: root, options: options) {
            let folder = prefix.isEmpty ? root : (root as NSString).appendingPathComponent(prefix)
            let result = try await runner.run(Self.arguments(options, dryRun: false), in: folder)
            entries += CleanupParser.parseRemoved(result.stdout).map { Self.prefixed($0, with: prefix) }
        }
        return entries
    }

    /// 掃除する場所の一覧（最上位からの相対パス。最上位自身は空文字）。
    private func cleanRoots(root: String, options: CleanupOptions) async throws -> [String] {
        guard options.includeSubmodules else { return [""] }
        return [""] + (try await checkedOutSubmodules(root: root, prefix: ""))
    }

    /// 取り出し済みのサブモジュールの場所を、入れ子もたどって集める（最上位からの相対パス）。
    /// 索引の gitlink（mode 160000）のうち、中に `.git` があるものだけ（初期化していないものは空のフォルダなので飛ばす）。
    func checkedOutSubmodules(root: String, prefix: String) async throws -> [String] {
        let folder = prefix.isEmpty ? root : (root as NSString).appendingPathComponent(prefix)
        let result = try await runner.run(["ls-files", "-z", "--stage"], in: folder, readOnly: true)
        var found: [String] = []
        for path in Self.gitlinkPaths(result.stdout) {
            let relative = prefix.isEmpty ? path : prefix + "/" + path
            let dotGit = ((root as NSString).appendingPathComponent(relative) as NSString).appendingPathComponent(".git")
            guard FileManager.default.fileExists(atPath: dotGit) else { continue }
            found.append(relative)
            found += try await checkedOutSubmodules(root: root, prefix: relative)
        }
        return found
    }

    /// `git ls-files -z --stage` の出力（`<mode> <object> <stage>\t<path>` が NUL 区切り）から、gitlink のパスだけを取り出す。
    static func gitlinkPaths(_ data: Data) -> [String] {
        String(decoding: data, as: UTF8.self).split(separator: "\0").compactMap { record in
            guard record.hasPrefix("160000 "), let tab = record.firstIndex(of: "\t") else { return nil }
            let path = String(record[record.index(after: tab)...])
            return path.isEmpty ? nil : path
        }
    }

    static func prefixed(_ entry: CleanupEntry, with prefix: String) -> CleanupEntry {
        prefix.isEmpty ? entry : CleanupEntry(path: prefix + "/" + entry.path, isDirectory: entry.isDirectory)
    }

    static func arguments(_ options: CleanupOptions, dryRun: Bool) -> [String] {
        var arguments = ["clean", dryRun ? "-n" : "-f"]
        if options.includeDirectories { arguments.append("-d") }
        switch options.target {
        case .untracked: break
        case .ignoredOnly: arguments.append("-X")
        case .untrackedAndIgnored: arguments.append("-x")
        }
        return arguments
    }
}
