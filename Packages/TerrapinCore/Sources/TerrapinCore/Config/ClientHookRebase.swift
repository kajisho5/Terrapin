import Foundation

/// pre-rebase フックに渡す中身の決め方。
///
/// フックの引数は種類によらず「対象ファイルの一覧のファイル」「メッセージのファイル」「作業フォルダ」の 3 つで決まっている
/// （`ClientHookRunner.run`）。Rebase には対象のファイルもメッセージも無いので、
/// TortoiseGit の pre-rebase が渡す「載せ替え先（upstream）」「載せ替えるブランチ」を、この順に 1 行ずつメッセージのファイルに書く。
/// 対象ファイルの一覧は空にする（Rebase はファイルを選んで行う操作ではないため）。
public enum ClientHookRebase {
    /// detached HEAD のとき、載せ替えるブランチの代わりに書く名前（git の表し方と同じ）。
    public static let detachedName = "HEAD"

    /// メッセージのファイルに書く中身。1 行目が載せ替え先、2 行目が載せ替えるブランチ。
    public static func message(upstream: String, branch: String?) -> String {
        let rebased = branch.flatMap { $0.isEmpty ? nil : $0 } ?? detachedName
        return upstream + "\n" + rebased + "\n"
    }
}
