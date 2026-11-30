import AppKit
import Foundation
import Observation
import TerrapinCore

/// 「新しいバージョンがあります」の通知（自前の通知だけ。ダウンロードや入れ替えはしない）。
///
/// - 自動の確認は既定でオフ（`UpdateCheck.automaticCheckDefault`）。オンにしたときだけ、常駐が行う（`startAutomaticChecks`）。
///   1 日 1 回まで。最後に確認した時刻を保存し、起動のたびには通信しない。
/// - 通信の準備（`URLSession` の生成）は、最初に実際に送るとき（オンの自動の確認か「今すぐ確認」）まで行わない。
///   起動時に作るのは `URLSessionUpdateTransport` の空の値だけで、`URLSession` は `static let`（最初に使うときに作られる）に持つ。
/// - 見つけたらメニューバーのメニューに項目を出す（`StatusItemController`）。窓は出さない。
/// - 自動の確認での失敗（オフライン・回数の上限・まだ公開リリースが無い）は、ログに残して次回へ回す（仕様）。
///   「今すぐ確認」では結果を文で見せる。
/// - 画面操作のテスト（DEBUG ビルドの `--ui-test`）では本物の通信をしない。環境変数 `TERRAPIN_UITEST_UPDATE_RESPONSE` が
///   指すファイルを応答の本文（HTTP 200）として読む。無ければ通信せずに失敗にする。
@Observable
final class UpdateNotifier {
    /// メニューに出す新しいバージョン。無ければ nil。
    private(set) var available: AvailableUpdate?
    private(set) var isChecking = false
    /// 「今すぐ確認」の結果の文。
    private(set) var resultText: String?
    private(set) var automaticCheck = Preferences.checkForUpdatesAutomatically

    /// このアプリのバージョン（Info.plist の CFBundleShortVersionString）。
    let currentVersion: String
    @ObservationIgnored private let checker: UpdateChecker
    @ObservationIgnored private var timer: Timer?

    #if DEBUG
    static let uiTestResponsePathKey = "TERRAPIN_UITEST_UPDATE_RESPONSE"
    #endif

    init() {
        currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        checker = UpdateChecker(transport: Self.makeTransport())
        // 前に見つけた新しいバージョンを出し直す（入れ替えて追いついた・知らせない設定にしたものは出さない）。
        let saved = Preferences.availableUpdate
        available = UpdateCheck.restore(
            savedVersion: saved?.version, savedPageURL: saved?.page,
            currentVersion: currentVersion, ignoredVersion: Preferences.ignoredUpdateVersion
        )
        if saved != nil, available == nil { Preferences.availableUpdate = nil }
    }

    private static func makeTransport() -> any UpdateTransport {
        #if DEBUG
        if CommandLine.arguments.contains("--ui-test") {
            if let path = ProcessInfo.processInfo.environment[uiTestResponsePathKey], !path.isEmpty {
                Log.path("update check uses a sample response for ui-test:", path)
                return SampleFileUpdateTransport(path: path)
            }
            return NoNetworkUpdateTransport()
        }
        #endif
        return URLSessionUpdateTransport()
    }

    func setAutomaticCheck(_ value: Bool) {
        guard value != automaticCheck else { return }
        automaticCheck = value
        Preferences.checkForUpdatesAutomatically = value
        Log.host.notice("automatic update check: \(value, privacy: .public)")
    }

    /// 常駐で 1 回だけ呼ぶ。起動の 1 分後と、その後 1 時間ごとに「最後の確認から 1 日たったか」を見て、たっていれば確認する。
    /// 起動の直後を避けるのは、ログインの直後で通信の準備ができていないことがあるため。
    func startAutomaticChecks() {
        guard timer == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in self?.checkIfDue() }
    }

    private func checkIfDue() {
        guard automaticCheck, !isChecking,
              UpdateCheck.isDue(lastChecked: Preferences.lastUpdateCheck, now: Date())
        else { return }
        Task { await self.runCheck(manual: false) }
    }

    /// 設定の「今すぐ確認」。
    @MainActor
    func checkNow() async {
        await runCheck(manual: true)
    }

    @MainActor
    private func runCheck(manual: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        if manual { resultText = tr("確認しています…") }
        // 結果によらず記録する（失敗しても、自動の確認は 1 日 1 回までのまま）。
        Preferences.lastUpdateCheck = Date()
        Log.host.notice("update check started (\(manual ? "manual" : "automatic", privacy: .public))")
        let result = await checker.check(currentVersion: currentVersion)
        isChecking = false
        switch result {
        case .success(.upToDate):
            Log.host.notice("update check: up to date (\(self.currentVersion, privacy: .public))")
            if manual { resultText = tr("最新です（バージョン \(currentVersion)）。") }
            // 前に知らせたものが取り下げられた場合も、知らせを消す。
            setAvailable(nil)
        case .success(.available(let update)):
            let ignored = UpdateCheck.isIgnored(update, ignoredVersion: Preferences.ignoredUpdateVersion)
            Log.host.notice("update check: \(update.version.description, privacy: .public) available (ignored: \(ignored, privacy: .public))")
            if manual {
                // 自分で確かめたときは、知らせない設定にしたバージョンでも知らせる（設定は解く）。
                if ignored { Preferences.ignoredUpdateVersion = nil }
                resultText = tr("新しいバージョン \(update.version) があります。メニューバーのメニューからリリースのページを開けます。")
                setAvailable(update)
            } else {
                setAvailable(ignored ? nil : update)
            }
        case .failure(let failure):
            let message = failure.message(now: Date())
            // 自動の確認では画面に出さず、次回へ回す（仕様）。理由はログに残す。
            Log.host.error("update check failed (\(failure.logName, privacy: .public)): \(message, privacy: .public)")
            if manual { resultText = tr("確認できませんでした。\(message)") }
        }
    }

    private func setAvailable(_ update: AvailableUpdate?) {
        available = update
        Preferences.availableUpdate = update.map { (version: $0.version.description, page: $0.pageURL.absoluteString) }
    }

    /// メニューの「新しいバージョン … があります」。リリースのページをブラウザで開く。
    func openReleasePage() {
        guard let available else { return }
        Log.host.notice("opening release page for \(available.version.description, privacy: .public)")
        if !NSWorkspace.shared.open(available.pageURL) {
            Log.host.error("could not open release page")
            DailyAlert.notify(title: tr("リリースのページを開けませんでした"), message: available.pageURL.absoluteString)
        }
    }

    /// メニューの「このバージョンは知らせない」。これより新しいバージョンが出れば、また知らせる。
    func ignoreAvailableVersion() {
        guard let available else { return }
        Preferences.ignoredUpdateVersion = available.version.description
        Log.host.notice("update \(available.version.description, privacy: .public) will not be notified")
        setAvailable(nil)
    }
}

/// 本物の通信。普通の GET だけを送る。クッキーや手元の保存（キャッシュ）は使わない。
private struct URLSessionUpdateTransport: UpdateTransport {
    private static let session = URLSession(configuration: .ephemeral)

    func send(_ request: UpdateHTTPRequest) async throws -> UpdateHTTPResponse {
        var urlRequest = URLRequest(url: request.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        urlRequest.httpMethod = request.method
        urlRequest.httpShouldHandleCookies = false
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await Self.session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateCheckFailure.invalidResponse(tr("HTTP の応答ではありません"))
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String { headers[key] = value }
        }
        return UpdateHTTPResponse(statusCode: http.statusCode, headers: headers, body: data)
    }
}

#if DEBUG
/// 画面操作のテスト用: ファイルの中身を、HTTP 200 の応答の本文として返す。
private struct SampleFileUpdateTransport: UpdateTransport {
    let path: String

    func send(_ request: UpdateHTTPRequest) async throws -> UpdateHTTPResponse {
        do {
            return UpdateHTTPResponse(statusCode: 200, body: try Data(contentsOf: URL(fileURLWithPath: path)))
        } catch {
            throw UpdateCheckFailure.invalidResponse(tr("テスト用の応答の見本を読めません: \(error.localizedDescription)"))
        }
    }
}

/// 画面操作のテストで見本が渡されなかったとき: 通信せずに失敗にする。
private struct NoNetworkUpdateTransport: UpdateTransport {
    func send(_ request: UpdateHTTPRequest) async throws -> UpdateHTTPResponse {
        throw UpdateCheckFailure.network(tr("画面操作のテスト中は通信しません"))
    }
}
#endif
