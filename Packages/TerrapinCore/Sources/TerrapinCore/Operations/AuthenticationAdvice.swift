import Foundation

/// 認証に失敗したときに、次に何をすればよいかを 1〜2 行で伝える。
///
/// git と ssh の英語の文面を読むしかない（翻訳されていると当たらず、案内は出ない）。
/// 当たらなかったときに見当違いの案内を出さないよう、はっきり原因の分かる文面だけを見る。
/// ssh の文面は OpenSSH のソース（openssh-portable）にあるものだけを使う。
public enum AuthenticationAdvice {
    public enum Kind: Equatable, Sendable {
        /// SSH の鍵が受け付けられなかった（公開鍵がリモートに登録されていない、など）。
        case sshKey
        /// SSH のパスワードが受け付けられなかった。
        case sshPassword
        /// SSH のホスト鍵をまだ信頼していない（確認で信頼しなかった、確認できなかった）。
        case sshHostKeyUnknown
        /// SSH のホスト鍵が、前に信頼したものから変わっていた。
        case sshHostKeyChanged
        /// SSH の接続先のホスト名を引けなかった。
        case sshHostNotFound
        /// SSH の接続先のホストにつながらなかった（拒否された、時間切れ、経路が無い）。
        case sshUnreachable
        /// ssh がパスフレーズなどを聞く窓（askpass）を起動できなかった。
        case sshAskPassUnavailable
        /// HTTPS のユーザー名・パスワードが受け付けられなかった、または入力されなかった。
        case https
    }

    /// git の標準エラーの文面から、失敗の原因を見分ける。見分けられなければ nil。
    ///
    /// 見る文面（OpenSSH の V_9_9_P2 のソース）:
    /// - `ssh_askpass: exec(<パス>): <理由>`（readpass.c の `ssh_askpass`。`fatal_f` は関数名を前に付ける）
    /// - `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!`（sshconnect.c の `warn_changed_key`）、
    ///   `Host key for <ホスト> has changed and you have requested strict checking.`（sshconnect.c の `check_host_key`）
    /// - `Host key verification failed.`（sshconnect2.c の `verify_host_key_callback`）
    /// - `ssh: Could not resolve hostname <ホスト>: <理由>`（ssh.c の `resolve_host`）
    /// - `ssh: connect to host <ホスト> port <番号>: <理由>`（sshconnect.c の `ssh_connect_direct`）
    /// - `Permission denied, please try again.`（sshconnect2.c の `userauth_passwd`。2 回目以降のパスワードの前に出る）
    /// - `<ユーザー>@<ホスト>: Permission denied (<方式の一覧>).`（sshconnect2.c の `userauth`）
    public static func kind(forStandardError stderr: String) -> Kind? {
        let text = stderr.lowercased()
        // 窓を起動できないと、そのあとの鍵の拒否やホスト鍵の失敗はその結果なので、先に見る。
        if text.contains("ssh_askpass: exec(") {
            return .sshAskPassUnavailable
        }
        // 鍵が変わったときも、最後に「Host key verification failed.」が出るので、先に見る。
        if text.contains("remote host identification has changed")
            || (text.contains("host key for ") && text.contains(" has changed and you have requested strict checking")) {
            return .sshHostKeyChanged
        }
        if text.contains("host key verification failed") {
            return .sshHostKeyUnknown
        }
        if text.contains("ssh: could not resolve hostname ") {
            return .sshHostNotFound
        }
        if text.contains("ssh: connect to host ") {
            return .sshUnreachable
        }
        // パスワードを試して断られたときも、最後は「Permission denied (publickey,password).」になるので、先に見る。
        if text.contains("permission denied, please try again") {
            return .sshPassword
        }
        if text.contains("permission denied (publickey") {
            return .sshKey
        }
        if text.contains("authentication failed for") || text.contains("could not read username")
            || text.contains("could not read password") || text.contains("invalid username or password")
            || text.contains("terminal prompts disabled") {
            return .https
        }
        return nil
    }

    public static func text(for kind: Kind) -> String {
        switch kind {
        case .sshKey:
            return tr("SSH 鍵が受け付けられませんでした。公開鍵をリモートのサービス（アカウントの SSH 鍵の設定）に登録し、")
                + tr("パスフレーズ付きの鍵なら ssh-add で読み込んでから、もう一度実行してください。")
        case .sshPassword:
            return tr("SSH のパスワードが受け付けられませんでした。リモートの URL のユーザー名とパスワードを確かめて、もう一度実行してください。")
        case .sshHostKeyUnknown:
            return tr("接続先のホストを、まだ信頼していません。もう一度実行し、確認に出るホストの鍵の指紋が接続先の公表している値と同じなら、信頼してください。")
        case .sshHostKeyChanged:
            return tr("接続先のホストの鍵が、前に信頼したものから変わっています。接続先に鍵を変えたかを確かめ、変えたと分かったときだけ ~/.ssh/known_hosts の古い行を消してください。")
        case .sshHostNotFound:
            return tr("接続先のホスト名が見つかりませんでした。リモートの URL のホスト名と、ネットワークにつながっているかを確かめてください。")
        case .sshUnreachable:
            return tr("接続先のホストにつながりませんでした。ネットワークにつながっているかと、リモートの URL のホスト名とポートを確かめてください。")
        case .sshAskPassUnavailable:
            return tr("ssh がパスフレーズなどを聞く窓を開けませんでした。鍵のパスフレーズが要るなら、ターミナルで ssh-add を実行して鍵を読み込んでから、もう一度実行してください。")
        case .https:
            return tr("ユーザー名とパスワードが受け付けられませんでした。多くのサービスではパスワードの代わりにアクセストークンを使います。")
                + tr("入力を保存するには、設定の Git タブで credential.helper を osxkeychain にしてください。")
        }
    }

    /// 失敗が認証によるものなら案内の文を返す。そうでなければ nil。
    public static func text(for error: Error) -> String? {
        guard let git = error as? GitError, let kind = kind(forStandardError: git.stderr) else { return nil }
        return text(for: kind)
    }
}
