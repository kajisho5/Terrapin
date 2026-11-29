#if canImport(ObjectiveC)
import Foundation

/// Finder 拡張（および直接起動されたアプリ）から、常駐している Host へ送る呼び出し。
/// 引数は Objective-C 互換の型だけを使う。
@objc public protocol HostServiceProtocol {
    /// 疎通確認。"pong" を返す。
    func ping(reply: @escaping (String) -> Void)

    /// Phase 0 用。パスに対するダミーのバッジ ID を返す。
    func requestDummyBadge(for path: String, reply: @escaping (String) -> Void)

    /// 右クリックメニューが押されたことを伝える。
    func triggerAction(name: String, targetPath: String, selectedPaths: [String])

    /// 監視フォルダの一覧（正規化済みの絶対パス）を返す。
    func requestWatchedFolders(reply: @escaping ([String]) -> Void)

    /// 設定画面を前面に出す。
    func showSettings()
}
#endif
