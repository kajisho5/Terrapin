import Foundation

/// 認証に失敗したときに、次に何をすればよいかを 1〜2 行で伝える。
///
/// git と ssh の英語の文面を読むしかない（翻訳されていると当たらず、案内は出ない）。
/// 当たらなかったときに見当違いの案内を出さないよう、はっきり認証の失敗と分かる文面だけを見る。
public enum AuthenticationAdvice {
    public enum Kind: Equatable, Sendable {
        /// SSH の鍵が受け付けられなかった。
        case sshKey
        /// SSH のホスト鍵を確かめられなかった（信頼しなかった、または変わっていた）。
        case sshHostKey
        /// HTTPS のユーザー名・パスワードが受け付けられなかった、または入力されなかった。
        case https
    }

    public static func kind(forStandardError stderr: String) -> Kind? {
        let text = stderr.lowercased()
        if text.contains("host key verification failed") || text.contains("remote host identification has changed") {
            return .sshHostKey
        }
        if text.contains("permission denied (publickey") || text.contains("permission denied, please try again") {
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
        case .sshHostKey:
            return tr("接続先のホストを確認できませんでした。ホストの鍵の指紋を確かめて信頼するか、")
                + tr("鍵が変わった理由が分かっているときだけ ~/.ssh/known_hosts の古い行を消してください。")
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
