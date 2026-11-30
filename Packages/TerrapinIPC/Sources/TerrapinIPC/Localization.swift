import Foundation

/// 画面に出す文の、訳を引くための鍵と差し込む値（Issue #27）。
///
/// `"「\(name)」を削除しました"` のように書くと、鍵は `「%@」を削除しました`、値は `[name]` になる。
/// 差し込む値は型によらず `%@`（文字列にしてから差し込む）。文の中の `%` は鍵では `%%` になる。
/// 数で英語の形が変わる文（1 commit / 2 commits）は、数を `\(count: n)` と書く。鍵では `%lld` になり、
/// 表の複数形（String Catalog の Vary by Plural）から形を選ぶ。`count:` を使う文は、差し込む値をその数 1 つだけにする。
/// 鍵の作り方は `Scripts/check-localization.py` と同じで、表（.xcstrings）に全部の鍵があるかをそこで確かめる。
public struct LocalizedText: ExpressibleByStringInterpolation, Sendable, Equatable {
    /// 表を引く鍵（今の日本語の文。差し込む所は %@、数は %lld）。
    public let key: String
    /// 差し込む値（文字列にしたもの）。順番は鍵の %@・%lld の順。
    public let arguments: [String]
    /// `\(count:)` で差し込んだ数（複数形を選ぶのに使う）。無ければ nil。
    public let count: Int?
    /// 文脈（同じ日本語でも英語では語が分かれるときの見分け。例: ボタンの「追加」= Add、状態の「追加」= Added）。
    /// 表を引く鍵は `鍵||文脈` になる。日本語の表示は文脈を含まない元の文のまま。
    public let context: String?

    public init(key: String, arguments: [String] = [], count: Int? = nil, context: String? = nil) {
        self.key = key
        self.arguments = arguments
        self.count = count
        self.context = context
    }

    /// 表を引く鍵（文脈があれば `鍵||文脈`）。`Scripts/check-localization.py` と同じ形。
    public var lookupKey: String {
        context.map { key + LocalizedText.contextSeparator + $0 } ?? key
    }

    static let contextSeparator = "||"

    /// 文脈を付けたもの。
    public func with(context: String) -> LocalizedText {
        LocalizedText(key: key, arguments: arguments, count: count, context: context)
    }

    public init(stringLiteral value: String) {
        self.init(key: Self.escape(value))
    }

    public init(stringInterpolation: StringInterpolation) {
        self.init(key: stringInterpolation.key, arguments: stringInterpolation.arguments, count: stringInterpolation.count)
    }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [String] = []
        var count: Int?

        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + interpolationCount * 2)
        }

        public mutating func appendLiteral(_ literal: String) {
            key += LocalizedText.escape(literal)
        }

        /// 普通の文字列の補間（`"\(value)"`）と同じ文字列にして差し込む。
        public mutating func appendInterpolation<T>(_ value: T) {
            key += "%@"
            arguments.append(String(describing: value))
        }

        /// 数（英語などで形が変わる）。鍵では %lld。表示は普通の整数の補間と同じ（区切りの「,」は付けない）。
        public mutating func appendInterpolation<T: BinaryInteger>(count value: T) {
            key += "%lld"
            arguments.append(String(value))
            count = Int(clamping: value)
        }
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "%", with: "%%")
    }
}

/// 訳を引いて、値を差し込んだ文にする。
public enum Localization {
    /// `bundle` の表 `table`（`<table>.xcstrings` から Xcode が作る `<言語>.lproj/<table>.strings`）を引く。
    ///
    /// 言語は `bundle` が選んだもの（Mac の「言語と地域」の設定と、アプリの持っている言語から決まる。
    /// 持っていない言語なら開発言語の英語）。表に鍵が無いときは鍵（日本語）のまま出る。
    /// 抜けは `Scripts/check-localization.py` で落とす。
    /// Linux（パッケージのテスト）には表が無いので、いつも鍵のまま（今の日本語の文）になる。
    ///
    /// 数（`\(count:)`）のある文は、Foundation の正規の道（表から引いた書式を `String.localizedStringWithFormat` に渡す）で
    /// 差し込む。表に複数形がある鍵では、Xcode が作る `.stringsdict` から数に合う形が選ばれる。
    /// ただし `localizedStringWithFormat` は数に地域の区切り（1,023）を付けるので、区切りの無い数（1023）に戻す
    /// （今までの文と同じ表示にするため。Linux の自前の差し込みとも同じになる）。
    public static func string(_ text: LocalizedText, table: String, bundle: Bundle = .main) -> String {
        #if canImport(Darwin)
        // 表に鍵が無いときは、文脈を含まない元の文（日本語）を返させる（value に渡す）。
        if let count = text.count {
            let format = bundle.localizedString(forKey: text.lookupKey, value: text.key, table: table)
            return ungrouped(String.localizedStringWithFormat(format, count), count: count)
        }
        return format(bundle.localizedString(forKey: text.lookupKey, value: text.key, table: table), text.arguments)
        #else
        return string(text) { _ in nil }
        #endif
    }

    /// `localizedStringWithFormat` が付けた数の区切りを外す。数の文は差し込む値が数 1 つだけ（検査で確かめている）なので、
    /// 同じ書き方で区切った数（"%lld" を同じ地域で書いたもの）を、区切りの無い数に置き換える。区切りが付かない数ならそのまま。
    static func ungrouped(_ formatted: String, count: Int) -> String {
        let grouped = String.localizedStringWithFormat("%lld", count)
        let plain = String(count)
        guard grouped != plain else { return formatted }
        return formatted.replacingOccurrences(of: grouped, with: plain)
    }

    /// 表の引き方を渡せる形（テスト用）。`lookUp` は鍵（文脈つき）を受け取り、無ければ nil を返す。
    public static func string(_ text: LocalizedText, lookUp: (String) -> String?) -> String {
        format(lookUp(text.lookupKey) ?? text.key, text.arguments)
    }

    /// `%@`・`%lld`（順に）、`%1$@`・`%1$lld`（番号で）、`%%` を差し込む。それ以外の `%` はそのまま残す。
    public static func format(_ format: String, _ arguments: [String]) -> String {
        var out = ""
        var next = 0
        let chars = Array(format)
        var i = 0
        func argument(_ index: Int) -> String {
            guard arguments.indices.contains(index) else {
                assertionFailure("訳の %@ の数が値の数と合わない: \(format)") // l10n-ignore（開発者向け）
                return ""
            }
            return arguments[index]
        }
        while i < chars.count {
            let c = chars[i]
            guard c == "%", i + 1 < chars.count else {
                out.append(c)
                i += 1
                continue
            }
            let d = chars[i + 1]
            if d == "%" {
                out.append("%")
                i += 2
            } else if d == "@" {
                out += argument(next)
                next += 1
                i += 2
            } else if chars.count >= i + 4, String(chars[(i + 1)...(i + 3)]) == "lld" {
                out += argument(next)
                next += 1
                i += 4
            } else if let number = d.wholeNumberValue, number > 0 {
                var j = i + 1
                var value = 0
                while j < chars.count, let digit = chars[j].wholeNumberValue {
                    value = value * 10 + digit
                    j += 1
                }
                if j + 1 < chars.count, chars[j] == "$", chars[j + 1] == "@" {
                    out += argument(value - 1)
                    i = j + 2
                } else if j + 3 < chars.count, chars[j] == "$", String(chars[(j + 1)...(j + 3)]) == "lld" {
                    out += argument(value - 1)
                    i = j + 4
                } else {
                    out.append(c)
                    i += 1
                }
            } else {
                out.append(c)
                i += 1
            }
        }
        return out
    }
}

/// TerrapinIPC の中の文（Finder のメニューなど）。表は `TerrapinIPC`（アプリと Finder 拡張の両方に入れる）。
func tr(_ text: LocalizedText) -> String {
    Localization.string(text, table: "TerrapinIPC")
}
