import Foundation
import TerrapinIPC

// git 自身が動かすフックの一覧（Issue #88）。見るだけで、フックのファイルを書き換えない・実行しない。
//
// 根拠（https://git-scm.com/docs/githooks 、https://git-scm.com/docs/git-hook 、https://git-scm.com/docs/git-config ）:
// - フックは `$GIT_DIR/hooks` に置く。`core.hooksPath` を設定すると、置き場所がその先に替わる。
// - 実行権のないフックは無視される（`advice.ignoredHook` の案内が出る）。
// - `git init` が置く見本（`*.sample`）は、名前がフックの名前と違うので動かない。
// - Git 2.54 から、設定（`hook.<名前>.command` と `hook.<名前>.event`）でもフックを書ける。設定のものが先、
//   置き場所のものが最後に動く。`hook.<名前>.enabled=false` で止められる（2.54）。`hook.<出来事>.enabled=false` は
//   その出来事のフックを全部止める（2.55）。git が知らない出来事の名前は無視される。
//
// 一覧は `git rev-parse`・`git config`・`git version` とフォルダの読み取りだけで作る。どれもリポジトリの設定に書かれた
// プログラムを動かさない（`RepositoryConfigGuard` の冒頭に確かめた事実がある）。`git hook list` は使わない
// （一覧を出すだけでも設定のプログラムを動かさないことを、まだ確かめられていないため）。

/// git の文書に載っているフックの名前と、いつ動くか。
public enum GitHookCatalog {
    /// 手元の操作で動くフック。画面に並べる順（コミットの流れの順）。
    public static let clientHooks = [
        "pre-commit", "pre-merge-commit", "prepare-commit-msg", "commit-msg", "post-commit",
        "pre-rebase", "post-checkout", "post-merge", "pre-push", "post-rewrite", "reference-transaction",
        "applypatch-msg", "pre-applypatch", "post-applypatch", "pre-auto-gc", "post-index-change",
        "fsmonitor-watchman", "sendemail-validate",
        "p4-changelist", "p4-prepare-changelist", "p4-post-changelist", "p4-pre-submit",
    ]

    /// Push を受け取る側で動くフック（手元の操作では動かない）。
    public static let serverHooks = [
        "pre-receive", "update", "proc-receive", "post-receive", "post-update", "push-to-checkout",
    ]

    /// 見本のファイルの拡張子。
    public static let sampleSuffix = ".sample"

    /// いつ動くか（画面の右側に出す短い文）。手元の操作で動くフックでなければ nil。
    public static func timing(for event: String) -> String? {
        switch event {
        case "pre-commit": return tr("Commit の前")
        case "pre-merge-commit": return tr("Merge のコミットの前")
        case "prepare-commit-msg": return tr("メッセージの用意")
        case "commit-msg": return tr("メッセージの確認")
        case "post-commit": return tr("Commit の後")
        case "pre-rebase": return tr("Rebase の前")
        case "post-checkout": return tr("切り替えの後")
        case "post-merge": return tr("Merge の後")
        case "pre-push": return tr("Push の前")
        case "post-rewrite": return tr("書き換えの後（Amend・Rebase）")
        case "reference-transaction": return tr("参照を更新するたび")
        case "applypatch-msg": return tr("パッチのメッセージの確認")
        case "pre-applypatch": return tr("パッチの取り込みの前")
        case "post-applypatch": return tr("パッチの取り込みの後")
        case "pre-auto-gc": return tr("自動の手入れ（gc）の前")
        case "post-index-change": return tr("索引を書き込んだ後")
        case "fsmonitor-watchman": return tr("core.fsmonitor で指定したとき")
        case "sendemail-validate": return tr("メールで送る前（git send-email）")
        case "p4-changelist", "p4-prepare-changelist", "p4-post-changelist", "p4-pre-submit":
            return tr("git p4 の操作")
        default: return nil
        }
    }
}

/// 一覧の 1 行。
public struct GitHookEntry: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        /// git が実行する。
        case runs
        /// 実行権がないので、git は無視する。
        case notExecutable
        /// 設定（`hook.<名前>.enabled`）で止められている。
        case disabledByConfig
        /// Push を受け取る側のフック。手元の操作では動かない。
        case serverSide
        /// git の知らない名前のファイル。動かない。
        case unknownName
    }

    public enum Source: Equatable, Sendable {
        /// フックの置き場所のファイル。
        case hooksDirectory
        /// 設定で書いたフック。`scope` はコマンドが書かれた範囲（local・global など）。
        case config(scope: String, friendlyName: String)
    }

    /// フックの名前（pre-commit など）。知らない名前ではファイル名。
    public let event: String
    /// 置き場所のファイル。設定のフックでは nil。
    public let path: String?
    public let state: State
    public let source: Source

    public init(event: String, path: String?, state: State, source: Source) {
        self.event = event
        self.path = path
        self.state = state
        self.source = source
    }

    public var id: String {
        switch source {
        case .hooksDirectory: return event
        case .config(_, let friendlyName): return event + "-" + friendlyName
        }
    }
}

/// リポジトリ 1 つぶんの、git が動かすフックの一覧。
public struct GitHooksInventory: Equatable, Sendable {
    /// フックの置き場所（絶対パス）。
    public let directory: String
    /// 置き場所のフォルダがあるか。
    public let directoryExists: Bool
    /// `core.hooksPath` の値（設定に書かれたまま）。設定がなければ nil。
    public let hooksPathValue: String?
    /// `core.hooksPath` が書かれた範囲（local・global など）。設定がなければ nil。
    public let hooksPathScope: String?
    /// 並べる順の行（見本は含まない）。
    public let entries: [GitHookEntry]
    /// 見本のファイル（`*.sample`）の数。
    public let sampleCount: Int

    public init(
        directory: String, directoryExists: Bool, hooksPathValue: String?, hooksPathScope: String?,
        entries: [GitHookEntry], sampleCount: Int
    ) {
        self.directory = directory
        self.directoryExists = directoryExists
        self.hooksPathValue = hooksPathValue
        self.hooksPathScope = hooksPathScope
        self.entries = entries
        self.sampleCount = sampleCount
    }

    /// 画面に出す置き場所。`core.hooksPath` があれば設定に書かれた値。なければ、リポジトリの最上位からの相対パス
    /// （`.git/hooks`）。最上位の外にあるとき（ワークツリーの本体が別の場所にあるとき）は絶対パス。
    public func locationText(root: String) -> String {
        if let hooksPathValue { return hooksPathValue }
        let base = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
        let resolved = URL(fileURLWithPath: directory).resolvingSymlinksInPath().path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return resolved.hasPrefix(prefix) ? String(resolved.dropFirst(prefix.count)) : directory
    }

    // MARK: - 判定（git を呼ばない）

    /// 置き場所のファイル 1 つ。
    public struct File: Equatable, Sendable {
        public let name: String
        /// git と同じ見方（`access(X_OK)`）で実行できるか。
        public let isExecutable: Bool

        public init(name: String, isExecutable: Bool) {
            self.name = name
            self.isExecutable = isExecutable
        }
    }

    /// 設定で書いたフック 1 つ（出来事ごと）。
    public struct ConfiguredHook: Equatable, Sendable {
        public let friendlyName: String
        public let event: String
        /// コマンド（`hook.<名前>.command`）が書かれた範囲。
        public let scope: String
        public let isEnabled: Bool

        public init(friendlyName: String, event: String, scope: String, isEnabled: Bool) {
            self.friendlyName = friendlyName
            self.event = event
            self.scope = scope
            self.isEnabled = isEnabled
        }
    }

    /// 置き場所のファイルと設定のフックを分類して、並べる順の行と見本の数にする。
    ///
    /// 並べる順: 手元の操作で動くフック（`GitHookCatalog.clientHooks` の順。同じ出来事では設定のものが先）、
    /// 受け取る側のフック、知らない名前（名前の順）。
    /// - Parameter disabledEvents: `hook.<出来事>.enabled=false` で止められた出来事。
    static func classify(
        files: [File], directory: String, configured: [ConfiguredHook] = [], disabledEvents: Set<String> = []
    ) -> (entries: [GitHookEntry], sampleCount: Int) {
        var sampleCount = 0
        var byName: [String: File] = [:]
        var unknown: [File] = []
        let known = Set(GitHookCatalog.clientHooks + GitHookCatalog.serverHooks)
        for file in files {
            if file.name.hasSuffix(GitHookCatalog.sampleSuffix) {
                sampleCount += 1
            } else if known.contains(file.name) {
                byName[file.name] = file
            } else {
                unknown.append(file)
            }
        }
        func path(_ name: String) -> String { (directory as NSString).appendingPathComponent(name) }

        var entries: [GitHookEntry] = []
        for event in GitHookCatalog.clientHooks {
            let isEventDisabled = disabledEvents.contains(event)
            for hook in configured where hook.event == event {
                entries.append(GitHookEntry(
                    event: event, path: nil, state: hook.isEnabled && !isEventDisabled ? .runs : .disabledByConfig,
                    source: .config(scope: hook.scope, friendlyName: hook.friendlyName)
                ))
            }
            if let file = byName[event] {
                let state: GitHookEntry.State = !file.isExecutable ? .notExecutable : (isEventDisabled ? .disabledByConfig : .runs)
                entries.append(GitHookEntry(event: event, path: path(event), state: state, source: .hooksDirectory))
            }
        }
        for event in GitHookCatalog.serverHooks {
            for hook in configured where hook.event == event {
                entries.append(GitHookEntry(
                    event: event, path: nil, state: .serverSide,
                    source: .config(scope: hook.scope, friendlyName: hook.friendlyName)
                ))
            }
            if byName[event] != nil {
                entries.append(GitHookEntry(event: event, path: path(event), state: .serverSide, source: .hooksDirectory))
            }
        }
        for file in unknown.sorted(by: { $0.name < $1.name }) {
            entries.append(GitHookEntry(event: file.name, path: path(file.name), state: .unknownName, source: .hooksDirectory))
        }
        return (entries, sampleCount)
    }

    /// `git config --show-scope -z --get-regexp '^hook\.'` で読んだ設定から、設定のフックと、止められた出来事を決める。
    ///
    /// - `hook.<名前>.event` は何度でも書ける。空の値は、それまでの出来事を消す。動く順は、この設定が出てきた順。
    /// - `hook.<名前>.command` は最後の値が効く。コマンドのない名前は動かない。
    /// - `hook.<名前>.enabled` は最後の値が効く。名前が git の出来事の名前なら、その出来事を全部止める設定として読む
    ///   （`supportsEventSwitch` が真のときだけ。Git 2.55 から）。
    /// - git が知らない出来事は無視される（git を包む道具のためのもの）ので、一覧に入れない。
    static func configuredHooks(
        from scoped: [(scope: String, key: String, value: String)], supportsEventSwitch: Bool
    ) -> (hooks: [ConfiguredHook], disabledEvents: Set<String>) {
        let knownEvents = Set(GitHookCatalog.clientHooks + GitHookCatalog.serverHooks)
        var events: [(name: String, event: String)] = []
        var commandScopes: [String: String] = [:]
        var enabled: [String: Bool] = [:]
        var eventSwitches: [String: Bool] = [:]

        for item in scoped {
            guard let (name, subkey) = hookKeyParts(item.key) else { continue }
            switch subkey {
            case "event":
                if item.value.isEmpty {
                    events.removeAll { $0.name == name }
                } else if !events.contains(where: { $0.name == name && $0.event == item.value }) {
                    events.append((name, item.value))
                }
            case "command":
                commandScopes[name] = item.scope
            case "enabled":
                let value = isTrue(item.value)
                if supportsEventSwitch, knownEvents.contains(name) {
                    eventSwitches[name] = value
                } else {
                    enabled[name] = value
                }
            default:
                continue
            }
        }
        let hooks = events.compactMap { item -> ConfiguredHook? in
            guard knownEvents.contains(item.event), let scope = commandScopes[item.name] else { return nil }
            return ConfiguredHook(
                friendlyName: item.name, event: item.event, scope: scope, isEnabled: enabled[item.name] ?? true
            )
        }
        return (hooks, Set(eventSwitches.filter { !$0.value }.keys))
    }

    /// `hook.<名前>.event` などの `<名前>`（点を含んでもよい）と、最後の項目名。`hook.jobs` のように名前のない設定は nil。
    static func hookKeyParts(_ key: String) -> (name: String, subkey: String)? {
        guard key.hasPrefix("hook."), let lastDot = key.lastIndex(of: ".") else { return nil }
        let nameStart = key.index(key.startIndex, offsetBy: "hook.".count)
        guard nameStart < lastDot else { return nil }
        return (String(key[nameStart..<lastDot]), String(key[key.index(after: lastDot)...]))
    }

    /// git の真偽値の読み方（false・no・off・0 が偽。値のない書き方は真）。
    static func isTrue(_ value: String) -> Bool {
        !["false", "no", "off", "0"].contains(value.lowercased())
    }

    /// フォルダの中のファイルを読む。フォルダ、名前が点で始まるもの（`.DS_Store` など）、行き先のないリンクは除く
    /// （git はどれも実行しない）。
    /// - Throws: フォルダを読めなかったとき。
    static func files(in directory: String, fileManager: FileManager = .default) throws -> [File] {
        try fileManager.contentsOfDirectory(atPath: directory).sorted().compactMap { name in
            guard !name.hasPrefix(".") else { return nil }
            let path = (directory as NSString).appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else { return nil }
            return File(name: name, isExecutable: fileManager.isExecutableFile(atPath: path))
        }
    }
}

/// 一覧を作れなかった理由。
public enum GitHooksError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `git rev-parse --git-path hooks` が絶対パスを返さなかった。
    case unexpectedDirectory(String)

    public var description: String {
        switch self {
        case .unexpectedDirectory(let output): return tr("フックの置き場所を読めませんでした（git の答え: \(output)）")
        }
    }
}

/// git が動かすフックの一覧を読む。フックを実行しない・書き換えない。
public struct GitHooksService: Sendable {
    public let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    static let directoryArguments = ["rev-parse", "--path-format=absolute", "--git-path", "hooks"]
    static let hooksPathArguments = ["config", "--show-scope", "-z", "--get-all", "core.hooksPath"]
    static let configuredHooksArguments = ["config", "--show-scope", "-z", "--get-regexp", #"^hook\."#]

    /// リポジトリ 1 つの一覧を作る。
    /// - Parameter root: リポジトリの最上位（bare リポジトリはそのフォルダ）。相対の `core.hooksPath` は、ここを起点に git が解く。
    /// - Throws: git が失敗したとき、置き場所のフォルダを読めなかったとき。
    public func inventory(root: String) async throws -> GitHooksInventory {
        let directory = try await hooksDirectory(root: root)
        let hooksPath = try await scopedValues(Self.hooksPathArguments, root: root).last

        var configured: [GitHooksInventory.ConfiguredHook] = []
        var disabledEvents: Set<String> = []
        let version = try await gitVersion(root: root)
        if version.supports(.configuredHooks) {
            let result = try await runAllowingNoMatch(Self.configuredHooksArguments, root: root)
            let scoped = RepositoryConfigGuard.parseEntries(result, scoped: true)
            (configured, disabledEvents) = GitHooksInventory.configuredHooks(
                from: scoped, supportsEventSwitch: version.supports(.hookEventSwitch)
            )
        }

        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory) && isDirectory.boolValue
        let files = exists ? try GitHooksInventory.files(in: directory) : []
        let classified = GitHooksInventory.classify(
            files: files, directory: directory, configured: configured, disabledEvents: disabledEvents
        )
        return GitHooksInventory(
            directory: directory, directoryExists: exists, hooksPathValue: hooksPath?.value, hooksPathScope: hooksPath?.scope,
            entries: classified.entries, sampleCount: classified.sampleCount
        )
    }

    /// フックの置き場所（`core.hooksPath` を考慮した絶対パス）。
    private func hooksDirectory(root: String) async throws -> String {
        let result = try await runner.run(Self.directoryArguments, in: root, readOnly: true)
        var text = String(decoding: result.stdout, as: UTF8.self)
        if text.hasSuffix("\n") { text.removeLast() }
        guard text.hasPrefix("/") else {
            throw GitHooksError.unexpectedDirectory(text)
        }
        return text
    }

    private func gitVersion(root: String) async throws -> GitVersion {
        let result = try await runner.run(["version"], in: root, readOnly: true)
        let text = String(decoding: result.stdout, as: UTF8.self)
        guard let version = GitVersion(parsing: text) else {
            throw GitConfigError.unparsableVersion(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return version
    }

    private func scopedValues(_ arguments: [String], root: String) async throws -> [(scope: String, value: String)] {
        FSMonitorService.parseScopedValues(try await runAllowingNoMatch(arguments, root: root))
    }

    /// `git config` の読み取り。合う設定がない（終了コード 1 で、エラーの文がない）ときは空。
    private func runAllowingNoMatch(_ arguments: [String], root: String) async throws -> Data {
        do {
            return try await runner.run(arguments, in: root, readOnly: true).stdout
        } catch let error as GitError where error.exitCode == 1
            && error.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Data()
        }
    }
}
