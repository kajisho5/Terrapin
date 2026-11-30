import Foundation

/// 動いている Host（常駐側）が、どこのどのバージョンのアプリから起動されたか。
/// 直接起動されたアプリが、常駐側が古い場所・古いバージョンのまま動いていないかを確かめるのに使う。
public struct AgentIdentity: Codable, Equatable, Sendable {
    /// アプリのバンドル（.app）の場所。正規化済みの絶対パス。
    public let bundlePath: String
    /// 実行ファイルの場所。正規化済みの絶対パス。
    public let executablePath: String
    /// `CFBundleVersion`（ビルド番号）。Info.plist に無ければ nil。
    public let bundleVersion: String?
    /// `CFBundleShortVersionString`（表示用のバージョン）。Info.plist に無ければ nil。
    public let shortVersion: String?

    public init(bundlePath: String, executablePath: String, bundleVersion: String?, shortVersion: String?) {
        self.bundlePath = bundlePath
        self.executablePath = executablePath
        self.bundleVersion = bundleVersion
        self.shortVersion = shortVersion
    }

    /// このプロセスのアプリの情報。実行ファイルの場所が分からないときは nil。
    /// Info.plist は起動時に読まれた内容なので、動いている間にアプリが置き換えられても起動時のバージョンを返す。
    public static func current(bundle: Bundle = .main) -> AgentIdentity? {
        guard let executable = bundle.executableURL else { return nil }
        return AgentIdentity(
            bundlePath: PathKey.normalize(bundle.bundleURL),
            executablePath: PathKey.normalize(executable),
            bundleVersion: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            shortVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        )
    }

    /// 画面に出す「1.2 (34)」のような表記。どちらも無ければ「不明」。
    public var versionText: String {
        switch (shortVersion, bundleVersion) {
        case let (short?, build?): return "\(short) (\(build))"
        case let (short?, nil): return short
        case let (nil, build?): return "(\(build))"
        case (nil, nil): return tr("不明")
        }
    }
}
