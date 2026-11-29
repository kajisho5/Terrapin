import Foundation
import Security

/// 自分自身の署名情報。通信相手が同じ開発チームの署名かどうかの確認に使う。
enum CodeSignature {
    static let teamID: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess,
              let dictionary = info as? [String: Any]
        else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }()

    /// 接続を許す相手の条件。仮署名のビルドでは Team ID が無いため nil になる。
    static var peerRequirement: String? {
        teamID.map { "anchor apple generic and certificate leaf[subject.OU] = \"\($0)\"" }
    }
}
