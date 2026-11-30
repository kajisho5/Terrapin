import Foundation

/// git 設定の「範囲」。`git config --show-scope` の表示に対応する。
/// 優先度は system < global < local < worktree < command の順で、後ろほど強い。
public enum GitConfigScope: String, Equatable, Sendable {
    case system
    case global
    case local
    case worktree
    /// コマンドラインの `-c` や環境変数で与えられたもの。
    case command
}

/// 読み書きの対象にできる範囲。アプリの設定画面が書き換えるのは global と local だけ。
public enum GitConfigTarget: Equatable, Sendable {
    case global
    case local

    var flag: String {
        switch self {
        case .global: return "--global"
        case .local: return "--local"
        }
    }
}

/// 設定値がどこから来たか（`--show-origin` の表示）。
/// ファイルのパスは git の表示のままで、リポジトリ内の設定は `.git/config` のように作業フォルダからの相対になることがある。
public enum GitConfigOrigin: Equatable, Sendable {
    case file(String)
    case standardInput
    case blob(String)
    case commandLine
}

/// `git config --list` の 1 行分。
public struct GitConfigEntry: Equatable, Sendable {
    /// 小文字にそろえられた `section.name` / `section.subsection.name`（git の一覧の表示どおり）。
    public let key: String
    /// 値。`[a] flag` のように「= 値」を書かない項目は nil（git はこれを真として扱う）。
    public let value: String?
    public let scope: GitConfigScope
    public let origin: GitConfigOrigin

    public init(key: String, value: String?, scope: GitConfigScope, origin: GitConfigOrigin) {
        self.key = key
        self.value = value
        self.scope = scope
        self.origin = origin
    }
}

/// 設定まわりで起きる、呼び出し側が原因を知るべきエラー。認証情報は含めない。
public enum GitConfigError: Error, Equatable, Sendable {
    /// キーが空、`-` で始まる、改行や NUL を含むなど、git に渡せない。
    case invalidKey(String)
    /// 値に NUL が含まれるなど、git に渡せない。
    case invalidValue(key: String, reason: String)
    /// git の出力が想定した形式でなかった。
    case malformedOutput(String)
    /// `git version` の表記を読めなかった。
    case unparsableVersion(String)
    /// bugtraq の正規表現が不正（設定の誤り）。
    case invalidBugtraqRegex(key: String, pattern: String, reason: String)
    /// `bugtraq.logregex` の行数が 1〜2 行でない。
    case invalidBugtraqLogRegexLines(count: Int)
    /// `bugtraq.message` に `%BUGID%` が無い、または未設定。
    case bugtraqMessageUnusable(String)
    /// `bugtraq.url` から作った URL が不正、または http / https でない。
    case invalidBugtraqURL(String)
    /// 入力された課題番号が `bugtraq.number` の条件を満たさない。
    case invalidIssueNumber(String)
    /// コミットメッセージのひな形ファイルを読めない。
    case templateUnreadable(path: String, reason: String)
}

/// git の真偽値の解釈（`true/yes/on/1` と `false/no/off/0`、整数は 0 かどうか）。
public enum GitConfigBool {
    /// - Parameter value: nil は「= 値」の無い項目で、git に合わせて真。
    /// - Returns: 解釈できなければ nil。
    public static func parse(_ value: String?) -> Bool? {
        guard let value else { return true }
        let text = value.trimmingCharacters(in: .whitespaces).lowercased()
        switch text {
        case "true", "yes", "on": return true
        case "false", "no", "off", "": return false
        default:
            if let number = Int(text) { return number != 0 }
            return nil
        }
    }
}

extension GitConfigEntry {
    /// `git config --list --show-origin --show-scope -z` の出力を読む。
    /// 1 項目は「範囲 NUL 出所 NUL キー 改行 値 NUL」で、値が無いときは「キー NUL」。
    /// 値に改行や `=` が入っていても、区切りは最初の改行だけなので壊れない。
    public static func parseList(_ data: Data) throws -> [GitConfigEntry] {
        var tokens = data.split(separator: 0, omittingEmptySubsequences: false)
        if tokens.last?.isEmpty == true { tokens.removeLast() }
        guard tokens.count % 3 == 0 else {
            throw GitConfigError.malformedOutput(tr("設定一覧の項目数が 3 の倍数でない（\(tokens.count)）"))
        }
        var entries: [GitConfigEntry] = []
        var index = 0
        while index < tokens.count {
            let scopeText = String(decoding: tokens[index], as: UTF8.self)
            let originText = String(decoding: tokens[index + 1], as: UTF8.self)
            let body = tokens[index + 2]
            index += 3

            guard let scope = GitConfigScope(rawValue: scopeText) else {
                throw GitConfigError.malformedOutput(tr("未知の設定範囲: \(scopeText)"))
            }
            let origin: GitConfigOrigin
            if originText.hasPrefix("file:") {
                origin = .file(String(originText.dropFirst("file:".count)))
            } else if originText == "standard input:" {
                origin = .standardInput
            } else if originText.hasPrefix("blob:") {
                origin = .blob(String(originText.dropFirst("blob:".count)))
            } else if originText == "command line:" {
                origin = .commandLine
            } else {
                throw GitConfigError.malformedOutput(tr("未知の設定の出所: \(originText)"))
            }

            // 区切りは最初の改行（0x0A）。キーに改行は入らない。
            if let newline = body.firstIndex(of: 10) {
                let key = String(decoding: body[body.startIndex..<newline], as: UTF8.self)
                let value = String(decoding: body[body.index(after: newline)...], as: UTF8.self)
                entries.append(GitConfigEntry(key: key, value: value, scope: scope, origin: origin))
            } else {
                entries.append(GitConfigEntry(
                    key: String(decoding: body, as: UTF8.self), value: nil, scope: scope, origin: origin
                ))
            }
        }
        return entries
    }
}
