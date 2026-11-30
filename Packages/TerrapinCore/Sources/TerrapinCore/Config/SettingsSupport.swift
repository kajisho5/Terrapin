import Foundation

/// Pull の取り込み方（設定画面の選択肢）。
public enum PullRebaseChoice: Equatable, Sendable, CaseIterable {
    case unset
    case merge
    case rebase
    /// `merges` / `interactive` など、画面の選択肢にない値。変更しない限り元の値を保つ。
    case other

    public static var selectable: [PullRebaseChoice] { [.unset, .merge, .rebase] }
}

/// 改行コードの変換（設定画面の選択肢）。
public enum AutoCRLFChoice: Equatable, Sendable, CaseIterable {
    case unset
    case enabled
    case disabled
    case input
}

/// 設定画面「Git」タブの、利用者の設定（global）の入力欄。
/// 画面に出さない項目（署名鍵など）は `applied(to:)` で元の値のまま保たれる。
public struct GitUserSettingsForm: Equatable, Sendable {
    public var userName: String
    public var userEmail: String
    public var defaultBranch: String
    public var pullRebase: PullRebaseChoice
    public var autoCRLF: AutoCRLFChoice

    public init(
        userName: String = "", userEmail: String = "", defaultBranch: String = "",
        pullRebase: PullRebaseChoice = .unset, autoCRLF: AutoCRLFChoice = .unset
    ) {
        self.userName = userName
        self.userEmail = userEmail
        self.defaultBranch = defaultBranch
        self.pullRebase = pullRebase
        self.autoCRLF = autoCRLF
    }

    /// 読んだ設定から入力欄の値を作る。
    public init(from settings: GitCommonSettings) {
        userName = settings.userName ?? ""
        userEmail = settings.userEmail ?? ""
        defaultBranch = settings.initDefaultBranch ?? ""
        switch settings.pullRebase {
        case nil: pullRebase = .unset
        case .some(.disabled): pullRebase = .merge
        case .some(.enabled): pullRebase = .rebase
        case .some: pullRebase = .other
        }
        switch settings.autoCRLF {
        case nil: autoCRLF = .unset
        case .some(.enabled): autoCRLF = .enabled
        case .some(.disabled): autoCRLF = .disabled
        case .some(.input): autoCRLF = .input
        }
    }

    /// 元の設定 `base` に、この入力欄で **変更した項目だけ** を書き換えた設定を返す。
    /// `GitConfigService.apply` は nil の項目を削除するので、変更していない項目と画面に出ていない項目は
    /// `base` の値をそのまま返す。空欄（空白だけを含む）に変えた項目は nil（その範囲から削除）にする。
    public func applied(to base: GitCommonSettings) -> GitCommonSettings {
        let original = GitUserSettingsForm(from: base)
        var result = base
        if userName != original.userName { result.userName = Self.textValue(userName) }
        if userEmail != original.userEmail { result.userEmail = Self.textValue(userEmail) }
        if defaultBranch != original.defaultBranch { result.initDefaultBranch = Self.textValue(defaultBranch) }
        if pullRebase != original.pullRebase {
            switch pullRebase {
            case .unset: result.pullRebase = nil
            case .merge: result.pullRebase = .disabled
            case .rebase: result.pullRebase = .enabled
            case .other: break
            }
        }
        if autoCRLF != original.autoCRLF {
            switch autoCRLF {
            case .unset: result.autoCRLF = nil
            case .enabled: result.autoCRLF = .enabled
            case .disabled: result.autoCRLF = .disabled
            case .input: result.autoCRLF = .input
            }
        }
        return result
    }

    /// 前後の空白を除いた値。空なら nil。
    static func textValue(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 保存の必要があるか（書き込む内容が元の設定と変わるか）。空白だけの違いは変更とみなさない。
    public func hasChanges(from base: GitCommonSettings) -> Bool {
        applied(to: base) != base
    }

    /// 入力欄の値に問題があれば、その説明を返す（保存しない）。
    public func problem() -> String? {
        for text in [userName, userEmail, defaultBranch] where text.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\0" }) {
            return tr("改行を含む値は保存できません。")
        }
        if let branch = Self.textValue(defaultBranch), branch.contains(where: { $0.isWhitespace }) {
            return tr("ブランチ名に空白は使えません。")
        }
        return nil
    }
}

/// git の場所の入力欄の検査結果。
public enum GitPathCheck: Equatable, Sendable {
    /// 空欄。自動検出に戻す。
    case automatic
    case valid(String)
    case notAbsolute
    case notFound(String)
    case isDirectory(String)
    case notExecutable(String)

    /// 画面に出す説明。問題がなければ nil。
    public var problem: String? {
        switch self {
        case .automatic, .valid: return nil
        case .notAbsolute: return tr("絶対パス（/ で始まるパス）で指定してください。")
        case .notFound(let path): return tr("「\(path)」は見つかりません。")
        case .isDirectory(let path): return tr("「\(path)」はフォルダです。git の実行ファイルを指定してください。")
        case .notExecutable(let path): return tr("「\(path)」は実行できません。")
        }
    }

    /// 保存してよい値（`automatic` や問題があるときは nil）。
    public var savedPath: String? {
        if case .valid(let path) = self { return path }
        return nil
    }

    public var isAcceptable: Bool {
        switch self {
        case .automatic, .valid: return true
        default: return false
        }
    }
}

public enum SettingsSupport {
    /// 手動で指定された git のパスを検査する。
    /// - Parameters:
    ///   - exists: そのパスがフォルダなら true、ファイルなら false、無ければ nil。
    ///   - isExecutable: 実行できるか。
    public static func checkGitPath(
        _ input: String,
        exists: (String) -> Bool? = { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) ? isDirectory.boolValue : nil
        },
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> GitPathCheck {
        let path = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty { return .automatic }
        guard path.hasPrefix("/") else { return .notAbsolute }
        guard let isDirectory = exists(path) else { return .notFound(path) }
        if isDirectory { return .isDirectory(path) }
        guard isExecutable(path) else { return .notExecutable(path) }
        return .valid(path)
    }

    /// git のバージョンの表示（例: 2.43.1）。
    public static func versionText(_ version: GitVersion) -> String {
        "\(version.major).\(version.minor).\(version.patch)"
    }

    /// 最低バージョンを満たさないときの注意書き。
    public static var unsupportedVersionNotice: String {
        let minimum = GitVersion.minimumSupported
        return tr("Git \(minimum.major).\(minimum.minor) 以上が必要です。Homebrew などで新しい Git を入れるか、上で場所を指定してください")
    }

    // MARK: フック

    public static func label(for kind: ClientHookKind) -> String {
        switch kind {
        case .startCommit: return tr("コミットの開始（start-commit）")
        case .preCommit: return tr("コミットの前（pre-commit）")
        case .postCommit: return tr("コミットの後（post-commit）")
        case .prePush: return tr("Push の前（pre-push）")
        case .postPush: return tr("Push の後（post-push）")
        case .preRebase: return tr("Rebase の前（pre-rebase）")
        }
    }

    /// 実行ファイルの表示（ファイル名と、引数の数）。
    public static func executableSummary(_ hook: ClientHook) -> String {
        let name = (hook.executable as NSString).lastPathComponent
        guard !hook.arguments.isEmpty else { return name }
        return tr("\(name)（引数 \(hook.arguments.count) 件）")
    }

    /// 動作の説明（待つか、失敗で止めるか）。
    public static func behaviorSummary(_ hook: ClientHook) -> String {
        if !hook.waitsForCompletion { return tr("待たない") }
        return hook.abortsOnFailure ? tr("待つ・失敗したら止める") : tr("待つ")
    }

    /// 入力欄（1 行に 1 つ）から引数の配列を作る。空行は無視し、行の中の空白はそのまま残す。
    public static func parseArguments(_ text: String) -> [String] {
        // Swift では "\r\n" が 1 文字として扱われるので、先に "\n" にそろえる。
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .filter { !$0.isEmpty }
    }

    /// 引数の配列を入力欄の文字列にする。
    public static func argumentsText(_ arguments: [String]) -> String {
        arguments.joined(separator: "\n")
    }

    /// 登録するフックの入力の問題。なければ nil。
    public static func problem(for hook: ClientHook) -> String? {
        if hook.repositoryPath.trimmingCharacters(in: .whitespaces).isEmpty { return tr("対象のフォルダを選んでください。") }
        if !hook.repositoryPath.hasPrefix("/") { return tr("対象のフォルダは絶対パスで指定してください。") }
        if hook.executable.trimmingCharacters(in: .whitespaces).isEmpty { return tr("実行ファイルを選んでください。") }
        if !hook.executable.hasPrefix("/") { return tr("実行ファイルは絶対パスで指定してください。") }
        if hook.abortsOnFailure && !hook.waitsForCompletion {
            return tr("「失敗したら操作を止める」は「終わるまで待つ」と一緒にだけ使えます。")
        }
        return nil
    }

    /// 同じ id のフックがあれば置き換え、なければ末尾に足す。
    public static func upserting(_ hook: ClientHook, into hooks: [ClientHook]) -> [ClientHook] {
        var result = hooks
        if let index = result.firstIndex(where: { $0.id == hook.id }) {
            result[index] = hook
        } else {
            result.append(hook)
        }
        return result
    }
}
