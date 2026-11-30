import Foundation

// 「新しいバージョンがあります」の通知（自前の通知だけ。ダウンロードや入れ替えはしない）の、画面と通信に依存しない部分。
// 確認先は GitHub Releases の「最新のリリース」。下書きと試験的なリリース（prerelease）は含まれない
// （https://docs.github.com/en/rest/releases/releases#get-the-latest-release ）。
// ログインなしの問い合わせは 1 時間に 60 回まで
// （https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api ）。自動の確認は 1 日 1 回までなので十分おさまる。

/// アプリのバージョン（`0.1.0`。先頭の `v` は付いていてもよい）。
/// ハイフンの後ろ（`0.2.0-beta.1` の `beta.1`）は試験的なものの印として持つ。`+` を含むものや数字でない部分があるものは読まない。
public struct ReleaseVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    /// 点で区切った数字（`0.10.0` なら [0, 10, 0]）。
    public let components: [Int]
    /// ハイフンの後ろ。無ければ nil。
    public let prereleaseLabel: String?

    public var isPrerelease: Bool { prereleaseLabel != nil }

    public init?(_ text: String) {
        var body = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if body.first == "v" || body.first == "V" { body = body.dropFirst() }
        var label: String?
        if let hyphen = body.firstIndex(of: "-") {
            let rest = body[body.index(after: hyphen)...]
            guard !rest.isEmpty else { return nil }
            label = String(rest)
            body = body[..<hyphen]
        }
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(part) else { return nil }
            numbers.append(number)
        }
        components = numbers
        prereleaseLabel = label
    }

    /// 先頭の `v` を除いた形（`0.2.0`、`0.2.0-beta.1`）。
    public var description: String {
        let core = components.map(String.init).joined(separator: ".")
        return prereleaseLabel.map { "\(core)-\($0)" } ?? core
    }

    /// 末尾の 0 を除いた数字（`1.0` と `1.0.0` を同じに扱うため）。
    private var significant: ArraySlice<Int> {
        var end = components.count
        while end > 0, components[end - 1] == 0 { end -= 1 }
        return components[..<end]
    }

    public static func == (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        lhs.significant == rhs.significant && lhs.prereleaseLabel == rhs.prereleaseLabel
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(Array(significant))
        hasher.combine(prereleaseLabel)
    }

    /// 数字を前から比べる（足りない桁は 0）。数字が同じなら、試験的なものは正式なものより古い。
    public static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        switch (lhs.prereleaseLabel, rhs.prereleaseLabel) {
        case (nil, nil), (nil, _?): return false
        case (_?, nil): return true
        case let (left?, right?): return left < right
        }
    }
}

/// GitHub Releases の「最新のリリース」の応答から読んだもの。
public struct LatestRelease: Equatable, Sendable {
    public let tagName: String
    /// リリースのページ（ブラウザで開く先）。
    public let pageURL: URL
    public let isDraft: Bool
    public let isPrerelease: Bool
}

/// 知らせる新しいバージョン。
public struct AvailableUpdate: Equatable, Sendable {
    public let version: ReleaseVersion
    public let pageURL: URL

    public init(version: ReleaseVersion, pageURL: URL) {
        self.version = version
        self.pageURL = pageURL
    }
}

/// 確認の結果。
public enum UpdateCheckOutcome: Equatable, Sendable {
    /// これより新しい正式なリリースは無い。
    case upToDate
    case available(AvailableUpdate)
}

/// 確認できなかった理由。
public enum UpdateCheckFailure: Error, Equatable, Sendable {
    /// 通信できなかった（オフラインなど）。中身は OS の説明。
    case network(String)
    /// 問い合わせの回数の上限に達した。回数が戻る時刻（分かれば）。
    case rateLimited(resetAt: Date?)
    /// まだ公開されたリリースが無い（404）。
    case noPublishedRelease
    /// そのほかの HTTP の状態。
    case unexpectedStatus(Int)
    /// 応答の中身を読めなかった。
    case invalidResponse(String)
    /// このアプリ自身のバージョンを読めなかった。
    case currentVersionUnknown(String)

    /// 画面（「今すぐ確認」の結果）に出す理由。
    /// - Parameter now: 回数の上限が戻るまでの時間を数えるための今の時刻。
    public func message(now: Date) -> String {
        switch self {
        case .network(let detail):
            return tr("通信できませんでした（\(detail)）。")
        case .rateLimited(let resetAt):
            guard let resetAt, resetAt > now else {
                return tr("GitHub への問い合わせの回数の上限に達しました。しばらくしてからもう一度お試しください。")
            }
            let minutes = max(1, Int((resetAt.timeIntervalSince(now) / 60).rounded(.up)))
            return tr("GitHub への問い合わせの回数の上限に達しました。約 \(count: minutes) 分後にもう一度お試しください。")
        case .noPublishedRelease:
            return tr("まだ公開されたリリースがありません。")
        case .unexpectedStatus(let status):
            return tr("GitHub から予期しない応答がありました（HTTP \(status)）。")
        case .invalidResponse(let detail):
            return tr("GitHub の応答を読み取れませんでした（\(detail)）。")
        case .currentVersionUnknown(let text):
            return tr("このアプリのバージョン（\(text)）を読み取れませんでした。")
        }
    }

    /// ログに残す短い名前（理由の種類だけ。中身の文は載せない）。
    public var logName: String {
        switch self {
        case .network: return "network"
        case .rateLimited: return "rate-limited"
        case .noPublishedRelease: return "no-published-release"
        case .unexpectedStatus(let status): return "status-\(status)"
        case .invalidResponse: return "invalid-response"
        case .currentVersionUnknown: return "current-version-unknown"
        }
    }
}

/// 送る要求。普通の GET だけで、本文も利用者やリポジトリの情報も載せない。
public struct UpdateHTTPRequest: Equatable, Sendable {
    public let url: URL
    public let headers: [String: String]
    public var method: String { "GET" }
}

/// 受け取った応答。
public struct UpdateHTTPResponse: Equatable, Sendable {
    public let statusCode: Int
    /// 見出し。名前の大文字・小文字は問わずに引く（`header(_:)`）。
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    public func header(_ name: String) -> String? {
        let lowered = name.lowercased()
        return headers.first { $0.key.lowercased() == lowered }?.value
    }
}

/// 通信の部分。アプリは URLSession で、テストは応答の見本で差し替える。
public protocol UpdateTransport: Sendable {
    /// 要求を送って応答を返す。通信そのものが失敗したら投げる（`UpdateCheckFailure` ならそのまま、ほかは `.network` として扱う）。
    func send(_ request: UpdateHTTPRequest) async throws -> UpdateHTTPResponse
}

public enum UpdateCheck {
    /// 確認先のリポジトリ（公開リポジトリ）。
    public static let repository = "kajisho5/Terrapin"

    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!

    /// 自動の確認の間隔（1 日 1 回まで）。
    public static let interval: TimeInterval = 24 * 60 * 60

    /// 自動の確認の既定。利用者がオンにするまで、Terrapin は自分からは通信しない。
    public static let automaticCheckDefault = false

    /// 自動の確認がオンか。保存された値（`true` でも `false` でも）はそのまま使い、保存が無いときだけ既定にする。
    public static func automaticCheckEnabled(stored: Bool?) -> Bool {
        stored ?? automaticCheckDefault
    }

    /// 自動の確認をしてよいか。最後に確認した時刻から 1 日たっていれば true。
    /// 確認したことが無いとき、記録が今より先（時計が戻された）のときも true。
    public static func isDue(lastChecked: Date?, now: Date) -> Bool {
        guard let lastChecked else { return true }
        if lastChecked > now { return true }
        return now.timeIntervalSince(lastChecked) >= interval
    }

    /// 送る要求。見出しは User-Agent（GitHub が必須にしている）と Accept と Accept-Language だけ。
    /// Accept-Language は、OS が利用者の言語の設定を自動で付けないよう、決まった値にする。
    public static func request(appVersion: String) -> UpdateHTTPRequest {
        UpdateHTTPRequest(url: latestReleaseURL, headers: [
            "User-Agent": userAgent(appVersion: appVersion),
            "Accept": "application/vnd.github+json",
            "Accept-Language": "en",
        ])
    }

    /// `Terrapin/<バージョン>`。バージョンに数字・英字・点・ハイフン以外があれば `unknown` にする（見出しを壊さないため）。
    public static func userAgent(appVersion: String) -> String {
        let allowed = !appVersion.isEmpty && appVersion.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
        return "Terrapin/\(allowed ? appVersion : "unknown")"
    }

    /// 応答を読む。
    public static func interpret(_ response: UpdateHTTPResponse) -> Result<LatestRelease, UpdateCheckFailure> {
        switch response.statusCode {
        case 200:
            return parseRelease(response.body)
        case 404:
            return .failure(.noPublishedRelease)
        case 403, 429:
            // 回数の上限を超えると 403 か 429 で、x-ratelimit-remaining が 0 になる（上記の回数制限の文書）。
            let remaining = response.header("x-ratelimit-remaining")
            if remaining == "0" || (response.statusCode == 429 && remaining == nil) {
                let reset = response.header("x-ratelimit-reset").flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
                return .failure(.rateLimited(resetAt: reset))
            }
            return .failure(.unexpectedStatus(response.statusCode))
        default:
            return .failure(.unexpectedStatus(response.statusCode))
        }
    }

    private struct Payload: Decodable {
        let tag_name: String
        let html_url: String
        let draft: Bool?
        let prerelease: Bool?
    }

    static func parseRelease(_ body: Data) -> Result<LatestRelease, UpdateCheckFailure> {
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: body)
        } catch {
            return .failure(.invalidResponse(tr("tag_name と html_url を読めません")))
        }
        // ブラウザで開く先なので、このリポジトリのリリースのページ（https の github.com）だけを受け付ける。
        guard let url = URL(string: payload.html_url), url.scheme == "https", url.host == "github.com",
              url.path.hasPrefix("/\(repository)/releases/")
        else {
            return .failure(.invalidResponse(tr("リリースのページの場所が想定と違います")))
        }
        return .success(LatestRelease(
            tagName: payload.tag_name, pageURL: url,
            isDraft: payload.draft ?? false, isPrerelease: payload.prerelease ?? false
        ))
    }

    /// 今のバージョンと最新のリリースを比べる。試験的なもの（下書き・prerelease の印・ハイフン付きのタグ）は知らせない。
    public static func evaluate(currentVersion: String, latest: LatestRelease) -> Result<UpdateCheckOutcome, UpdateCheckFailure> {
        guard let current = ReleaseVersion(currentVersion) else {
            return .failure(.currentVersionUnknown(currentVersion))
        }
        guard let version = ReleaseVersion(latest.tagName) else {
            return .failure(.invalidResponse(tr("タグ「\(latest.tagName)」はバージョンの形ではありません")))
        }
        if latest.isDraft || latest.isPrerelease || version.isPrerelease { return .success(.upToDate) }
        return .success(version > current ? .available(AvailableUpdate(version: version, pageURL: latest.pageURL)) : .upToDate)
    }

    /// 「このバージョンは知らせない」にしたバージョンかどうか。
    public static func isIgnored(_ update: AvailableUpdate, ignoredVersion: String?) -> Bool {
        guard let ignoredVersion, let ignored = ReleaseVersion(ignoredVersion) else { return false }
        return ignored == update.version
    }

    /// 保存しておいた「新しいバージョン」を、起動し直したあとも出すか決める（起動のたびに通信しないため）。
    /// 今のバージョンが追いついた・知らせない設定にした・保存の中身が読めないときは nil。
    public static func restore(
        savedVersion: String?, savedPageURL: String?, currentVersion: String, ignoredVersion: String?
    ) -> AvailableUpdate? {
        guard let savedVersion, let version = ReleaseVersion(savedVersion), !version.isPrerelease,
              let savedPageURL, let url = URL(string: savedPageURL), url.scheme == "https", url.host == "github.com",
              let current = ReleaseVersion(currentVersion), version > current
        else { return nil }
        let update = AvailableUpdate(version: version, pageURL: url)
        return isIgnored(update, ignoredVersion: ignoredVersion) ? nil : update
    }
}

/// 要求を送り、応答を読み、今のバージョンと比べるまでをまとめたもの。
public struct UpdateChecker: Sendable {
    private let transport: any UpdateTransport

    public init(transport: any UpdateTransport) {
        self.transport = transport
    }

    public func check(currentVersion: String) async -> Result<UpdateCheckOutcome, UpdateCheckFailure> {
        let response: UpdateHTTPResponse
        do {
            response = try await transport.send(UpdateCheck.request(appVersion: currentVersion))
        } catch let failure as UpdateCheckFailure {
            return .failure(failure)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
        return UpdateCheck.interpret(response).flatMap { UpdateCheck.evaluate(currentVersion: currentVersion, latest: $0) }
    }
}
