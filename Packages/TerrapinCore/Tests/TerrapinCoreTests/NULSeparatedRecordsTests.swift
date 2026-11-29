import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 以前の書き方（1 バイトずつ Swift で調べる）。突き合わせと計測（`PerformanceMeasurementTests`）の比較に使う。
enum LegacyTrackedParsing {
    /// 以前の `StatusService.parseTrackedFiles` そのまま。
    static func parseTrackedFiles(_ data: Data) -> [String] {
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> [String] in
            let bytes = buffer.bindMemory(to: UInt8.self)
            var files: [String] = []
            var start = 0
            var isASCII = true
            for index in 0...bytes.count {
                let byte: UInt8 = index < bytes.count ? bytes[index] : 0
                if byte != 0 {
                    if byte >= 0x80 { isASCII = false }
                    continue
                }
                if index > start {
                    let text = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<index]), as: UTF8.self)
                    files.append(isASCII ? text : text.precomposedStringWithCanonicalMapping)
                }
                start = index + 1
                isASCII = true
            }
            return files
        }
    }

    /// 以前の書き方の「区切りを探すだけ」の部分（文字列は作らない）。空でない要素の数と、ASCII でない要素の数を返す。
    static func scanOnly(_ data: Data) -> (records: Int, nonASCII: Int) {
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> (Int, Int) in
            let bytes = buffer.bindMemory(to: UInt8.self)
            var records = 0
            var nonASCII = 0
            var start = 0
            var isASCII = true
            for index in 0...bytes.count {
                let byte: UInt8 = index < bytes.count ? bytes[index] : 0
                if byte != 0 {
                    if byte >= 0x80 { isASCII = false }
                    continue
                }
                if index > start {
                    records += 1
                    if !isASCII { nonASCII += 1 }
                }
                start = index + 1
                isASCII = true
            }
            return (records, nonASCII)
        }
    }
}

final class NULSeparatedRecordsTests: XCTestCase {
    /// 全件を Foundation で正規化する、いちばん素直な書き方。
    private func reference(_ data: Data) -> [String] {
        data.split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self).precomposedStringWithCanonicalMapping }
    }

    /// Swift の文字列の比較は正準等価なので、正規化の違いも見逃さないようバイトの並びで比べる。
    private func utf8(_ strings: [String]) -> [[UInt8]] {
        strings.map { Array($0.utf8) }
    }

    private func records(_ data: Data) -> [(bytes: [UInt8], isASCII: Bool)] {
        var result: [(bytes: [UInt8], isASCII: Bool)] = []
        NULSeparatedRecords.forEach(in: data) { bytes, isASCII in result.append((Array(bytes), isASCII)) }
        return result
    }

    func testRecordsMatchByteSplitAndASCIIFlag() {
        var state: UInt64 = 0x5EED_0042
        func next() -> UInt64 {
            // SplitMix64（種を固定して毎回同じケースを作る）
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        // NUL が多めに出るよう、0 と ASCII と上位バイトを混ぜる。
        for number in 0..<2_000 {
            let length = Int(next() % 80)
            var bytes: [UInt8] = []
            for _ in 0..<length {
                let pick = next() % 10
                switch pick {
                case 0, 1: bytes.append(0)
                case 2: bytes.append(UInt8(0x80 + next() % 0x80))
                default: bytes.append(UInt8(1 + next() % 0x7F))
                }
            }
            let data = Data(bytes)
            let expected = data.split(separator: 0, omittingEmptySubsequences: true).map { piece in
                (bytes: Array(piece), isASCII: piece.allSatisfy { $0 < 0x80 })
            }
            let actual = records(data)
            XCTAssertEqual(actual.map(\.bytes), expected.map(\.bytes), "ケース \(number)")
            XCTAssertEqual(actual.map(\.isASCII), expected.map(\.isASCII), "ケース \(number)")
            XCTAssertEqual(utf8(StatusService.parseTrackedFiles(data)), utf8(reference(data)), "ケース \(number)")
            XCTAssertEqual(
                utf8(StatusService.parseTrackedFiles(data)), utf8(LegacyTrackedParsing.parseTrackedFiles(data)), "ケース \(number)")
        }
    }

    func testEdgeCases() {
        let cases: [[UInt8]] = [
            [],
            [0],
            [0, 0, 0],
            [0x80],
            [0xFF, 0],
            [0, 0xC3, 0xA9],                                  // 末尾に区切りなし、非 ASCII で終わる
            Array("x".utf8),
            Array(String(repeating: "abcdefgh/", count: 200).utf8),   // 長い ASCII（16 バイトを超える）
            Array("plain/ascii.txt".utf8) + [0] + Array("e\u{301}cole/notes.txt".utf8) + [0],
            Array("サンプル/か\u{3099}.txt".utf8) + [0, 0] + Array("a".utf8),
            [0x61, 0x80, 0x62, 0, 0x7F, 0x01, 0],             // 0x7F と 0x01 は ASCII
            Array(0...255).map(UInt8.init),                   // すべてのバイト値（先頭が NUL）
        ]
        for (number, bytes) in cases.enumerated() {
            let data = Data(bytes)
            XCTAssertEqual(utf8(StatusService.parseTrackedFiles(data)), utf8(reference(data)), "ケース \(number)")
            XCTAssertEqual(
                utf8(StatusService.parseTrackedFiles(data)), utf8(LegacyTrackedParsing.parseTrackedFiles(data)), "ケース \(number)")
        }
    }

    func testDataSliceWithOffset() {
        // Data の一部分（先頭も末尾もずれたもの）。末尾の区切りがない場合は写しで読む。
        let whole = Data([0x7A, 0]) + Data("a/b.txt".utf8) + Data([0]) + Data("か\u{3099}".utf8) + Data([0, 0x41])
        XCTAssertEqual(StatusService.parseTrackedFiles(whole.dropFirst(2)), ["a/b.txt", "が", "A"])
        XCTAssertEqual(StatusService.parseTrackedFiles(whole.dropFirst(2).dropLast(1)), ["a/b.txt", "が"])
        XCTAssertEqual(StatusService.parseTrackedFiles(whole.dropFirst(2).dropLast(2)), ["a/b.txt", "が"])
    }

    func testStatusParserNormalizesOnlyNonASCIIPaths() throws {
        let records = [
            "# branch.head feature/sample",
            "1 .M N... 100644 100644 100644 aaaa bbbb plain/notes.txt",
            "1 .M N... 100644 100644 100644 aaaa bbbb 資料/か\u{3099}き\u{3099}.txt",
            "2 R. N... 100644 100644 100644 aaaa aaaa R100 新しい/ハ\u{309A}ン.txt",
            "古い/ハ\u{309A}ン.txt",
            "2 R. N... 100644 100644 100644 aaaa aaaa R100 renamed.txt",
            "元/か\u{3099}.txt",
            "u UU N... 100644 100644 100644 100644 aaaa bbbb cccc e\u{301}cole.txt",
            "? 作業 フォルダ/",
            "! build/",
        ]
        var data = Data()
        for record in records {
            data.append(contentsOf: Array(record.utf8))
            data.append(contentsOf: [0, 0])   // 空の要素が混じっても読み飛ばす
        }
        let report = try StatusParser.parse(data)
        XCTAssertEqual(report.branch, "feature/sample")
        XCTAssertEqual(report.entries.map(\.path), [
            "plain/notes.txt", "資料/がぎ.txt", "新しい/パン.txt", "renamed.txt", "\u{E9}cole.txt", "作業 フォルダ", "build",
        ])
        XCTAssertEqual(report.entries.map(\.originalPath), [nil, nil, "古い/パン.txt", "元/が.txt", nil, nil, nil])
        XCTAssertEqual(report.entries.map(\.state), [.modified, .modified, .modified, .modified, .conflict, .untracked, .ignored])
        // 正規化した結果は、Swift の比較（正準等価）だけでなくバイトの並びとしても合成済みになっている。
        XCTAssertEqual(Array(report.entries[1].path.utf8), Array("資料/がぎ.txt".precomposedStringWithCanonicalMapping.utf8))
        XCTAssertEqual(Array(report.entries[4].path.utf8), [0xC3, 0xA9] + Array("cole.txt".utf8))
    }
}
