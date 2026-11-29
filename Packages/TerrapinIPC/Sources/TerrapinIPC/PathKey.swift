import Foundation

/// キャッシュや通信でパスを比べるときの統一表記。
/// macOS のファイルシステムは濁点を分離した形（NFD）で返すことがあり、Git の出力（NFC）と一致しないため。
public enum PathKey {
    public static func normalize(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping
    }

    public static func normalize(path: String) -> String {
        normalize(URL(fileURLWithPath: path))
    }
}
