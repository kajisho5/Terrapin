import AppKit
import Foundation
import Observation
import TerrapinCore
import UserNotifications

/// 通知を実際に出す先。本物は macOS の通知（`SystemNotificationBackend`）。
/// 画面操作のテストでは、通知にも許可にも触らない記録だけのもの（`RecordingNotificationBackend`）に差し替える。
protocol CompletionNotificationBackend: AnyObject {
    /// 通知を押したときに呼ぶ。引数は、通知に持たせた窓の名前（`DialogWindowManager` の key）。
    var onActivate: (String?) -> Void { get set }
    /// 押された通知を受け取れるようにする（通知の許可は求めない）。
    func prepare()
    func authorization() async -> CompletionNotice.Authorization
    /// 利用者に通知の許可を求める。初回だけ macOS がダイアログを出す。
    func requestAuthorization() async throws -> Bool
    func post(_ content: CompletionNotice.Content, windowKey: String) async throws
}

/// 時間のかかった操作（Clone・Fetch・Pull・Push・Sync）が終わったときの通知（Issue #84）。
///
/// - 既定は切。切のあいだは macOS の通知の仕組みに触らず、許可のダイアログも出さない。
///   設定で入にしたときに初めて許可を求める（Apple の案内:「Make the request in a context that helps people understand
///   why your app needs authorization」、https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications ）。
/// - 出すかどうかは `CompletionNotice.shouldNotify`（TerrapinCore）が決める。
/// - 通知に出すのは操作の名前とリポジトリのフォルダの名前だけ（`CompletionNotice.content`）。
/// - 画面操作のテスト（DEBUG ビルドの `--ui-test`）では、本物の通知も許可の要求も行わない。
///   出したことにした通知は、環境変数 `TERRAPIN_UITEST_NOTIFICATION_LOG` が指すファイルとログに記録する。
@Observable
final class CompletionNotifier {
    static let windowKeyInfoKey = "windowKey"

    #if DEBUG
    /// 出したことにした通知を 1 行ずつ足していくファイル。
    static let uiTestLogPathKey = "TERRAPIN_UITEST_NOTIFICATION_LOG"
    /// 許可を求められたときの答え。`deny` なら断る。それ以外・無しなら許可する。
    static let uiTestAuthorizationKey = "TERRAPIN_UITEST_NOTIFICATION_AUTHORIZATION"
    /// 「これ以上かかったら知らせる」の秒数の代わり（テストで 30 秒待たないため）。
    static let uiTestMinimumDurationKey = "TERRAPIN_UITEST_NOTIFICATION_MIN_SECONDS"
    /// `1` なら、操作の窓が前面でないものとして扱う（テストの窓はいつも前面にあるため）。
    static let uiTestAssumeBackgroundKey = "TERRAPIN_UITEST_NOTIFICATION_ASSUME_BACKGROUND"
    #endif

    private(set) var isEnabled = Preferences.notifyLongOperations
    private(set) var authorization: CompletionNotice.Authorization = .notDetermined
    /// 許可を求めること自体に失敗したときの理由（断られたときは `authorization` が `.denied` になるだけで、ここは nil）。
    private(set) var requestProblem: String?

    /// 設定の画面に「通知が許可されていない」と出すか。
    var showsDeniedNote: Bool {
        CompletionNotice.showsDeniedNote(enabled: isEnabled, authorization: authorization)
    }

    @ObservationIgnored private let backend: any CompletionNotificationBackend
    @ObservationIgnored private let minimumDuration: TimeInterval
    @ObservationIgnored private let assumesBackground: Bool
    /// 操作の窓が前面にあるか（`DialogWindowManager.isFrontmost`）。
    @ObservationIgnored var isWindowFrontmost: (String) -> Bool = { _ in false }

    init() {
        var minimumDuration = CompletionNotice.minimumDuration
        var assumesBackground = false
        var testBackend: (any CompletionNotificationBackend)?
        #if DEBUG
        if CommandLine.arguments.contains("--ui-test") {
            let environment = ProcessInfo.processInfo.environment
            testBackend = RecordingNotificationBackend(
                logPath: environment[Self.uiTestLogPathKey], denies: environment[Self.uiTestAuthorizationKey] == "deny"
            )
            if let value = CompletionNotice.minimumDurationOverride(environment[Self.uiTestMinimumDurationKey]) {
                minimumDuration = value
            }
            assumesBackground = environment[Self.uiTestAssumeBackgroundKey] == "1"
        }
        #endif
        self.backend = testBackend ?? SystemNotificationBackend()
        self.minimumDuration = minimumDuration
        self.assumesBackground = assumesBackground
    }

    /// 起動のときに 1 回呼ぶ。設定が入のときだけ、押された通知を受け取れるようにし、許可の状態を読む。
    /// - Parameter onActivate: 通知が押されたとき。引数は操作の窓の名前。
    func start(onActivate: @escaping (String?) -> Void) {
        backend.onActivate = onActivate
        guard isEnabled else { return }
        backend.prepare()
        Task { @MainActor in await self.refreshAuthorization() }
    }

    /// 設定の入・切。入にしたとき、まだ聞いていなければ通知の許可を求める。
    /// 断られても設定は入のままにし、設定の画面に直し方を出す（システム設定で許可すれば、そのまま届くようになる）。
    @MainActor
    func setEnabled(_ value: Bool) async {
        guard value != isEnabled else { return }
        isEnabled = value
        Preferences.notifyLongOperations = value
        requestProblem = nil
        guard value else { return }
        backend.prepare()
        authorization = await backend.authorization()
        guard CompletionNotice.shouldRequestAuthorization(enabling: value, authorization: authorization) else { return }
        do {
            let granted = try await backend.requestAuthorization()
            Log.host.notice("notification authorization requested: granted=\(granted, privacy: .public)")
        } catch {
            Log.host.error("notification authorization request failed: \(String(describing: error), privacy: .public)")
            requestProblem = tr("通知の許可を求められませんでした（\(error.localizedDescription)）。")
        }
        authorization = await backend.authorization()
    }

    /// 許可の状態を読み直す（システム設定で変えて戻ってきたときのため）。設定が切のあいだは読まない。
    @MainActor
    func refreshAuthorization() async {
        guard isEnabled else { return }
        authorization = await backend.authorization()
    }

    /// 操作が終わったとき（成功・失敗・中止のどれでも）に呼ぶ。メインスレッドから呼ぶ（操作の画面のモデルが、終わりの表示と同じ所で呼ぶ）。
    /// - Parameter windowKey: 操作の窓の名前（`DialogWindowManager` の key）。通知を押したときに前面に出す窓。
    func operationFinished(_ completion: CompletionNotice.Completion, windowKey: String) {
        let frontmost = assumesBackground ? false : isWindowFrontmost(windowKey)
        guard CompletionNotice.shouldNotify(
            enabled: isEnabled, duration: completion.duration, windowIsFrontmost: frontmost, outcome: completion.outcome,
            minimumDuration: minimumDuration
        ) else { return }
        let content = CompletionNotice.content(for: completion)
        Task { @MainActor in
            let current = await self.backend.authorization()
            self.authorization = current
            guard current == .authorized else {
                Log.host.notice("completion notification not posted: notifications are not authorized")
                return
            }
            do {
                try await self.backend.post(content, windowKey: windowKey)
                Log.host.notice("completion notification posted: \(completion.operation, privacy: .public)")
            } catch {
                Log.host.error("completion notification failed: \(String(describing: error), privacy: .public)")
            }
        }
    }
}

/// macOS の通知（UserNotifications）。設定が入になるまで、どのメソッドも呼ばれない。
///
/// `UNUserNotificationCenter.current()` はアプリの束（bundle）が要るので、使うときに初めて取る。
/// 通知の許可に、Info.plist の鍵や entitlement は要らない（ローカルの通知。Apple の資料に指定は無い）。
final class SystemNotificationBackend: NSObject, CompletionNotificationBackend, UNUserNotificationCenterDelegate {
    var onActivate: (String?) -> Void = { _ in }
    private var isPrepared = false

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    /// 画面操作のテストの起動では、ビルドの種類によらず本物の通知に触らない（許可のダイアログが、ほかのテストの画面を覆うため）。
    private static let isUITest = CommandLine.arguments.contains("--ui-test")

    func prepare() {
        guard !Self.isUITest, !isPrepared else { return }
        isPrepared = true
        center.delegate = self
    }

    func authorization() async -> CompletionNotice.Authorization {
        guard !Self.isUITest else { return .denied }
        let status = await center.notificationSettings().authorizationStatus
        switch status {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized, .provisional: return .authorized
        @unknown default: return .denied
        }
    }

    func requestAuthorization() async throws -> Bool {
        guard !Self.isUITest else { return false }
        return try await center.requestAuthorization(options: [.alert, .sound])
    }

    func post(_ content: CompletionNotice.Content, windowKey: String) async throws {
        guard !Self.isUITest else { return }
        let notification = UNMutableNotificationContent()
        notification.title = content.title
        notification.body = content.body
        notification.sound = .default
        notification.userInfo = [CompletionNotifier.windowKeyInfoKey: windowKey]
        // 同じ窓の通知は 1 つだけにする（同じ名前の要求は、前の通知を置き換える）。trigger が nil なら、すぐに届ける。
        let request = UNNotificationRequest(identifier: "completion:" + windowKey, content: notification, trigger: nil)
        try await center.add(request)
    }

    /// Terrapin のほかの窓が手前にあるとき（アプリが前面のとき）も、通知を出す。
    /// これを実装しないと、アプリが前面のあいだに届いた通知は出ない（「the system behaves as if you had passed the
    /// UNNotificationPresentationOptionNone option」）。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    /// 通知が押されたら、その操作の窓を前面に出す。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let key = response.notification.request.content.userInfo[CompletionNotifier.windowKeyInfoKey] as? String
            DispatchQueue.main.async { self.onActivate(key) }
        }
        completionHandler()
    }
}

#if DEBUG
/// 画面操作のテスト用。通知も許可のダイアログも出さず、出したことにした通知を記録するだけ（配布用ビルドには入らない）。
final class RecordingNotificationBackend: CompletionNotificationBackend {
    var onActivate: (String?) -> Void = { _ in }
    private let logPath: String?
    private let denies: Bool
    private var current: CompletionNotice.Authorization = .notDetermined

    init(logPath: String?, denies: Bool) {
        self.logPath = logPath
        self.denies = denies
        // 前の起動で入にした設定を引き継いだとき（`TERRAPIN_UITEST_KEEP_PREFERENCES`）は、そのときの答えが済んでいるものとして扱う。
        if Preferences.notifyLongOperations { current = denies ? .denied : .authorized }
    }

    func prepare() {}

    func authorization() async -> CompletionNotice.Authorization { current }

    func requestAuthorization() async throws -> Bool {
        current = denies ? .denied : .authorized
        Log.host.notice("ui-test notification authorization answered: \(!self.denies, privacy: .public)")
        return !denies
    }

    func post(_ content: CompletionNotice.Content, windowKey: String) async throws {
        Log.host.notice("ui-test completion notification recorded: \(content.title, privacy: .public)")
        guard let logPath, !logPath.isEmpty else { return }
        let line = Data((content.title + "\t" + content.body + "\n").utf8)
        if let handle = FileHandle(forWritingAtPath: logPath) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: URL(fileURLWithPath: logPath))
        }
    }
}
#endif
