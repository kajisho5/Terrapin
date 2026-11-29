import Foundation
import TerrapinIPC

/// 直接起動されたアプリが、動いている常駐サービスをそのままにするか、登録し直すか。
public enum AgentRegistrationDecision: Equatable, Sendable {
    case keep(KeepReason)
    case reregister(ReregisterReason)

    public enum KeepReason: String, Equatable, Sendable {
        /// 同じ場所・同じバージョン。
        case same
        /// 自分がディスクイメージの中や一時的な場所（App Translocation）から動いている。
        /// ここで登録すると、取り出した後に常駐が起動できなくなる。
        case ownLocationIsTemporary
        /// 常駐側のほうが新しい（古いコピーを開いた）。
        case agentIsNewer
        /// 同じバージョンのアプリが別の場所にもある。どちらが正しいか決められないので変えない。
        case sameVersionElsewhere
        /// バージョンの書き方が数字と点ではなく、新旧を比べられない。
        case versionsNotComparable
    }

    public enum ReregisterReason: String, Equatable, Sendable {
        /// 常駐側が場所とバージョンの問い合わせに答えない（問い合わせが無かった頃の古い常駐）。
        case agentDidNotAnswer
        /// 常駐側のアプリが元の場所に無い（移動・削除された）。
        case agentBundleMissing
        /// 同じ場所のアプリが別のバージョンに置き換えられている（常駐は置き換え前のまま動いている）。
        case replacedInPlace
        /// 自分のほうが新しい。
        case ownIsNewer
    }
}

public enum AgentRegistrationPolicy {
    /// - Parameters:
    ///   - own: 直接起動された、このアプリ。
    ///   - agent: 常駐側が答えた情報。答えなかった（問い合わせを知らない古い常駐）ときは nil。
    ///   - agentBundleExists: 常駐側のバンドルが、今もその場所にあるか。
    public static func decide(own: AgentIdentity, agent: AgentIdentity?, agentBundleExists: Bool) -> AgentRegistrationDecision {
        if isTemporaryLocation(own.bundlePath) { return .keep(.ownLocationIsTemporary) }
        guard let agent else { return .reregister(.agentDidNotAnswer) }
        if !agentBundleExists { return .reregister(.agentBundleMissing) }
        if agent.bundlePath == own.bundlePath {
            if agent.bundleVersion == own.bundleVersion && agent.executablePath == own.executablePath { return .keep(.same) }
            // 同じ場所のアプリは今ここにある自分。動いている常駐は置き換え前のもの。
            return .reregister(.replacedInPlace)
        }
        guard let ownVersion = own.bundleVersion, let agentVersion = agent.bundleVersion,
              let order = compareVersions(ownVersion, agentVersion)
        else { return .keep(.versionsNotComparable) }
        switch order {
        case .orderedDescending: return .reregister(.ownIsNewer)
        case .orderedAscending: return .keep(.agentIsNewer)
        case .orderedSame: return .keep(.sameVersionElsewhere)
        }
    }

    /// 「1.10.2」のような、数字を点でつないだバージョンを比べる。足りない桁は 0 とみなす（1.2 と 1.2.0 は同じ）。
    /// 数字と点以外を含むときは比べられないので nil。
    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult? {
        guard let left = numericComponents(lhs), let right = numericComponents(rhs) else { return nil }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a < b { return .orderedAscending }
            if a > b { return .orderedDescending }
        }
        return .orderedSame
    }

    /// ディスクイメージの中や、Gatekeeper が隔離して動かしている場所（App Translocation）か。
    public static func isTemporaryLocation(_ bundlePath: String) -> Bool {
        bundlePath.hasPrefix("/Volumes/") || bundlePath.contains("/AppTranslocation/")
    }

    private static func numericComponents(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(part) else { return nil }
            numbers.append(number)
        }
        return numbers
    }
}
