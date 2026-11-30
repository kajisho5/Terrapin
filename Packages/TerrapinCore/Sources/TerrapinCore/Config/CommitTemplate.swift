import Foundation

/// コミットメッセージのひな形（`commit.template`）。
public enum CommitTemplate {
    /// 設定値からファイルの場所を決める。
    /// `~` と `~/` は `homeDirectory` に置き換え、相対パスはリポジトリの最上位からのパスとして扱う。
    /// （`~ユーザー名/` の形は OS の展開に任せる。）
    public static func resolvePath(configValue: String, repositoryRoot: String, homeDirectory: String) -> String {
        if configValue == "~" { return homeDirectory }
        if configValue.hasPrefix("~/") {
            return (homeDirectory as NSString).appendingPathComponent(String(configValue.dropFirst(2)))
        }
        if configValue.hasPrefix("~") {
            return (configValue as NSString).expandingTildeInPath
        }
        if configValue.hasPrefix("/") { return configValue }
        return (repositoryRoot as NSString).appendingPathComponent(configValue)
    }

    /// ひな形ファイルの中身を読む。設定が無い、またはファイルが無いときは nil。
    /// ファイルはあるのに読めない（権限・UTF-8 でない）ときは `GitConfigError.templateUnreadable` を投げる。
    public static func read(
        using service: GitConfigService,
        repositoryRoot: String,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) async throws -> String? {
        guard let configured = try await service.value("commit.template", in: repositoryRoot), !configured.isEmpty else {
            return nil
        }
        let path = resolvePath(configValue: configured, repositoryRoot: repositoryRoot, homeDirectory: homeDirectory)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue {
            throw GitConfigError.templateUnreadable(path: path, reason: tr("フォルダである"))
        }
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw GitConfigError.templateUnreadable(path: path, reason: String(describing: error))
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw GitConfigError.templateUnreadable(path: path, reason: tr("UTF-8 として読めない"))
        }
        return text
    }
}
