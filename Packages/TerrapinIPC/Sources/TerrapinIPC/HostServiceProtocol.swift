#if canImport(ObjectiveC)
import Foundation

/// Finder 拡張（および直接起動されたアプリ）から、常駐している Host へ送る呼び出し。
/// 引数は Objective-C 互換の型だけを使う。
@objc public protocol HostServiceProtocol {
    /// 疎通確認。"pong" を返す。
    func ping(reply: @escaping (String) -> Void)

    /// Finder でフォルダが開かれた。そのフォルダを含むリポジトリの監視を始める。
    func beginObserving(directoryPath: String)

    /// Finder でフォルダが閉じられた。
    func endObserving(directoryPath: String)

    /// 正規化済みの絶対パスごとのバッジ ID を返す。バッジなしは空文字。
    func requestStatuses(paths: [String], reply: @escaping ([String: String]) -> Void)

    /// フォルダの状況（リポジトリ内か・ブランチ名・変更の有無）を返す。中身は `MenuContext` の JSON。
    func queryMenuContext(directoryPath: String, reply: @escaping (Data) -> Void)

    /// ショートカットメニューが押されたことを伝える。`name` は `MenuAction` の rawValue。
    func triggerAction(name: String, targetPath: String, selectedPaths: [String])

    /// 監視フォルダの一覧（正規化済みの絶対パス）を返す。
    func requestWatchedFolders(reply: @escaping ([String]) -> Void)

    /// 設定画面を前面に出す。
    func showSettings()

    /// 動いている Host のバンドルの場所とバージョンを返す。中身は `AgentIdentity` の JSON（作れなかったときは空）。
    /// 直接起動されたアプリが、常駐側が古い場所・古いバージョンのままでないかを確かめるために呼ぶ。
    /// Finder 拡張は呼ばない（古い拡張が残っていても影響しない）。
    /// これを知らない古い Host に送ると答えが返らないので、呼ぶ側は時間を区切って待つ。
    func queryAgentIdentity(reply: @escaping (Data) -> Void)
    /// git / ssh の認証の質問（askpass）を常駐側の入力欄で聞く。
    /// アプリ本体を `--askpass` で起動したプロセスだけが呼ぶ。Finder 拡張は呼ばない
    /// （常駐側は呼び出し元が自分と同じ実行ファイルかを確かめ、違えば答えずに `refused` を返す）。
    /// - Parameters:
    ///   - prompt: git / ssh が出した質問文そのまま。
    ///   - mode: `SSH_ASKPASS_PROMPT` に当たる種類（`input` / `confirm` / `notify`）。
    ///   - credentialHelperState: `AskPassHelperState` の rawValue。
    ///   - reply: `status` は `AskPassReplyStatus` の rawValue。`answer` は `answered` のときだけ意味を持つ
    ///     （パスワードなど。ログに出さないこと）。
    func askPass(
        prompt: String, mode: String, credentialHelperState: String,
        reply: @escaping (_ status: String, _ answer: String) -> Void
    )
}
#endif
