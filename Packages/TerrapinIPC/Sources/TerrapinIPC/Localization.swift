import Foundation

/// 画面に出す文の、訳を引くための鍵と差し込む値（Issue #27）。
///
/// `"「\(name)」を削除しました"` のように書くと、鍵は `「%@」を削除しました`、値は `[name]` になる。
/// 差し込む値は型によらず `%@`（文字列にしてから差し込む）。文の中の `%` は鍵では `%%` になる。
/// 鍵の作り方は `Scripts/check-localization.py` と同じで、表（.xcstrings）に全部の鍵があるかをそこで確かめる。
public struct LocalizedText: ExpressibleByStringInterpolation, Sendable, Equatable {
    /// 表を引く鍵（今の日本語の文。差し込む所は %@）。
    public let key: String
    /// 差し込む値（文字列にしたもの）。順番は鍵の %@ の順。
    public let arguments: [String]

    public init(key: String, arguments: [String] = []) {
        self.key = key
        self.arguments = arguments
    }

    public init(stringLiteral value: String) {
        self.init(key: Self.escape(value))
    }

    public init(stringInterpolation: StringInterpolation) {
        self.init(key: stringInterpolation.key, arguments: stringInterpolation.arguments)
    }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [String] = []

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
    public static func string(_ text: LocalizedText, table: String, bundle: Bundle = .main) -> String {
        string(text) { key in
            #if canImport(Darwin)
            return bundle.localizedString(forKey: key, value: nil, table: table)
            #else
            return key
            #endif
        }
    }

    /// 表の引き方を渡せる形（テスト用）。
    public static func string(_ text: LocalizedText, lookUp: (String) -> String) -> String {
        format(lookUp(text.key), text.arguments)
    }

    /// `%@`（順に）、`%1$@`（番号で）、`%%` を差し込む。それ以外の `%` はそのまま残す。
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
