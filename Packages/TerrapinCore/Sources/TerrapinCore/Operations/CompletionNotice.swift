import Foundation

/// 時間のかかった操作（Clone・Fetch・Pull・Push・Sync）が終わったときの通知の、出すかどうかの判断と文面。
/// 通知そのもの（macOS の UserNotifications）はアプリの側が受け持つ。ここは画面にも通知にも触らない。
public enum CompletionNotice {
    /// これ以上かかった操作だけを知らせる（秒）。短い操作まで知らせると通知が多すぎる。
    public static let minimumDuration: TimeInterval = 30

    /// 操作の終わり方。
    public enum Outcome: Equatable, Sendable {
        case succeeded
        case failed
        /// 利用者が自分で中止した。自分で止めたものは知らせない。
        case cancelled
    }

    /// 通知の許可の状態（macOS の `UNAuthorizationStatus` を、判断に要る 3 つにまとめたもの）。
    public enum Authorization: Equatable, Sendable {
        /// まだ聞いていない。
        case notDetermined
        /// 断られている（システム設定の「通知」で切ってある）。
        case denied
        case authorized
    }

    /// 終わった操作。
    public struct Completion: Equatable, Sendable {
        /// 操作の名前（`Push` など。画面の題と同じ英語の名前）。
        public let operation: String
        /// リポジトリの最上位の絶対パス（Clone では保存先）。通知にはフォルダの名前だけを出す。
        public let repositoryPath: String
        public let duration: TimeInterval
        public let outcome: Outcome

        public init(operation: String, repositoryPath: String, duration: TimeInterval, outcome: Outcome) {
            self.operation = operation
            self.repositoryPath = repositoryPath
            self.duration = duration
            self.outcome = outcome
        }
    }

    /// 通知に出す文字。
    public struct Content: Equatable, Sendable {
        public let title: String
        public let body: String

        public init(title: String, body: String) {
            self.title = title
            self.body = body
        }
    }

    /// 知らせるか。設定が入で、決めた時間以上かかり、その窓が前面でなく、成功か失敗で終わったときだけ。
    /// - Parameter windowIsFrontmost: 操作の窓がいちばん手前にあり、利用者が見ているか（窓を閉じたあとは false）。
    public static func shouldNotify(
        enabled: Bool, duration: TimeInterval, windowIsFrontmost: Bool, outcome: Outcome,
        minimumDuration: TimeInterval = CompletionNotice.minimumDuration
    ) -> Bool {
        guard enabled, !windowIsFrontmost, outcome != .cancelled else { return false }
        return duration >= minimumDuration
    }

    /// 設定を入にしたとき、許可を求めるか。まだ聞いていないときだけ（切のあいだは、許可のダイアログを出さない）。
    public static func shouldRequestAuthorization(enabling: Bool, authorization: Authorization) -> Bool {
        enabling && authorization == .notDetermined
    }

    /// 設定の画面に「通知が許可されていない」と出すか。入にしているのに断られているときだけ。
    public static func showsDeniedNote(enabled: Bool, authorization: Authorization) -> Bool {
        enabled && authorization == .denied
    }

    /// 通知の題と本文。出すのは操作の名前とリポジトリのフォルダの名前だけ。
    /// リモートの URL、資格情報、git のエラーの文面（URL を含むことがある）、フォルダの場所は出さない
    /// （通知はロック画面や画面の共有でほかの人に見えることがある）。
    public static func content(for completion: Completion) -> Content {
        let name = repositoryName(forPath: completion.repositoryPath)
        let title: String
        switch completion.outcome {
        case .failed: title = tr("\(completion.operation) に失敗しました")
        case .succeeded, .cancelled: title = tr("\(completion.operation) が終わりました")
        }
        return Content(title: title, body: name)
    }

    /// パスの最後の名前。改行などの制御文字は空白にする（通知の見た目を崩させない）。
    public static func repositoryName(forPath path: String) -> String {
        let name = (path as NSString).lastPathComponent
        let cleaned = String(name.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : Character($0) })
        return cleaned.trimmingCharacters(in: .whitespaces)
    }

    /// テスト用に時間の決まりを変える値（秒）を読む。数でない・負の値は使わない。
    public static func minimumDurationOverride(_ text: String?) -> TimeInterval? {
        guard let text, let value = TimeInterval(text), value >= 0, value.isFinite else { return nil }
        return value
    }
}
