import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// git の `-z` 出力（NUL 区切り）を、1 件ずつのバイト列に切り分ける。
///
/// 1 バイトずつ Swift で回すと、最適化なしのビルド（`swift test` の既定）や環境によっては大きな出力で遅くなるので、
/// 区切りと「ASCII だけか」の判定を C ライブラリの `strcspn` / `strlen` に任せる（どちらも NUL で止まる）。
/// 結果は 1 バイトずつ調べた場合と同じ。
enum NULSeparatedRecords {
    /// 0x80〜0xFF の 128 バイトと終端の NUL。`strcspn` に渡し、ASCII 以外のバイトが最初に現れる位置を求める。
    private static let nonASCIIBytes: [CChar] = (0x80...0xFF).map { CChar(truncatingIfNeeded: $0) } + [0]

    /// 空でない要素ごとに `body` を呼ぶ。連続した区切り・先頭や末尾の区切りによる空の要素は飛ばす。
    /// 末尾に区切りが無くても、最後の要素を読む。
    /// - Parameter body: 要素のバイト列（区切りを含まない）と、そのバイトがすべて ASCII（0x80 未満）か。
    static func forEach(
        in data: Data, _ body: (_ bytes: UnsafeBufferPointer<UInt8>, _ isASCII: Bool) throws -> Void
    ) rethrows {
        guard let last = data.last else { return }
        if last == 0 {
            try data.withUnsafeBytes { try scan($0, body) }
        } else {
            // `strcspn` などが範囲の外を読まないよう、末尾に NUL を足した写しで読む（git の -z 出力では起きない）。
            var copy = [UInt8](data)
            copy.append(0)
            try copy.withUnsafeBytes { try scan($0, body) }
        }
    }

    /// - Precondition: `buffer` の最後のバイトは NUL。
    private static func scan(
        _ buffer: UnsafeRawBufferPointer, _ body: (_ bytes: UnsafeBufferPointer<UInt8>, _ isASCII: Bool) throws -> Void
    ) rethrows {
        guard let base = buffer.baseAddress else { return }
        let end = buffer.count
        try nonASCIIBytes.withUnsafeBufferPointer { reject in
            // 中身は終端の NUL を含む定数なので、先頭は必ずある。
            let rejectStart = reject.baseAddress!
            var offset = 0
            while offset < end {
                let start = base + offset
                let text = start.assumingMemoryBound(to: CChar.self)
                // ASCII だけの先頭部分の長さ。そこが NUL なら要素全体が ASCII。
                let asciiPrefix = strcspn(text, rejectStart)
                let length: Int
                let isASCII: Bool
                if start.load(fromByteOffset: asciiPrefix, as: UInt8.self) == 0 {
                    length = asciiPrefix
                    isASCII = true
                } else {
                    // ASCII 以外のバイト（NUL ではない）の次から、区切りの NUL までを数える。
                    length = asciiPrefix + 1 + strlen(text + asciiPrefix + 1)
                    isASCII = false
                }
                if length > 0 {
                    try body(UnsafeBufferPointer(start: start.assumingMemoryBound(to: UInt8.self), count: length), isASCII)
                }
                offset += length + 1
            }
        }
    }

    /// バイト列を文字列にする（UTF-8 として不正なところは置換文字になる。`String(decoding:as:)` と同じ）。
    static func string(_ bytes: UnsafeBufferPointer<UInt8>) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    /// パスを正規化（NFC）する。ASCII だけのものは正規化しても変わらないので、Foundation を通さない。
    static func normalizedPath(_ text: String, isASCII: Bool) -> String {
        isASCII ? text : text.precomposedStringWithCanonicalMapping
    }
}
