import Foundation

/// 画像の比較を画面に出すときの文言と判断。
public enum ImageDiffDisplay {
    /// 差分の 1 件を、テキストの差分ではなく画像の比較で見せるか（変更後または変更前のパスの拡張子で決める）。
    public static func showsImage(for file: FileDiff) -> Bool {
        [file.newPath, file.oldPath].contains { path in path.map(ImageDiffSource.isImagePath) ?? false }
    }

    /// `ImageDiffSource` に渡すパス。`oldPath` はリネームのときだけ入る
    /// （削除では変更前のパスが `path` になり、変更後の側は無しになる）。
    public static func sourcePaths(for file: FileDiff) -> (path: String, oldPath: String?) {
        let oldPath = file.newPath != nil && file.oldPath != file.newPath ? file.oldPath : nil
        return (file.path, oldPath)
    }

    /// 画像として表示できない側の説明。表示できる側（画像・無し）は nil。
    public static func unavailableNote(_ side: ImageDiffSide) -> String? {
        switch side {
        case .absent, .image:
            return nil
        case .lfsPointer(let pointer):
            return tr("Git LFS のポインタファイルです。実体（\(byteText(pointer.size))）がこの Mac に取り出されていないため、画像を表示できません。")
        case .tooLarge(let byteCount, let limit):
            return tr("ファイルが大きすぎるため読み込みません（\(byteText(byteCount))、上限は \(byteText(limit))）。")
        }
    }

    /// どちらかの側が LFS のポインタか、大きすぎて読まなかったか。
    public static func hasUnavailableSide(_ pair: ImageDiffPair) -> Bool {
        unavailableNote(pair.before) != nil || unavailableNote(pair.after) != nil
    }

    /// 画像を取り出せなかった理由。
    public static func message(for error: ImageDiffError) -> String {
        switch error {
        case .notAFile(let path):
            return tr("「\(path)」はファイルではない（フォルダ、シンボリックリンク、サブモジュールなど）ため、画像として比べられません。")
        case .unmerged(let path):
            return tr("「\(path)」はコンフリクトの解消中のため、比べる内容が 1 つに決まりません。")
        case .unknownRevision(let revision):
            return tr("コミット「\(revision)」が見つかりません。")
        case .notFound(let path):
            return tr("「\(path)」は変更前にも変更後にもありません。")
        case .unreadable(let path, let reason):
            return tr("「\(path)」を読み込めません: \(reason)")
        }
    }

    /// バイト数を「512 バイト」「12.3 KB」「4.5 MB」のように書く（1 KB = 1000 バイト）。
    public static func byteText(_ count: Int64) -> String {
        if count < 1000 { return tr("\(count: count) バイト") }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(count) / 1000
        var unit = 0
        // 四捨五入で 1000.0 になるときは、次の単位にする。
        while (value * 10).rounded() / 10 >= 1000, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        let rounded = (value * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? String(Int64(rounded)) : String(format: "%.1f", rounded)
        return "\(text) \(units[unit])"
    }
}
