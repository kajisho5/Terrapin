import Foundation

/// `core.autocrlf`。
public enum GitAutoCRLF: Equatable, Sendable {
    case enabled     // true
    case disabled    // false
    case input       // input

    var configValue: String {
        switch self {
        case .enabled: return "true"
        case .disabled: return "false"
        case .input: return "input"
        }
    }
}

/// `pull.rebase`。`preserve` など古い値は `.other` に入る。
public enum GitPullRebase: Equatable, Sendable {
    case enabled
    case disabled
    case merges
    case interactive
    case other(String)

    var configValue: String {
        switch self {
        case .enabled: return "true"
        case .disabled: return "false"
        case .merges: return "merges"
        case .interactive: return "interactive"
        case .other(let raw): return raw
        }
    }
}

/// `gpg.format`（署名の方式）。
public enum GitSigningFormat: Equatable, Sendable {
    case openpgp
    case x509
    case ssh
    case other(String)

    var configValue: String {
        switch self {
        case .openpgp: return "openpgp"
        case .x509: return "x509"
        case .ssh: return "ssh"
        case .other(let raw): return raw
        }
    }

    init(configValue: String) {
        switch configValue {
        case "openpgp": self = .openpgp
        case "x509": self = .x509
        case "ssh": self = .ssh
        default: self = .other(configValue)
        }
    }
}

/// 設定画面に出す、よく使う項目の一式。nil は「その範囲に設定が無い」。
public struct GitCommonSettings: Equatable, Sendable {
    public var userName: String?
    public var userEmail: String?
    public var autoCRLF: GitAutoCRLF?
    public var ignoreCase: Bool?
    public var pullRebase: GitPullRebase?
    public var initDefaultBranch: String?
    public var commitGPGSign: Bool?
    public var signingKey: String?
    public var gpgFormat: GitSigningFormat?
    public var commitTemplate: String?
    public var diffTool: String?
    public var mergeTool: String?
    /// `credential.helper`。複数書けるので配列。
    public var credentialHelpers: [String]

    public init(
        userName: String? = nil, userEmail: String? = nil, autoCRLF: GitAutoCRLF? = nil,
        ignoreCase: Bool? = nil, pullRebase: GitPullRebase? = nil, initDefaultBranch: String? = nil,
        commitGPGSign: Bool? = nil, signingKey: String? = nil, gpgFormat: GitSigningFormat? = nil,
        commitTemplate: String? = nil, diffTool: String? = nil, mergeTool: String? = nil,
        credentialHelpers: [String] = []
    ) {
        self.userName = userName
        self.userEmail = userEmail
        self.autoCRLF = autoCRLF
        self.ignoreCase = ignoreCase
        self.pullRebase = pullRebase
        self.initDefaultBranch = initDefaultBranch
        self.commitGPGSign = commitGPGSign
        self.signingKey = signingKey
        self.gpgFormat = gpgFormat
        self.commitTemplate = commitTemplate
        self.diffTool = diffTool
        self.mergeTool = mergeTool
        self.credentialHelpers = credentialHelpers
    }
}

/// git 設定の読み書き。値の解釈（真偽値など）は本家 git に任せる。
///
/// すべての関数は `directory` を作業フォルダとして git を起動する。`.local` を使うときはリポジトリの中、
/// それ以外（`.global` など）は存在するフォルダならどこでもよい。
public struct GitConfigService: Sendable {
    public let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    // MARK: 一覧

    /// 有効な設定をすべて、範囲と出所つきで返す。並びは git の読み込み順（後ろほど優先）。
    public func listAll(in directory: String) async throws -> [GitConfigEntry] {
        let result = try await runner.run(
            ["config", "--list", "--show-origin", "--show-scope", "-z"], in: directory, readOnly: true
        )
        return try GitConfigEntry.parseList(result.stdout)
    }

    // MARK: 取得

    /// 値を 1 つ返す。`target` が nil なら最終的に効く値、指定したときはその範囲のファイルの値。無ければ nil。
    public func value(_ key: String, target: GitConfigTarget? = nil, in directory: String) async throws -> String? {
        try await values(key, target: target, all: false, in: directory).last
    }

    /// 同じキーに複数ある値をすべて返す（読み込み順）。無ければ空。
    public func allValues(_ key: String, target: GitConfigTarget? = nil, in directory: String) async throws -> [String] {
        try await values(key, target: target, all: true, in: directory)
    }

    /// 真偽値として取得する。解釈は `git config --type=bool` に任せる（`yes/on/1` なども真）。
    /// 真偽値として読めない値のときは git のエラーがそのまま投げられる。
    public func bool(_ key: String, target: GitConfigTarget? = nil, in directory: String) async throws -> Bool? {
        try Self.validate(key: key)
        let arguments = ["config"] + (target.map { [$0.flag] } ?? []) + ["--type=bool", "-z", "--get", key]
        guard let text = try await readValues(arguments, in: directory).last else { return nil }
        switch text {
        case "true": return true
        case "false": return false
        default: throw GitConfigError.malformedOutput(tr("真偽値の出力が想定外: \(text)"))
        }
    }

    // MARK: 設定・削除

    /// 値を設定する。同じキーに複数の値があるときは git が失敗する（そのまま投げる）。
    public func set(_ key: String, _ value: String, target: GitConfigTarget, in directory: String) async throws {
        try Self.validate(key: key, value: value)
        try await runner.run(["config", target.flag, key, value], in: directory)
    }

    /// 値を 1 つ追加する（複数値のキー向け。`credential.helper` など）。
    public func add(_ key: String, _ value: String, target: GitConfigTarget, in directory: String) async throws {
        try Self.validate(key: key, value: value)
        try await runner.run(["config", target.flag, "--add", key, value], in: directory)
    }

    /// そのキーの値をすべて消す。消すものが無かったときは false（git の終了コード 5）、消したら true。
    @discardableResult
    public func unset(_ key: String, target: GitConfigTarget, in directory: String) async throws -> Bool {
        try Self.validate(key: key)
        do {
            try await runner.run(["config", target.flag, "--unset-all", key], in: directory)
            return true
        } catch let error as GitError where error.exitCode == 5
            && error.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
    }

    // MARK: よく使う項目

    /// よく使う項目をまとめて読む。`target` が nil なら最終的に効く値。
    public func commonSettings(target: GitConfigTarget? = nil, in directory: String) async throws -> GitCommonSettings {
        var settings = GitCommonSettings()
        settings.userName = try await value("user.name", target: target, in: directory)
        settings.userEmail = try await value("user.email", target: target, in: directory)
        if let raw = try await value("core.autocrlf", target: target, in: directory) {
            if raw.lowercased() == "input" {
                settings.autoCRLF = .input
            } else {
                settings.autoCRLF = try await bool("core.autocrlf", target: target, in: directory) == true ? .enabled : .disabled
            }
        }
        settings.ignoreCase = try await bool("core.ignorecase", target: target, in: directory)
        if let raw = try await value("pull.rebase", target: target, in: directory) {
            switch raw.lowercased() {
            case "merges", "m": settings.pullRebase = .merges
            case "interactive", "i": settings.pullRebase = .interactive
            case "preserve", "p": settings.pullRebase = .other(raw)   // 古い値。git 側で廃止済み
            default:
                settings.pullRebase = try await bool("pull.rebase", target: target, in: directory) == true ? .enabled : .disabled
            }
        }
        settings.initDefaultBranch = try await value("init.defaultBranch", target: target, in: directory)
        settings.commitGPGSign = try await bool("commit.gpgsign", target: target, in: directory)
        settings.signingKey = try await value("user.signingkey", target: target, in: directory)
        settings.gpgFormat = try await value("gpg.format", target: target, in: directory).map(GitSigningFormat.init(configValue:))
        settings.commitTemplate = try await value("commit.template", target: target, in: directory)
        settings.diffTool = try await value("diff.tool", target: target, in: directory)
        settings.mergeTool = try await value("merge.tool", target: target, in: directory)
        settings.credentialHelpers = try await allValues("credential.helper", target: target, in: directory)
        return settings
    }

    /// よく使う項目を書き込む。**nil の項目はその範囲から削除する**（設定画面で空にした扱い）。
    /// 読むときと同じ `target` で書くこと。最終的に効く値（target なし）で読んだ内容をそのまま
    /// global へ書くと、local の設定を global へ写してしまう。
    public func apply(_ settings: GitCommonSettings, target: GitConfigTarget, in directory: String) async throws {
        try await put("user.name", settings.userName, target, directory)
        try await put("user.email", settings.userEmail, target, directory)
        try await put("core.autocrlf", settings.autoCRLF?.configValue, target, directory)
        try await put("core.ignorecase", settings.ignoreCase.map { $0 ? "true" : "false" }, target, directory)
        try await put("pull.rebase", settings.pullRebase?.configValue, target, directory)
        try await put("init.defaultBranch", settings.initDefaultBranch, target, directory)
        try await put("commit.gpgsign", settings.commitGPGSign.map { $0 ? "true" : "false" }, target, directory)
        try await put("user.signingkey", settings.signingKey, target, directory)
        try await put("gpg.format", settings.gpgFormat?.configValue, target, directory)
        try await put("commit.template", settings.commitTemplate, target, directory)
        try await put("diff.tool", settings.diffTool, target, directory)
        try await put("merge.tool", settings.mergeTool, target, directory)

        try await unset("credential.helper", target: target, in: directory)
        for helper in settings.credentialHelpers {
            try await add("credential.helper", helper, target: target, in: directory)
        }
    }

    // MARK: バージョン

    /// 使っている git のバージョン。
    public func gitVersion(in directory: String) async throws -> GitVersion {
        let result = try await runner.run(["version"], in: directory, readOnly: true)
        let text = String(decoding: result.stdout, as: UTF8.self)
        guard let version = GitVersion(parsing: text) else {
            throw GitConfigError.unparsableVersion(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return version
    }

    // MARK: 内部

    private func put(_ key: String, _ value: String?, _ target: GitConfigTarget, _ directory: String) async throws {
        if let value {
            try await set(key, value, target: target, in: directory)
        } else {
            try await unset(key, target: target, in: directory)
        }
    }

    private func values(_ key: String, target: GitConfigTarget?, all: Bool, in directory: String) async throws -> [String] {
        try Self.validate(key: key)
        let arguments = ["config"] + (target.map { [$0.flag] } ?? []) + ["-z", all ? "--get-all" : "--get", key]
        return try await readValues(arguments, in: directory)
    }

    /// `-z` つきの取得を実行して値の配列にする。終了コード 1 で標準エラーが空なら「そのキーは無い」。
    /// キーの形が不正なときも終了コードは 1 だが、そのときは標準エラーに理由が出るので投げる。
    private func readValues(_ arguments: [String], in directory: String) async throws -> [String] {
        do {
            let result = try await runner.run(arguments, in: directory, readOnly: true)
            var parts = result.stdout.split(separator: 0, omittingEmptySubsequences: false)
                .map { String(decoding: $0, as: UTF8.self) }
            if parts.last == "" { parts.removeLast() }
            return parts
        } catch let error as GitError where error.exitCode == 1
            && error.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []
        }
    }

    static func validate(key: String, value: String? = nil) throws {
        if key.isEmpty || key.hasPrefix("-") || key.contains("\n") || key.contains("\0") {
            throw GitConfigError.invalidKey(key)
        }
        if let value, value.contains("\0") {
            throw GitConfigError.invalidValue(key: key, reason: tr("値に NUL 文字は使えない"))
        }
    }
}
