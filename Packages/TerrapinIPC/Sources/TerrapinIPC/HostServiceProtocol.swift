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

    /// 右クリックメニューが押されたことを伝える。
    func triggerAction(name: String, targetPath: String, selectedPaths: [String])

    /// 監視フォルダの一覧（正規化済みの絶対パス）を返す。
    func requestWatchedFolders(reply: @escaping ([String]) -> Void)

    /// 設定画面を前面に出す。
    func showSettings()
}
#endif
