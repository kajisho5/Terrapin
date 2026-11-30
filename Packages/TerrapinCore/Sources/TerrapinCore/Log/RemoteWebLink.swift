import Foundation

/// リモートの Web のページを作れるホスティングの種類。URL の形が分かるものだけ。
public enum RemoteWebHost: Equatable, Sendable {
    /// github.com と、GitHub Enterprise Server（ホスト名の最初の部分が `github` のもの）。
    case github
    /// gitlab.com と、GitLab の自前のホスト（ホスト名の最初の部分が `gitlab` のもの）。
    case gitlab
    /// bitbucket.org（Bitbucket Cloud）。自前の Bitbucket（Data Center）は URL の形が違うので扱わない。
    case bitbucket
}

/// リモート（origin）の URL から作った、Web のページの元の場所（例: `https://github.com/example/sample-shop`）。
///
/// - Terrapin は通信しない。ここでは文字列から URL を組み立てるだけで、ページがあるかは確かめない（送っていないコミットや、
///   見る権限の無いリポジトリのページは、開いても見られない）。
/// - 組み立てる URL はいつも `https`。リモートの URL に資格情報（`user:token@`）が入っていても、組み立てた URL には入れない。
/// - ホスティングの種類が分からないリモート（ローカルのパス、`file://`、知らないホスト）からは作らない（nil）。
public struct RemoteWebRepository: Equatable, Sendable {
    public let host: RemoteWebHost
    /// `https://<ホスト>[:<ポート>]/<所有者>/<リポジトリ>`。末尾に `/` は付けない。
    public let baseURL: String

    init(host: RemoteWebHost, baseURL: String) {
        self.host = host
        self.baseURL = baseURL
    }

    /// リモートの URL（`git remote get-url` の出力）から作る。分からない形やホストなら nil。
    ///
    /// 受け付ける形（https://git-scm.com/docs/git-clone の「GIT URLS」）:
    /// - `https://host[:port]/path`（`http://` はポートの指定が無いときだけ、https に読み替える）
    /// - `ssh://[user@]host[:port]/path`、`git+ssh://`、`ssh+git://`、`git://host/path`（ポートは Web のものではないので捨てる）
    /// - `[user@]host:path`（scp の形。最初の `:` より前に `/` が無いときだけ）
    public static func parse(remoteURL: String) -> RemoteWebRepository? {
        let text = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace || $0.isNewline || $0.asciiValue.map { $0 < 0x20 } == true })
        else { return nil }

        var hostName: String
        var port: Int?
        var path: String
        if let schemeEnd = text.range(of: "://") {
            let scheme = text[..<schemeEnd.lowerBound].lowercased()
            guard let components = URLComponents(string: text), let parsedHost = components.host, !parsedHost.isEmpty else {
                return nil
            }
            hostName = parsedHost
            path = components.path
            switch scheme {
            case "https":
                port = components.port
            case "http":
                // http の URL に Web のポートが書かれていると、https で同じポートが使えるかは分からない。
                guard components.port == nil else { return nil }
            case "ssh", "git+ssh", "ssh+git", "git":
                port = nil
            default:
                return nil   // file:// など
            }
        } else {
            // scp の形。最初の `:` より前に `/` があればローカルのパス。
            guard let colon = text.firstIndex(of: ":") else { return nil }
            let before = text[..<colon]
            guard !before.contains("/"), !before.isEmpty else { return nil }
            let afterAt = before.lastIndex(of: "@").map { before[before.index(after: $0)...] } ?? before
            hostName = String(afterAt)
            path = String(text[text.index(after: colon)...])
        }

        guard let host = Self.normalizedHost(hostName), let hosting = Self.kind(of: host) else { return nil }
        hostName = host
        if hostName == "ssh.github.com" { hostName = "github.com" }
        if hostName == "altssh.gitlab.com" { hostName = "gitlab.com" }
        if hostName == "altssh.bitbucket.org" { hostName = "bitbucket.org" }

        guard let segments = Self.repositorySegments(path, host: hosting) else { return nil }
        var base = "https://" + hostName
        if let port, port != 443 { base += ":\(port)" }
        base += "/" + segments.map(Self.encodeSegment).joined(separator: "/")
        return RemoteWebRepository(host: hosting, baseURL: base)
    }

    /// コミットのページ。`hash` は 16 進数（4〜64 文字）でなければ nil。
    public func commitURL(_ hash: String) -> URL? {
        guard Self.isHash(hash) else { return nil }
        switch host {
        case .github: return url(baseURL + "/commit/" + hash)
        case .gitlab: return url(baseURL + "/-/commit/" + hash)
        case .bitbucket: return url(baseURL + "/commits/" + hash)
        }
    }

    /// あるコミットでのファイル（またはフォルダ）のページ。コミットのハッシュで指すので、後でブランチが動いても同じ中身を指す。
    /// - Parameters:
    ///   - path: リポジトリの最上位からの相対パス。
    ///   - commit: 16 進数のハッシュ（4〜64 文字）。
    ///   - isDirectory: フォルダか（GitHub・GitLab ではフォルダのページの形が違う）。
    public func fileURL(path: String, commit: String, isDirectory: Bool = false) -> URL? {
        guard Self.isHash(commit) else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty, !parts.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        let encodedPath = parts.map(Self.encodeSegment).joined(separator: "/")
        switch host {
        case .github:
            return url(baseURL + (isDirectory ? "/tree/" : "/blob/") + commit + "/" + encodedPath)
        case .gitlab:
            return url(baseURL + (isDirectory ? "/-/tree/" : "/-/blob/") + commit + "/" + encodedPath)
        case .bitbucket:
            return url(baseURL + "/src/" + commit + "/" + encodedPath + (isDirectory ? "/" : ""))
        }
    }

    // MARK: - 内部

    private func url(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https" else { return nil }
        return url
    }

    /// ホスト名を小文字にし、使える文字（英数字・`.`・`-`）だけかを確かめる。IP アドレスの括弧などは断る。
    static func normalizedHost(_ name: String) -> String? {
        let host = name.lowercased()
        guard !host.isEmpty, !host.hasPrefix("."), !host.hasSuffix("."), !host.hasPrefix("-"),
              host.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "." || $0 == "-" })
        else { return nil }
        return host
    }

    /// ホスト名からホスティングの種類を決める。分からなければ nil。
    static func kind(of host: String) -> RemoteWebHost? {
        switch host {
        case "github.com", "ssh.github.com", "www.github.com": return .github
        case "gitlab.com", "altssh.gitlab.com", "www.gitlab.com": return .gitlab
        case "bitbucket.org", "altssh.bitbucket.org", "www.bitbucket.org": return .bitbucket
        default:
            // 自前のホストは、名前の最初の部分で見分ける（github.example.com・gitlab.example.com の形）。
            // 名前の付け方の慣習による推測なので、当たらないホストでは項目を出さない。
            let labels = host.split(separator: ".")
            guard labels.count >= 2, let first = labels.first else { return nil }
            if first == "github" { return .github }
            if first == "gitlab" { return .gitlab }
            return nil
        }
    }

    /// URL の path から、所有者とリポジトリ名（GitLab ではグループの入れ子も）を取り出す。末尾の `.git` と `/` は除く。
    static func repositorySegments(_ path: String, host: RemoteWebHost) -> [String]? {
        var trimmed = Substring(path)
        while trimmed.hasPrefix("/") { trimmed = trimmed.dropFirst() }
        while trimmed.hasSuffix("/") { trimmed = trimmed.dropLast() }
        if trimmed.lowercased().hasSuffix(".git") { trimmed = trimmed.dropLast(4) }
        while trimmed.hasSuffix("/") { trimmed = trimmed.dropLast() }
        let segments = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !segments.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.hasPrefix("~") }) else { return nil }
        switch host {
        case .github, .bitbucket:
            guard segments.count == 2 else { return nil }
        case .gitlab:
            guard segments.count >= 2, !segments.contains("-") else { return nil }
        }
        return segments
    }

    /// URL の path の 1 つの部分として使えるように、英数字と `-._~` 以外を % で書く（日本語・空白・`#`・`?` など）。
    static func encodeSegment(_ segment: String) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    static func isHash(_ text: String) -> Bool {
        (4...64).contains(text.count) && text.allSatisfy { $0.isASCII && $0.isHexDigit }
    }
}

extension RemoteWebRepository {
    /// リポジトリの origin から作る。origin が無い・分からないホストなら nil。git の設定を読むだけで、通信はしない。
    /// `git remote get-url` は `url.<base>.insteadOf` の読み替えも済ませた URL を返す（https://git-scm.com/docs/git-remote ）。
    public static func origin(root: String, runner: GitRunner) async throws -> RemoteWebRepository? {
        let result: GitCommandResult
        do {
            result = try await runner.run(["remote", "get-url", "origin"], in: root, readOnly: true)
        } catch let error as GitError where error.exitCode == 2 && error.kind != .launchFailed {
            return nil   // そういう名前のリモートが無いときは終了コード 2
        }
        let url = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return parse(remoteURL: url)
    }
}
