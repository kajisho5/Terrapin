import Foundation

/// `HostServiceProtocol.askPass` で渡す、`credential.helper` の設定の有無。
public enum AskPassHelperState: String, Sendable, CaseIterable {
    case set
    case unset
    /// 調べなかった、または調べられなかった。
    case unknown

    public init(configured: Bool?) {
        switch configured {
        case true?: self = .set
        case false?: self = .unset
        case nil: self = .unknown
        }
    }

    /// 受け取った文字列から戻す。知らない値は `.unknown`（案内を出さない側に倒す）。
    public init(wireValue: String) {
        self = AskPassHelperState(rawValue: wireValue) ?? .unknown
    }

    public var configured: Bool? {
        switch self {
        case .set: return true
        case .unset: return false
        case .unknown: return nil
        }
    }
}

/// `HostServiceProtocol.askPass` の結果。
public enum AskPassReplyStatus: String, Sendable, CaseIterable {
    /// 利用者が答えた。
    case answered
    /// 利用者がキャンセルした。
    case cancelled
    /// 常駐側が質問を受け付けなかった（呼び出し元が確かめられないなど）。askpass は自分で入力欄を出す。
    case refused

    /// 受け取った文字列から戻す。知らない値は `.refused`（答えとして扱わない側に倒す）。
    public init(wireValue: String) {
        self = AskPassReplyStatus(rawValue: wireValue) ?? .refused
    }
}
