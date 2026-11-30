import Foundation
import XCTest
@testable import TerrapinCore

/// 「新しいバージョンがあります」の通知の、バージョンの比較・応答の読み取り・確認の間隔。
/// 応答はすべて架空の見本（実在のリリースの中身ではない）。
final class UpdateCheckTests: XCTestCase {
    private let pageURL = "https://github.com/kajisho5/Terrapin/releases/tag/v0.2.0"

    private func version(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> ReleaseVersion {
        guard let parsed = ReleaseVersion(text) else {
            XCTFail("\(text) を読めない", file: file, line: line)
            return ReleaseVersion("0")!
        }
        return parsed
    }

    private func releaseJSON(tag: String, url: String? = nil, draft: Bool = false, prerelease: Bool = false) -> Data {
        let object: [String: Any] = [
            "tag_name": tag, "html_url": url ?? "https://github.com/kajisho5/Terrapin/releases/tag/\(tag)",
            "name": "Terrapin sample", "draft": draft, "prerelease": prerelease,
            "body": "架空のリリースノート", "assets": [],
        ]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    // MARK: - バージョンの読み取り

    func testParsesWithAndWithoutLeadingV() {
        XCTAssertEqual(version("v0.1.0"), version("0.1.0"))
        XCTAssertEqual(version("V1.2.3").components, [1, 2, 3])
        XCTAssertEqual(version(" 0.1.0\n").description, "0.1.0")
        XCTAssertEqual(version("v0.2.0").description, "0.2.0")
    }

    func testHyphenMarksPrerelease() {
        let beta = version("v0.2.0-beta.1")
        XCTAssertTrue(beta.isPrerelease)
        XCTAssertEqual(beta.prereleaseLabel, "beta.1")
        XCTAssertEqual(beta.components, [0, 2, 0])
        XCTAssertEqual(beta.description, "0.2.0-beta.1")
        XCTAssertFalse(version("0.2.0").isPrerelease)
    }

    func testRejectsMalformedVersions() {
        for text in ["", "v", "release", "1..0", ".1", "1.", "1.a", "0.2.0-", "1.0.0+build.5", "１.０", "-1.0", "v 1.0", "1.0 beta"] {
            XCTAssertNil(ReleaseVersion(text), "「\(text)」は読まない")
        }
    }

    // MARK: - バージョンの比較

    func testNumericComparisonNotTextual() {
        XCTAssertGreaterThan(version("0.10.0"), version("0.9.0"))
        XCTAssertGreaterThan(version("1.0.0"), version("0.99.99"))
        XCTAssertGreaterThan(version("0.1.10"), version("0.1.9"))
        XCTAssertLessThan(version("0.1.0"), version("0.2.0"))
    }

    func testMissingComponentsCountAsZero() {
        XCTAssertEqual(version("1.0"), version("1.0.0"))
        XCTAssertEqual(version("1"), version("1.0.0"))
        XCTAssertFalse(version("1.0") < version("1.0.0"))
        XCTAssertFalse(version("1.0.0") < version("1.0"))
        XCTAssertGreaterThan(version("1.0.1"), version("1.0"))
        XCTAssertEqual(Set([version("1.0"), version("1.0.0")]).count, 1)
    }

    func testPrereleaseIsOlderThanSameStable() {
        XCTAssertLessThan(version("0.2.0-beta.1"), version("0.2.0"))
        XCTAssertGreaterThan(version("0.2.0-beta.1"), version("0.1.0"))
        XCTAssertLessThan(version("0.2.0-alpha"), version("0.2.0-beta"))
        XCTAssertNotEqual(version("0.2.0-beta"), version("0.2.0"))
    }

    // MARK: - 応答の読み取り

    func testReadsLatestRelease() throws {
        let result = UpdateCheck.interpret(UpdateHTTPResponse(statusCode: 200, body: releaseJSON(tag: "v0.2.0")))
        let release = try result.get()
        XCTAssertEqual(release.tagName, "v0.2.0")
        XCTAssertEqual(release.pageURL.absoluteString, pageURL)
        XCTAssertFalse(release.isDraft)
        XCTAssertFalse(release.isPrerelease)
    }

    func testMissingDraftAndPrereleaseFieldsMeanFalse() throws {
        let body = Data(#"{"tag_name":"v0.3.0","html_url":"https://github.com/kajisho5/Terrapin/releases/tag/v0.3.0"}"#.utf8)
        let release = try UpdateCheck.interpret(UpdateHTTPResponse(statusCode: 200, body: body)).get()
        XCTAssertFalse(release.isDraft)
        XCTAssertFalse(release.isPrerelease)
    }

    func testRejectsBrokenOrIncompleteBody() {
        for body in ["", "not json", "{}", #"{"tag_name":"v0.2.0"}"#, #"{"html_url":"https://github.com/kajisho5/Terrapin/releases/tag/v0.2.0"}"#, "[]"] {
            let result = UpdateCheck.interpret(UpdateHTTPResponse(statusCode: 200, body: Data(body.utf8)))
            guard case .failure(.invalidResponse) = result else {
                XCTFail("「\(body)」は読めない応答として扱う: \(result)")
                continue
            }
        }
    }

    /// ブラウザで開く先は、このリポジトリのリリースのページ（https の github.com）だけ。
    func testRejectsUnexpectedPageURL() {
        for url in [
            "http://github.com/kajisho5/Terrapin/releases/tag/v0.2.0",
            "https://example.com/kajisho5/Terrapin/releases/tag/v0.2.0",
            "https://github.com/sample-owner/sample-shop/releases/tag/v0.2.0",
            "https://github.com.example.invalid/kajisho5/Terrapin/releases/tag/v0.2.0",
            "file:///tmp/sample",
            "not a url",
        ] {
            let result = UpdateCheck.interpret(UpdateHTTPResponse(statusCode: 200, body: releaseJSON(tag: "v0.2.0", url: url)))
            guard case .failure(.invalidResponse) = result else {
                XCTFail("\(url) は受け付けない: \(result)")
                continue
            }
        }
    }

    func testNotFoundMeansNoPublishedRelease() {
        let body = Data(#"{"message":"Not Found","status":"404"}"#.utf8)
        XCTAssertEqual(UpdateCheck.interpret(UpdateHTTPResponse(statusCode: 404, body: body)), .failure(.noPublishedRelease))
    }

    func testRateLimitIsRecognizedFromHeaders() {
        let forbidden = UpdateHTTPResponse(
            statusCode: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1800000000"], body: Data()
        )
        XCTAssertEqual(UpdateCheck.interpret(forbidden), .failure(.rateLimited(resetAt: Date(timeIntervalSince1970: 1_800_000_000))))

        let tooMany = UpdateHTTPResponse(statusCode: 429, headers: ["x-ratelimit-remaining": "0"], body: Data())
        XCTAssertEqual(UpdateCheck.interpret(tooMany), .failure(.rateLimited(resetAt: nil)))

        let tooManyWithoutHeaders = UpdateHTTPResponse(statusCode: 429, body: Data())
        XCTAssertEqual(UpdateCheck.interpret(tooManyWithoutHeaders), .failure(.rateLimited(resetAt: nil)))
    }

    /// 回数が残っている 403 は、回数の上限ではない。
    func testForbiddenWithRemainingIsUnexpected() {
        let forbidden = UpdateHTTPResponse(statusCode: 403, headers: ["x-ratelimit-remaining": "42"], body: Data())
        XCTAssertEqual(UpdateCheck.interpret(forbidden), .failure(.unexpectedStatus(403)))
        XCTAssertEqual(UpdateCheck.interpret(UpdateHTTPResponse(statusCode: 403, body: Data())), .failure(.unexpectedStatus(403)))
    }

    func testOtherStatusesAreUnexpected() {
        for status in [301, 410, 500, 502, 503] {
            XCTAssertEqual(UpdateCheck.interpret(UpdateHTTPResponse(statusCode: status, body: Data())), .failure(.unexpectedStatus(status)))
        }
    }

    func testHeaderLookupIgnoresCase() {
        let response = UpdateHTTPResponse(statusCode: 200, headers: ["X-RateLimit-Remaining": "7"], body: Data())
        XCTAssertEqual(response.header("x-ratelimit-remaining"), "7")
        XCTAssertEqual(response.header("X-RATELIMIT-REMAINING"), "7")
        XCTAssertNil(response.header("x-ratelimit-reset"))
    }

    // MARK: - 比べた結果

    private func release(_ tag: String, draft: Bool = false, prerelease: Bool = false) -> LatestRelease {
        LatestRelease(
            tagName: tag, pageURL: URL(string: "https://github.com/kajisho5/Terrapin/releases/tag/\(tag)")!,
            isDraft: draft, isPrerelease: prerelease
        )
    }

    func testNewerReleaseIsAvailable() {
        let result = UpdateCheck.evaluate(currentVersion: "0.1.0", latest: release("v0.2.0"))
        XCTAssertEqual(result, .success(.available(AvailableUpdate(version: version("0.2.0"), pageURL: URL(string: pageURL)!))))
        XCTAssertEqual(UpdateCheck.evaluate(currentVersion: "0.9.0", latest: release("v0.10.0")),
                       .success(.available(AvailableUpdate(version: version("0.10.0"), pageURL: release("v0.10.0").pageURL))))
    }

    func testSameOrOlderReleaseIsUpToDate() {
        XCTAssertEqual(UpdateCheck.evaluate(currentVersion: "0.1.0", latest: release("v0.1.0")), .success(.upToDate))
        XCTAssertEqual(UpdateCheck.evaluate(currentVersion: "0.1.0", latest: release("0.1")), .success(.upToDate))
        XCTAssertEqual(UpdateCheck.evaluate(currentVersion: "0.10.0", latest: release("v0.9.0")), .success(.upToDate))
    }

    /// 試験的なもの（ハイフン付き・prerelease の印・下書き）は、新しくても知らせない。
    func testPrereleasesAreNotNotified() {
        XCTAssertEqual(UpdateCheck.evaluate(currentVersion: "0.1.0", latest: release("v0.2.0-beta.1")), .success(.upToDate))
        XCTAssertEqual(UpdateCheck.evaluate(currentVersion: "0.1.0", latest: release("v0.2.0", prerelease: true)), .success(.upToDate))
        XCTAssertEqual(UpdateCheck.evaluate(currentVersion: "0.1.0", latest: release("v0.2.0", draft: true)), .success(.upToDate))
    }

    /// 試験的なものを使っている人には、同じ数字の正式なリリースを知らせる。
    func testStableAfterOwnPrereleaseIsAvailable() {
        guard case .success(.available(let update)) = UpdateCheck.evaluate(currentVersion: "0.2.0-beta.1", latest: release("v0.2.0")) else {
            return XCTFail("正式な 0.2.0 を知らせる")
        }
        XCTAssertEqual(update.version.description, "0.2.0")
    }

    func testUnreadableVersionsAreFailures() {
        XCTAssertEqual(UpdateCheck.evaluate(currentVersion: "dev", latest: release("v0.2.0")), .failure(.currentVersionUnknown("dev")))
        guard case .failure(.invalidResponse) = UpdateCheck.evaluate(currentVersion: "0.1.0", latest: release("nightly")) else {
            return XCTFail("バージョンの形でないタグは読めない応答")
        }
    }

    // MARK: - 知らせない設定と、起動し直したあと

    func testIgnoredVersionMatchesRegardlessOfLeadingV() {
        let update = AvailableUpdate(version: version("0.2.0"), pageURL: URL(string: pageURL)!)
        XCTAssertTrue(UpdateCheck.isIgnored(update, ignoredVersion: "0.2.0"))
        XCTAssertTrue(UpdateCheck.isIgnored(update, ignoredVersion: "v0.2.0"))
        XCTAssertFalse(UpdateCheck.isIgnored(update, ignoredVersion: "0.1.0"))
        XCTAssertFalse(UpdateCheck.isIgnored(update, ignoredVersion: nil))
        XCTAssertFalse(UpdateCheck.isIgnored(update, ignoredVersion: "garbage"))
    }

    func testRestoreKeepsOnlyStillNewerAndNotIgnored() {
        let restored = UpdateCheck.restore(savedVersion: "0.2.0", savedPageURL: pageURL, currentVersion: "0.1.0", ignoredVersion: nil)
        XCTAssertEqual(restored, AvailableUpdate(version: version("0.2.0"), pageURL: URL(string: pageURL)!))
        // 入れ替えて追いついた。
        XCTAssertNil(UpdateCheck.restore(savedVersion: "0.2.0", savedPageURL: pageURL, currentVersion: "0.2.0", ignoredVersion: nil))
        // 知らせない設定にした。
        XCTAssertNil(UpdateCheck.restore(savedVersion: "0.2.0", savedPageURL: pageURL, currentVersion: "0.1.0", ignoredVersion: "0.2.0"))
        // 保存が無い・壊れている。
        XCTAssertNil(UpdateCheck.restore(savedVersion: nil, savedPageURL: nil, currentVersion: "0.1.0", ignoredVersion: nil))
        XCTAssertNil(UpdateCheck.restore(savedVersion: "0.2.0", savedPageURL: "https://example.com/x", currentVersion: "0.1.0", ignoredVersion: nil))
        XCTAssertNil(UpdateCheck.restore(savedVersion: "0.2.0-beta", savedPageURL: pageURL, currentVersion: "0.1.0", ignoredVersion: nil))
    }

    // MARK: - 確認の間隔

    func testDueOncePerDay() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(UpdateCheck.isDue(lastChecked: nil, now: now))
        XCTAssertFalse(UpdateCheck.isDue(lastChecked: now, now: now))
        XCTAssertFalse(UpdateCheck.isDue(lastChecked: now.addingTimeInterval(-23 * 3600), now: now))
        XCTAssertTrue(UpdateCheck.isDue(lastChecked: now.addingTimeInterval(-24 * 3600), now: now))
        XCTAssertTrue(UpdateCheck.isDue(lastChecked: now.addingTimeInterval(-30 * 24 * 3600), now: now))
        // 時計が戻された（記録が今より先）。
        XCTAssertTrue(UpdateCheck.isDue(lastChecked: now.addingTimeInterval(3600), now: now))
    }

    /// 1 日 1 回なら、ログインなしの上限（1 時間に 60 回）に十分おさまる。
    func testIntervalStaysFarBelowUnauthenticatedLimit() {
        XCTAssertLessThanOrEqual(3600 / UpdateCheck.interval, 60)
        XCTAssertGreaterThanOrEqual(UpdateCheck.interval, 24 * 3600)
    }

    // MARK: - 自動の確認の既定

    /// 何も保存していないときは、自動の確認はオフ（利用者がオンにするまで、自分からは通信しない）。
    func testAutomaticCheckIsOffByDefault() {
        XCTAssertFalse(UpdateCheck.automaticCheckDefault)
        XCTAssertFalse(UpdateCheck.automaticCheckEnabled(stored: nil))
    }

    /// すでに保存された値は、オンでもオフでも既定に上書きされない。
    func testStoredAutomaticCheckChoiceIsKept() {
        XCTAssertTrue(UpdateCheck.automaticCheckEnabled(stored: true))
        XCTAssertFalse(UpdateCheck.automaticCheckEnabled(stored: false))
    }

    // MARK: - 送る要求

    func testRequestIsPlainGETWithoutUserData() {
        let request = UpdateCheck.request(appVersion: "0.1.0")
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.url.absoluteString, "https://api.github.com/repos/kajisho5/Terrapin/releases/latest")
        XCTAssertNil(request.url.query)
        XCTAssertEqual(request.headers, [
            "User-Agent": "Terrapin/0.1.0", "Accept": "application/vnd.github+json", "Accept-Language": "en",
        ])
    }

    func testUserAgentKeepsOnlySafeVersionText() {
        XCTAssertEqual(UpdateCheck.userAgent(appVersion: "0.2.0-beta.1"), "Terrapin/0.2.0-beta.1")
        XCTAssertEqual(UpdateCheck.userAgent(appVersion: ""), "Terrapin/unknown")
        XCTAssertEqual(UpdateCheck.userAgent(appVersion: "0.1.0\r\nX-Sample: 1"), "Terrapin/unknown")
        XCTAssertEqual(UpdateCheck.userAgent(appVersion: "0.1.0 (Test User)"), "Terrapin/unknown")
    }

    // MARK: - 理由の文

    func testFailureMessages() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(UpdateCheckFailure.noPublishedRelease.message(now: now), "まだ公開されたリリースがありません。")
        XCTAssertEqual(UpdateCheckFailure.network("オフラインのようです").message(now: now), "通信できませんでした（オフラインのようです）。")
        XCTAssertEqual(UpdateCheckFailure.unexpectedStatus(500).message(now: now), "GitHub から予期しない応答がありました（HTTP 500）。")
        XCTAssertTrue(UpdateCheckFailure.rateLimited(resetAt: now.addingTimeInterval(601)).message(now: now).contains("約 11 分後"))
        XCTAssertTrue(UpdateCheckFailure.rateLimited(resetAt: now.addingTimeInterval(5)).message(now: now).contains("約 1 分後"))
        XCTAssertTrue(UpdateCheckFailure.rateLimited(resetAt: nil).message(now: now).contains("しばらくしてから"))
        XCTAssertTrue(UpdateCheckFailure.rateLimited(resetAt: now.addingTimeInterval(-10)).message(now: now).contains("しばらくしてから"))
        XCTAssertEqual(UpdateCheckFailure.currentVersionUnknown("dev").message(now: now), "このアプリのバージョン（dev）を読み取れませんでした。")
    }

    // MARK: - 通信を差し替えた確認

    private struct SampleTransport: UpdateTransport {
        let reply: @Sendable (UpdateHTTPRequest) throws -> UpdateHTTPResponse
        func send(_ request: UpdateHTTPRequest) async throws -> UpdateHTTPResponse { try reply(request) }
    }

    private struct SampleOffline: Error, LocalizedError {
        var errorDescription: String? { "オフラインのようです" }
    }

    func testCheckerFindsNewerVersionFromSample() async {
        let body = releaseJSON(tag: "v0.2.0")
        let checker = UpdateChecker(transport: SampleTransport { request in
            XCTAssertEqual(request.headers["User-Agent"], "Terrapin/0.1.0")
            return UpdateHTTPResponse(statusCode: 200, body: body)
        })
        let result = await checker.check(currentVersion: "0.1.0")
        XCTAssertEqual(result, .success(.available(AvailableUpdate(version: version("0.2.0"), pageURL: URL(string: pageURL)!))))
    }

    func testCheckerReportsUpToDateFromSample() async {
        let body = releaseJSON(tag: "v0.1.0")
        let checker = UpdateChecker(transport: SampleTransport { _ in UpdateHTTPResponse(statusCode: 200, body: body) })
        let result = await checker.check(currentVersion: "0.1.0")
        XCTAssertEqual(result, .success(.upToDate))
    }

    func testCheckerTurnsTransportErrorsIntoNetworkFailure() async {
        let checker = UpdateChecker(transport: SampleTransport { _ in throw SampleOffline() })
        let result = await checker.check(currentVersion: "0.1.0")
        XCTAssertEqual(result, .failure(.network("オフラインのようです")))
    }

    func testCheckerPassesThroughTransportFailures() async {
        let checker = UpdateChecker(transport: SampleTransport { _ in throw UpdateCheckFailure.invalidResponse("見本") })
        let result = await checker.check(currentVersion: "0.1.0")
        XCTAssertEqual(result, .failure(.invalidResponse("見本")))
    }

    func testCheckerReportsNotFoundAndRateLimit() async {
        let notFound = UpdateChecker(transport: SampleTransport { _ in UpdateHTTPResponse(statusCode: 404, body: Data()) })
        let notFoundResult = await notFound.check(currentVersion: "0.1.0")
        XCTAssertEqual(notFoundResult, .failure(.noPublishedRelease))
        let limited = UpdateChecker(transport: SampleTransport { _ in
            UpdateHTTPResponse(statusCode: 403, headers: ["x-ratelimit-remaining": "0"], body: Data())
        })
        let limitedResult = await limited.check(currentVersion: "0.1.0")
        XCTAssertEqual(limitedResult, .failure(.rateLimited(resetAt: nil)))
    }
}
