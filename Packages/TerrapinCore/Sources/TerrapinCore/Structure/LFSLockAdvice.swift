import Foundation

/// Lock・解除に失敗したときの案内。
///
/// git-lfs は失敗の理由をサーバーの文面のまま出すので、文面では見分けない。
/// 失敗のあとにサーバーへロックの状態を問い合わせ直し、その結果から案内を決める（決められなければ nil。
/// そのときは git の出力だけを見せる）。
public enum LFSLockAdvice {
    /// Lock に失敗した。
    /// - Parameter verified: 失敗のあとに読み直した、自分のロックと他の人のロック。
    public static func afterFailedLock(path: String, verified: LFSVerifiedLocks) -> String? {
        if verified.ours.contains(where: { $0.path == path }) {
            return tr("「\(path)」は、すでにあなたが Lock しています。")
        }
        guard let theirs = verified.theirs.first(where: { $0.path == path }) else { return nil }
        return tr("「\(path)」はすでに \(ownerText(theirs)) が Lock しています。")
            + tr("編集するには、持ち主に解除してもらってください。")
    }

    /// 解除（強制ではないもの）に失敗した。
    /// - Parameter verified: 失敗のあとに読み直した、自分のロックと他の人のロック。
    public static func afterFailedUnlock(path: String, verified: LFSVerifiedLocks) -> String? {
        if let theirs = verified.theirs.first(where: { $0.path == path }) {
            return tr("「\(path)」は \(ownerText(theirs)) の Lock なので、そのままでは解除できません。")
                + tr("持ち主に解除を頼むか、一覧の行のメニューの「強制的に解除...」を使ってください")
                + tr("（強制的な解除は、サーバーで許されている人だけができます）。")
        }
        if !verified.ours.contains(where: { $0.path == path }) {
            return tr("「\(path)」の Lock はもうありません（ほかの場所で解除された可能性があります）。")
        }
        // 自分の Lock なのに解除できなかった（変更が残っているなど）。理由は git の出力に出ている。
        return nil
    }

    private static func ownerText(_ lock: LFSLock) -> String {
        lock.ownerName.map { tr("\($0) さん") } ?? tr("ほかの人")
    }
}
