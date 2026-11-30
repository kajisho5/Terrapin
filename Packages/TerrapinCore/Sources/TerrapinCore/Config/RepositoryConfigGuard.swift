import Foundation

// 自動の読み取り（Finder のバッジのための `git status` など）で、リポジトリの設定に書かれたプログラムを動かさない。
//
// 確かめた事実（git 2.43.0、Linux。`docs/DESIGN.md` の「自動の読み取りとリポジトリの設定」に表がある）:
// - `--no-optional-locks status`（と `ls-files`）でも、リポジトリの設定の `core.fsmonitor`（フックのパス）は実行される。
//   `include.path` で読ませた外のファイル、`config.worktree`、サブモジュールの設定に書いたものも同じ。
// - `.gitattributes` / `info/attributes` と組み合わせた `filter.<名前>.clean` と `filter.<名前>.process` は、
//   中身を確かめ直すファイル（時刻だけ変わったものなど）があると実行される。サブモジュールの設定のものも。
// - フック（`core.hooksPath` を含む）・`core.pager`・`diff.external`・textconv・`core.sshCommand`・`core.editor`・
//   `credential.helper`・`remote.*.uploadpack` などは、自動の読み取りの引数では実行されなかった。
// - `-c` で渡した値は、どの設定ファイルの値よりも優先され（git-config の「command」の範囲）、
//   サブモジュールの中で動く git にも引き継がれる（`-c core.fsmonitor=false` でサブモジュールのフックも止まった）。
// - 空の値（`-c filter.x.clean=`）にすると、そのフィルターは使われない（`required` が真だと失敗になるので偽にする）。
//   空の `process` は、同じ名前の `clean` も使わせなくする（process が設定されていると clean を見ない）。
// - `git ls-files` も、索引を読むときにリポジトリの設定の fsmonitor のフックを動かした。`rev-parse`・`git config` は動かさなかった。
//
// 根拠の文書:
// - https://git-scm.com/docs/git#_security （リポジトリの設定とフックは任意のコマンドを動かしうる）
// - https://git-scm.com/docs/git-config#SCOPES （system・global・command は「保護された設定」。-c が最も優先）
// - https://git-scm.com/docs/git-config#Documentation/git-config.txt-corefsmonitor
// - https://git-scm.com/docs/gitattributes#_filter

/// リポジトリの設定（local・worktree の範囲と、サブモジュールの設定）に書かれた、自動の読み取りで動きうるプログラムの設定。
public struct RepositoryProgramSettings: Equatable, Sendable {
    /// 設定 1 つ。
    public struct Entry: Equatable, Sendable {
        /// 設定の名前（`core.fsmonitor`、`filter.<名前>.clean` など）。
        public let key: String
        public let value: String
        /// どこに書かれていたか（`local`・`worktree`・サブモジュールの設定ファイルのパス）。
        public let location: String

        public init(key: String, value: String, location: String) {
            self.key = key
            self.value = value
            self.location = location
        }
    }

    /// 見つかった設定（見つかった順）。
    public let entries: [Entry]
    /// 自動の読み取りで git に足す引数（`-c 名前=値` の並び）。何も無ければ空。
    public let overrideArguments: [String]

    public init(entries: [Entry], overrideArguments: [String]) {
        self.entries = entries
        self.overrideArguments = overrideArguments
    }

    public static let none = RepositoryProgramSettings(entries: [], overrideArguments: [])

    public var isEmpty: Bool { entries.isEmpty }
}

/// リポジトリの設定を確かめた結果、自動の読み取りを安全に行えない。
public enum RepositoryConfigGuardError: Error, Equatable, Sendable {
    /// フィルターの名前に `=` が含まれ、`-c 名前=値` で上書きできない（git は最初の `=` で名前と値を分ける）。
    case filterNameCannotBeOverridden(String)
}

/// 自動の読み取りの前に、リポジトリの設定を確かめて、プログラムを動かさないための引数を決める。
///
/// 利用者が信頼したリポジトリ（Terrapin の設定に保存。リポジトリの中には書かない）は、確かめずにそのまま読む。
/// 利用者が画面で押す操作（Commit・Diff・Pull など）には使わない（ターミナルの git と同じ動きにする）。
public actor RepositoryConfigGuard {
    /// 範囲つきで読む設定の名前（正規表現。`git config --get-regexp` は名前を小文字にして比べる）。
    static let keyPattern = #"^(core\.fsmonitor|filter\..+\.(clean|smudge|process|required))$"#
    static let scopedArguments = ["config", "--show-scope", "-z", "--get-regexp", keyPattern]
    static let commonDirArguments = ["rev-parse", "--git-common-dir"]
    /// 利用者自身・管理者の設定とみなす範囲（git の「保護された設定」）。
    static let trustedScopes: Set<String> = ["system", "global", "command"]
    static let filterCommandKeys = ["clean", "smudge", "process"]
    /// サブモジュールの入れ子をたどる深さの上限（`.git/modules/a/modules/b/...`）。
    static let maxSubmoduleDepth = 8

    private var trustedRoots: Set<String>
    /// `git rev-parse --git-common-dir` の結果（リポジトリごとに変わらない）。
    private var commonDirectories: [String: String] = [:]
    /// サブモジュールの設定ファイルごとの、読んだときの目印と中身。
    private var submoduleFiles: [String: (signature: FileSignature, entries: [(key: String, value: String)])] = [:]

    public init(trustedRoots: Set<String> = []) {
        self.trustedRoots = trustedRoots
    }

    public func setTrustedRoots(_ roots: Set<String>) {
        trustedRoots = roots
    }

    public func isTrusted(_ root: String) -> Bool {
        trustedRoots.contains(root)
    }

    /// 自動の読み取りで git に足す引数。信頼したリポジトリでは空。
    /// - Throws: 設定を読めなかったとき（読めないまま状態を読むと、プログラムが動きうるので止める）。
    public func overrideArguments(root: String, runner: GitRunner) async throws -> [String] {
        guard !trustedRoots.contains(root) else { return [] }
        return try await inspect(root: root, runner: runner).overrideArguments
    }

    /// リポジトリの設定を確かめる（信頼したかどうかに関わらず。設定画面の表示に使う）。
    public func inspect(root: String, runner: GitRunner) async throws -> RepositoryProgramSettings {
        let scoped = try await Self.readScoped(root: root, runner: runner)
        var submodules: [(file: String, entries: [(key: String, value: String)])] = []
        for file in try await submoduleConfigFiles(root: root, runner: runner) {
            submodules.append((file, try await submoduleEntries(file: file, root: root, runner: runner)))
        }
        return try Self.settings(scoped: scoped, submodules: submodules)
    }

    // MARK: - 判定（git を呼ばない）

    /// 読んだ設定から、見つかった設定と足す引数を決める。
    /// - Throws: 上書きできない名前のフィルターがあれば `RepositoryConfigGuardError`（そのまま読むと動きうるので止める）。
    ///
    /// - `core.fsmonitor`: リポジトリで最後に効く値が local・worktree のフック（真偽値でない）か、
    ///   サブモジュールのどれかにフックがあれば `-c core.fsmonitor=false`。組み込みの監視（真偽値）はそのまま。
    /// - フィルター: local・worktree かサブモジュールに書かれた clean・smudge・process を、利用者自身の範囲
    ///   （system・global・command）の同じ名前の値があればその値、無ければ空にし、その名前の `required` を利用者自身の値か
    ///   false にする。書かれていない項目は上書きしない（空の process は clean も止めてしまうため。git の convert.c の決まり）。
    static func settings(
        scoped: [(scope: String, key: String, value: String)],
        submodules: [(file: String, entries: [(key: String, value: String)])]
    ) throws -> RepositoryProgramSettings {
        var entries: [RepositoryProgramSettings.Entry] = []
        /// 名前と、書かれていた項目（clean・smudge・process）。出てきた順。
        var untrustedFilters: [(name: String, subkeys: Set<String>)] = []
        var disablesFSMonitor = false

        /// フィルターのプログラムの設定なら覚えて true を返す（`required` だけはプログラムではないので false）。
        func noteFilter(_ key: String) -> Bool {
            guard let name = filterName(key), let subkey = filterCommandKeys.first(where: { key == "filter.\(name).\($0)" })
            else { return false }
            if let index = untrustedFilters.firstIndex(where: { $0.name == name }) {
                untrustedFilters[index].subkeys.insert(subkey)
            } else {
                untrustedFilters.append((name, [subkey]))
            }
            return true
        }

        for item in scoped where !trustedScopes.contains(item.scope) {
            if item.key == "core.fsmonitor" {
                guard case .hook = FSMonitorConfigValue(configValue: item.value) else { continue }
                entries.append(.init(key: item.key, value: item.value, location: item.scope))
            } else if noteFilter(item.key) {
                entries.append(.init(key: item.key, value: item.value, location: item.scope))
            }
        }
        // 最後に効く値が、リポジトリの設定のフックか。
        if let last = scoped.last(where: { $0.key == "core.fsmonitor" }), !trustedScopes.contains(last.scope),
           case .hook = FSMonitorConfigValue(configValue: last.value) {
            disablesFSMonitor = true
        }
        for submodule in submodules {
            for item in submodule.entries {
                if item.key == "core.fsmonitor" {
                    guard case .hook = FSMonitorConfigValue(configValue: item.value) else { continue }
                    entries.append(.init(key: item.key, value: item.value, location: submodule.file))
                    disablesFSMonitor = true
                } else if noteFilter(item.key) {
                    entries.append(.init(key: item.key, value: item.value, location: submodule.file))
                }
            }
        }

        var arguments: [String] = []
        if disablesFSMonitor { arguments += ["-c", "core.fsmonitor=false"] }
        for (name, subkeys) in untrustedFilters {
            if name.contains("=") { throw RepositoryConfigGuardError.filterNameCannotBeOverridden(name) }
            func trustedValue(_ subkey: String) -> String? {
                scoped.last { trustedScopes.contains($0.scope) && $0.key == "filter.\(name).\(subkey)" }?.value
            }
            for subkey in filterCommandKeys where subkeys.contains(subkey) {
                arguments += ["-c", "filter.\(name).\(subkey)=\(trustedValue(subkey) ?? "")"]
            }
            arguments += ["-c", "filter.\(name).required=\(trustedValue("required") ?? "false")"]
        }
        return RepositoryProgramSettings(entries: entries, overrideArguments: arguments)
    }

    /// `filter.<名前>.clean` などの `<名前>`（名前に点を含んでもよい）。フィルターの設定でなければ nil。
    static func filterName(_ key: String) -> String? {
        guard key.hasPrefix("filter.") else { return nil }
        for subkey in filterCommandKeys + ["required"] where key.hasSuffix("." + subkey) {
            let name = key.dropFirst("filter.".count).dropLast(subkey.count + 1)
            return name.isEmpty ? nil : String(name)
        }
        return nil
    }

    /// `git config [--show-scope] -z --get-regexp` の出力を読む。1 件は（範囲 NUL）名前 改行 値 NUL。
    /// 値の無い設定（`[filter "x"] required` のような書き方）は改行が無いので、値を空にする。
    static func parseEntries(_ data: Data, scoped: Bool) -> [(scope: String, key: String, value: String)] {
        var parts = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if parts.last == "" { parts.removeLast() }
        var result: [(scope: String, key: String, value: String)] = []
        var index = 0
        let step = scoped ? 2 : 1
        while index + step - 1 < parts.count {
            let scope = scoped ? parts[index] : ""
            let record = parts[index + step - 1]
            let key: String
            let value: String
            if let newline = record.firstIndex(of: "\n") {
                key = String(record[..<newline])
                value = String(record[record.index(after: newline)...])
            } else {
                key = record
                value = ""
            }
            result.append((scope, key, value))
            index += step
        }
        return result
    }

    // MARK: - 読み取り

    /// 設定の読み取りは、プログラムを動かさない（確かめた事実）。
    private static func readScoped(root: String, runner: GitRunner) async throws -> [(scope: String, key: String, value: String)] {
        try await readEntries(scopedArguments, root: root, runner: runner, scoped: true)
    }

    private static func readEntries(
        _ arguments: [String], root: String, runner: GitRunner, scoped: Bool
    ) async throws -> [(scope: String, key: String, value: String)] {
        do {
            let result = try await runner.run(arguments, in: root, readOnly: true)
            return parseEntries(result.stdout, scoped: scoped)
        } catch let error as GitError where error.exitCode == 1
            && error.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []   // 合う設定が無い
        }
    }

    /// サブモジュールの設定ファイル（`<共通の .git>/modules/` の下の `config` と `config.worktree`）。
    private func submoduleConfigFiles(root: String, runner: GitRunner) async throws -> [String] {
        let commonDir: String
        if let known = commonDirectories[root] {
            commonDir = known
        } else {
            let result = try await runner.run(Self.commonDirArguments, in: root, readOnly: true)
            let output = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
            commonDir = output.hasPrefix("/") ? output : (root as NSString).appendingPathComponent(output)
            commonDirectories[root] = commonDir
        }
        var files: [String] = []
        Self.collectSubmoduleConfigs(in: (commonDir as NSString).appendingPathComponent("modules"), depth: 0, into: &files)
        return files
    }

    /// `modules` の下で、git のリポジトリの本体（`HEAD` と `config` がある）を探し、その中の `modules` もたどる。
    static func collectSubmoduleConfigs(in directory: String, depth: Int, into files: inout [String]) {
        guard depth < maxSubmoduleDepth else { return }
        let fileManager = FileManager.default
        guard let children = try? fileManager.contentsOfDirectory(atPath: directory) else { return }
        for name in children.sorted() {
            let child = (directory as NSString).appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: child, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            let config = (child as NSString).appendingPathComponent("config")
            if fileManager.fileExists(atPath: (child as NSString).appendingPathComponent("HEAD")),
               fileManager.fileExists(atPath: config) {
                files.append(config)
                let worktreeConfig = (child as NSString).appendingPathComponent("config.worktree")
                if fileManager.fileExists(atPath: worktreeConfig) { files.append(worktreeConfig) }
                collectSubmoduleConfigs(in: (child as NSString).appendingPathComponent("modules"), depth: depth + 1, into: &files)
            } else {
                // サブモジュールの名前に `/` を含むと、フォルダが入れ子になる。
                collectSubmoduleConfigs(in: child, depth: depth + 1, into: &files)
            }
        }
    }

    /// サブモジュールの設定ファイル 1 つを読む。ファイルが変わっていなければ前に読んだ中身を使う
    /// （`include.path` で読ませたファイルだけが変わったときは、元のファイルが変わるまで読み直さない）。
    private func submoduleEntries(file: String, root: String, runner: GitRunner) async throws -> [(key: String, value: String)] {
        let signature = FileSignature(path: file)
        if let cached = submoduleFiles[file], let signature, cached.signature == signature {
            return cached.entries
        }
        let arguments = ["config", "--file", file, "--includes", "-z", "--get-regexp", Self.keyPattern]
        let entries = try await Self.readEntries(arguments, root: root, runner: runner, scoped: false).map { ($0.key, $0.value) }
        if let signature { submoduleFiles[file] = (signature, entries) }
        return entries
    }

    /// ファイルが変わったかを見る目印（変更時刻・大きさ・ファイルの番号）。
    struct FileSignature: Equatable {
        let modified: Date
        let size: Int
        let inode: Int

        init?(path: String) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  let modified = attributes[.modificationDate] as? Date else { return nil }
            self.modified = modified
            self.size = (attributes[.size] as? NSNumber)?.intValue ?? -1
            self.inode = (attributes[.systemFileNumber] as? NSNumber)?.intValue ?? -1
        }
    }
}
