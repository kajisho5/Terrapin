import Foundation

/// ssh が askpass に伝えてくる、質問の種類（環境変数 `SSH_ASKPASS_PROMPT`）。
public enum AskPassMode: String, Equatable, Sendable {
    /// 文字を入力してもらう（git の質問と、ssh の普通の質問）。
    case input
    /// 「許可するか」だけを聞く（`SSH_ASKPASS_PROMPT=confirm`。ssh-agent の使用確認など）。答えは `yes`。
    case confirm
    /// 知らせるだけ（`SSH_ASKPASS_PROMPT=none`。セキュリティキーに触れる合図など）。ssh が終わったら止める。
    case notify

    public static let environmentKey = "SSH_ASKPASS_PROMPT"

    public init(environment: [String: String]) {
        switch environment[Self.environmentKey] {
        case "confirm": self = .confirm
        case "none": self = .notify
        default: self = .input
        }
    }
}

/// askpass の質問に対して出す入力欄の中身。画面の部品に依らない形で決め、App 側はこのとおりに出すだけにする。
public struct AskPassDialog: Equatable, Sendable {
    public enum Style: Equatable, Sendable {
        /// 入力を隠す欄（パスワード・パスフレーズ）。
        case secureField
        /// 入力を隠さない欄（ユーザー名など）。
        case textField
        /// ボタンだけ。押したら `confirmedAnswer` を返す。
        case confirmation
        /// 知らせるだけ。答えは返さない。
        case notice
    }

    public let title: String
    /// 説明。質問文は URL のパスワード部分を伏せて含める。
    public let message: String
    public let style: Style
    /// ssh のホスト鍵の指紋。ホスト鍵の確認のときだけ。
    public let fingerprint: String?
    public let okTitle: String
    public let cancelTitle: String
    /// 「キーチェーンに保存するには…」の案内。出さないときは nil。
    public let helperHint: String?
    /// `.confirmation` で OK を押したときに返す答え。
    public let confirmedAnswer: String?

    public static let helperHintText = tr("キーチェーンに保存するには設定の Git タブで credential.helper を osxkeychain にしてください。")

    /// 質問文から入力欄を決める。
    /// - Parameters:
    ///   - credentialHelperConfigured: `credential.helper` が設定されているか。調べられなかったときは nil（案内は出さない）。
    public static func make(prompt: String, mode: AskPassMode, credentialHelperConfigured: Bool?) -> AskPassDialog {
        let shown = AskPassPrompt.redactingURLPasswords(prompt.trimmingCharacters(in: .whitespacesAndNewlines))
        switch mode {
        case .confirm:
            return AskPassDialog(
                title: tr("SSH の確認"), message: shown, style: .confirmation, fingerprint: nil,
                okTitle: tr("許可する"), cancelTitle: tr("許可しない"), helperHint: nil, confirmedAnswer: "yes"
            )
        case .notify:
            return AskPassDialog(
                title: "SSH", message: shown, style: .notice, fingerprint: nil,
                okTitle: tr("閉じる"), cancelTitle: tr("閉じる"), helperHint: nil, confirmedAnswer: nil
            )
        case .input:
            break
        }

        let prompt = AskPassPrompt.classify(prompt)
        let hint = prompt.offersCredentialHelperHint && credentialHelperConfigured == false ? helperHintText : nil
        switch prompt {
        case .username(let target):
            return AskPassDialog(
                title: tr("ユーザー名の入力"),
                message: tr("\(AskPassPrompt.redactingURLPasswords(target)) のユーザー名を入力してください。"),
                style: .textField, fingerprint: nil, okTitle: "OK", cancelTitle: tr("キャンセル"),
                helperHint: hint, confirmedAnswer: nil
            )
        case .password(let target):
            return AskPassDialog(
                title: tr("パスワードの入力"),
                message: tr("\(AskPassPrompt.redactingURLPasswords(target)) のパスワード（またはアクセストークン）を入力してください。"),
                style: .secureField, fingerprint: nil, okTitle: "OK", cancelTitle: tr("キャンセル"),
                helperHint: hint, confirmedAnswer: nil
            )
        case .sshPassphrase(let keyPath):
            return AskPassDialog(
                title: tr("SSH 鍵のパスフレーズ"),
                message: tr("鍵 \(keyPath) のパスフレーズを入力してください。"),
                style: .secureField, fingerprint: nil, okTitle: "OK", cancelTitle: tr("キャンセル"),
                helperHint: nil, confirmedAnswer: nil
            )
        case .hostKeyConfirmation(let host, let fingerprint, _):
            let name = host.map { tr("「\($0)」") } ?? tr("接続先")
            return AskPassDialog(
                title: tr("接続先のホストを信頼しますか"),
                message: tr("\(name)には初めて接続します。指紋が接続先の公開している値と一致するときだけ信頼してください。\n\n\(shown)"),
                style: .confirmation, fingerprint: fingerprint, okTitle: tr("信頼する"), cancelTitle: tr("やめる"),
                helperHint: nil, confirmedAnswer: "yes"
            )
        case .other:
            // 何を聞かれているか分からないので、入力は隠しておく。
            return AskPassDialog(
                title: tr("認証の入力"), message: shown, style: .secureField, fingerprint: nil,
                okTitle: "OK", cancelTitle: tr("キャンセル"), helperHint: nil, confirmedAnswer: nil
            )
        }
    }

    /// 入力欄の結果から、askpass が標準出力に書く答えを決める。nil は「答えない」（キャンセル）。
    /// - Parameters:
    ///   - accepted: OK（または「信頼する」「許可する」）が押されたか。
    ///   - text: 入力された文字。
    public func answer(accepted: Bool, text: String) -> String? {
        guard accepted else { return nil }
        switch style {
        case .secureField, .textField:
            // git / ssh は答えを最初の改行までしか読まない。改行を含む入力は途中で切れるので受け付けない。
            return text.contains(where: \.isNewline) ? nil : text
        case .confirmation:
            return confirmedAnswer
        case .notice:
            return nil
        }
    }
}

extension AskPassPrompt {
    /// URL の質問（HTTPS のユーザー名・パスワード）か。保存の案内を出すかどうかに使う。
    public var offersCredentialHelperHint: Bool {
        switch self {
        case .username(let target), .password(let target):
            return target.contains("://")
        default:
            return false
        }
    }

    /// 質問にある URL（`credential.helper` を URL ごとに調べるため）。
    public var url: String? {
        switch self {
        case .username(let target), .password(let target):
            return target.contains("://") ? target : nil
        default:
            return nil
        }
    }

    /// 文中の URL に含まれるパスワード（`https://user:secret@host` の `secret`）を `****` に置き換える。
    public static func redactingURLPasswords(_ text: String) -> String {
        let range = NSRange(location: 0, length: NSString(string: text).length)
        return urlPasswordPattern.stringByReplacingMatches(in: text, range: range, withTemplate: "$1:****@")
    }

    // 固定の正規表現なので、作れないのはこのコードの誤り。黙って伏せずに返すことがないよう、ここで止める。
    private static let urlPasswordPattern = try! NSRegularExpression(
        pattern: #"([A-Za-z][A-Za-z0-9+.\-]*://[^\s/@:']*):[^\s/@']*@"#
    )
}
