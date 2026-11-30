import Foundation

/// 同期アプリ（iCloud Drive・Dropbox・OneDrive・Google Drive など）が受け持つフォルダの中かどうかの判定。
///
/// 同じフォルダを 2 つの Finder 拡張が受け持つと、Finder は片方の表示しか出さない（Apple の技術者の説明。
/// 根拠と URL は `docs/SYNC_FOLDERS.md`）。そのため、監視フォルダがこの場所と重なるときは設定画面で注意を出す。
///
/// 見る場所（`home` からの相対）:
/// - `Library/Mobile Documents`: iCloud Drive。
/// - `Library/CloudStorage/<名前>`: File Provider を使う同期アプリ（Dropbox・OneDrive・Google Drive など）。
///   `<名前>` はアプリが決める（例: `Dropbox`、`OneDrive-Personal`）。
/// - `Dropbox`: 従来の Dropbox（File Provider へ移る前の既定の場所）。
///
/// 決まり:
/// - パスは呼び出し側で正規化しておく（`PathKey.normalize`。シンボリックリンクの解決と Unicode の合成）。
///   ここではリンクを辿らない。`~/Dropbox` が `~/Library/CloudStorage/Dropbox` へのリンクなら、解決した先で判定される。
/// - 名前の大文字小文字は区別しない（Mac の標準のディスクは区別しないため）。
/// - 「/」で始まらないパスと、空や「/」の `home` では判定しない（nil）。
/// - Desktop・Documents を iCloud Drive に入れる設定は、パスでは見分けられないので判定しない。
public enum SyncFolderRules {
    public enum Service: Equatable, Sendable {
        case iCloudDrive
        /// `~/Library/CloudStorage` の下のフォルダ。値はそのフォルダの名前（表示用に、元の大文字小文字のまま）。
        case cloudStorage(String)
        /// 従来の場所（`~/Dropbox`）の Dropbox。
        case dropbox
    }

    public enum Overlap: Equatable, Sendable {
        /// 監視フォルダが、同期アプリのフォルダの中にある（そのフォルダ自身も含む）。
        case inside(Service)
        /// 監視フォルダが、同期アプリのフォルダを中に含む。
        case containsSyncFolder
    }

    public static func overlap(of path: String, home: String) -> Overlap? {
        guard path.hasPrefix("/"), home.hasPrefix("/") else { return nil }
        let homeParts = components(home)
        guard !homeParts.isEmpty else { return nil }
        let parts = components(path)

        if let rest = remainder(of: parts, after: homeParts) {
            if starts(rest, with: ["Library", "Mobile Documents"]) { return .inside(.iCloudDrive) }
            if starts(rest, with: ["Library", "CloudStorage"]), rest.count > 2 { return .inside(.cloudStorage(rest[2])) }
            if starts(rest, with: ["Dropbox"]) { return .inside(.dropbox) }
        }
        let roots: [[String]] = [["Library", "Mobile Documents"], ["Library", "CloudStorage"], ["Dropbox"]]
        for root in roots where starts(homeParts + root, with: parts) {
            return .containsSyncFolder
        }
        return nil
    }

    private static func components(_ path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    /// `parts` が `prefix` で始まるとき、残りの部分。始まらなければ nil。
    private static func remainder(of parts: [String], after prefix: [String]) -> [String]? {
        guard starts(parts, with: prefix) else { return nil }
        return Array(parts.dropFirst(prefix.count))
    }

    private static func starts(_ parts: [String], with prefix: [String]) -> Bool {
        guard parts.count >= prefix.count else { return false }
        return zip(parts, prefix).allSatisfy { $0.caseInsensitiveCompare($1) == .orderedSame }
    }
}
