import Foundation

/// git / ssh が askpass プログラムに渡してくる「質問文」の分類結果。
/// 認証情報（パスワードやパスフレーズ）そのものはここに現れない。答えは UI が受け取り、askpass の標準出力へ返すだけで、保存しない。
public enum AskPassPrompt: Equatable, Sendable {
    /// ユーザー名の入力。`target` は質問文にある URL（例: `https://example.invalid`）。
    case username(target: String)
    /// パスワードの入力。`target` は URL（`https://user@example.invalid`）または ssh の `user@host`。
    case password(target: String)
    /// SSH 鍵のパスフレーズの入力。
    case sshPassphrase(keyPath: String)
    /// SSH のホスト鍵の確認。答えは `yes` か `no`。`message` は ssh が出した全文で、そのまま見せられる。
    case hostKeyConfirmation(host: String?, fingerprint: String?, message: String)
    /// 判定できなかった質問。`text` をそのまま見せる。
    case other(text: String)

    /// 質問文を分類する。
    ///
    /// これは git と ssh が出す**英語の決まり文句を読むしかない**箇所（askpass には文面しか渡されず、
    /// 構造化された情報が無い）。git はメッセージが翻訳されることがあり、ssh もバージョンによって文面が少し違う。
    /// 想定した形に当てはまらないものは、誤判定して間違った入力欄を出さないよう `.other` にして
    /// 質問文をそのまま見せる。
    public static func classify(_ prompt: String) -> AskPassPrompt {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)

        // ssh: ホスト鍵の確認。複数行の本文の最後に質問が付く。
        if text.contains("Are you sure you want to continue connecting") {
            return .hostKeyConfirmation(
                host: firstCapture(#"authenticity of host '([^']*)'"#, in: text),
                fingerprint: firstCapture(#"key fingerprint is (\S+?)\.(?:\s|$)"#, in: text),
                message: text
            )
        }
        // git: `Username for 'https://example.invalid': `
        if let target = firstCapture(#"^Username for '(.+)':?$"#, in: text) {
            return .username(target: target)
        }
        // git: `Password for 'https://user@example.invalid': `
        if let target = firstCapture(#"^Password for '(.+)':?$"#, in: text) {
            return .password(target: target)
        }
        // ssh: `Enter passphrase for key '/Users/sample/.ssh/id_ed25519': `（古いバージョンは引用符なし）
        if let path = firstCapture(#"^Enter passphrase for key '(.+)':?$"#, in: text)
            ?? firstCapture(#"^Enter passphrase for (.+?):$"#, in: text) {
            return .sshPassphrase(keyPath: path)
        }
        // ssh: `user@example.invalid's password: `
        if let target = firstCapture(#"^(\S+)'s password:$"#, in: text) {
            return .password(target: target)
        }
        return .other(text: text)
    }

    private static func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return nil
        }
        let source = NSString(string: text)
        guard let match = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: source.length)),
              match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { return nil }
        return source.substring(with: match.range(at: 1))
    }
}

/// askpass を使わせるための環境変数。
public enum AskPassEnvironment {
    /// askpass として起動されたプロセスに、`credential.helper` の設定を調べるための git の場所を伝える変数。
    /// 値は git の実行ファイルのパスだけで、秘密は入らない。
    public static let gitPathKey = "TERRAPIN_ASKPASS_GIT"

    /// - Parameters:
    ///   - askPassPath: askpass プログラム（`AskPassScript` が書き出すスクリプト）の絶対パス。
    ///   - base: 元の環境変数。
    ///   - fallbackDisplay: `DISPLAY` が無いときに入れる値。不要なら nil。下の説明を参照。
    /// - Returns: `base` に askpass 用の変数を足した環境変数。
    ///
    /// - `GIT_ASKPASS`: git は askpass を**シェルを通さず**、パスをそのまま実行する（第 1 引数が質問文）。
    ///   そのため空白や引用符を含むパスも引用符で囲まずに渡す（囲むと引用符ごとファイル名として扱われ、起動できない）。
    ///   引数つきのコマンドは書けない。git 2.43 で確かめた（`AskPassGitIntegrationTests`）。
    /// - `SSH_ASKPASS`: ssh もシェルを通さず `execlp` で実行するので、同じくパスをそのまま渡す。
    /// - `SSH_ASKPASS_REQUIRE=force`: 端末や `DISPLAY` の有無にかかわらず askpass を使わせる（OpenSSH 8.4 以降）。
    /// - `DISPLAY`: OpenSSH 8.4 より前は、askpass を使う条件に「`DISPLAY` が設定されていること」が
    ///   含まれていた。8.4 以降は `SSH_ASKPASS_REQUIRE=force` でこの条件が外れる（macOS 14 が同梱する
    ///   OpenSSH は 9 系）。ただしこの環境には ssh が無く、挙動は手元で確かめていない。古い ssh を使う利用者への
    ///   保険として、`DISPLAY` が未設定のときだけ中身のない値を入れる（`fallbackDisplay`）。
    ///   値は askpass の起動可否にしか使われない。X11 転送を設定している利用者への影響を避けたいときは nil にする。
    /// - `GIT_TERMINAL_PROMPT=0`: askpass が答えなかったとき、git が端末で直接質問しないようにする
    ///   （git は askpass を先に使い、答えが得られなかったときだけ端末を使う）。
    public static func environment(
        askPassPath: String,
        base: [String: String] = ProcessInfo.processInfo.environment,
        fallbackDisplay: String? = "terrapin-askpass"
    ) -> [String: String] {
        var environment = base
        environment["GIT_ASKPASS"] = askPassPath
        environment["SSH_ASKPASS"] = askPassPath
        environment["SSH_ASKPASS_REQUIRE"] = "force"
        if let fallbackDisplay, (environment["DISPLAY"] ?? "").isEmpty {
            environment["DISPLAY"] = fallbackDisplay
        }
        environment["GIT_TERMINAL_PROMPT"] = "0"
        return environment
    }

    /// シェルが特別扱いする文字を含むときだけ、単一引用符で囲む。スクリプトの中にパスを書くときに使う。
    static func shellQuotedIfNeeded(_ path: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-")
        if !path.isEmpty, path.unicodeScalars.allSatisfy(safe.contains) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
