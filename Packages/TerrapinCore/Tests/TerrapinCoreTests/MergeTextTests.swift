import XCTest
@testable import TerrapinCore

/// 3 者マージの結果の解析と組み立て（git を呼ばない部分）のテスト。
final class MergeTextTests: XCTestCase {
    // MARK: - 行

    func testSplitLinesKeepsTerminators() {
        XCTAssertEqual(MergeText.splitLines("a\nb\r\nc"), ["a\n", "b\r\n", "c"])
        XCTAssertEqual(MergeText.splitLines("a\n"), ["a\n"])
        XCTAssertEqual(MergeText.splitLines(""), [])
        XCTAssertEqual(MergeText.splitLines("\n\n"), ["\n", "\n"])
        XCTAssertEqual(MergeText.splitLines("日本\r\n語"), ["日本\r\n", "語"])
    }

    func testContentAndTerminator() {
        XCTAssertEqual(MergeText.content(of: "abc\r\n"), "abc")
        XCTAssertEqual(MergeText.content(of: "abc\n"), "abc")
        XCTAssertEqual(MergeText.content(of: "abc"), "abc")
        XCTAssertTrue(MergeText.hasTerminator("a\r\n"))
        XCTAssertFalse(MergeText.hasTerminator("a"))
    }

    func testDominantLineEnding() {
        XCTAssertEqual(MergeText.dominantLineEnding(["a\r\nb\r\nc\n"]), .crlf)
        XCTAssertEqual(MergeText.dominantLineEnding(["a\nb\n"]), .lf)
        XCTAssertEqual(MergeText.dominantLineEnding(["a"]), .lf)
    }

    func testMarkerSizeAvoidsContent() {
        XCTAssertEqual(MergeText.markerSize(for: ["plain\n"]), 7)
        XCTAssertEqual(MergeText.markerSize(for: ["<<<<<<< ours\n", "x"]), 8)
        XCTAssertEqual(MergeText.markerSize(for: ["a\n==========\n"]), 11)
        XCTAssertEqual(MergeText.markerSize(for: ["a\n  <<<<<<<<<<<<\n"]), 7)   // 行の先頭でなければ関係ない
    }

    // MARK: - 解析

    private func conflict(_ ours: [String], _ base: [String], _ theirs: [String], size: Int = 7, newline: String = "\n") -> String {
        let mark = { (character: String, label: String?) in
            String(repeating: character, count: size) + (label.map { " " + $0 } ?? "") + newline
        }
        return mark("<", "ours") + ours.joined() + mark("|", "base") + base.joined()
            + mark("=", nil) + theirs.joined() + mark(">", "theirs")
    }

    func testParseMultipleConflicts() throws {
        let output = "one\n" + conflict(["A\n"], ["a\n"], ["B\n"]) + "middle\n" + conflict(["C\n", "D\n"], [], ["E\n"]) + "end\n"
        let document = try MergeText.parse(output, markerSize: 7)
        XCTAssertEqual(document.segments, [
            .common(["one\n"]),
            .conflict(MergeConflictBlock(ours: ["A\n"], base: ["a\n"], theirs: ["B\n"])),
            .common(["middle\n"]),
            .conflict(MergeConflictBlock(ours: ["C\n", "D\n"], base: [], theirs: ["E\n"])),
            .common(["end\n"]),
        ])
        XCTAssertEqual(document.conflictCount, 2)
        XCTAssertEqual(document.initialChoices, [.unresolved, .unresolved])
    }

    func testParseConflictsAtStartAndEnd() throws {
        let output = conflict(["A\n"], ["a\n"], ["B\n"]) + "middle\n" + conflict(["C\n"], ["c\n"], ["D\n"])
        let document = try MergeText.parse(output, markerSize: 7)
        XCTAssertEqual(document.segments.count, 3)
        guard case .conflict = document.segments.first, case .conflict = document.segments.last else {
            return XCTFail("先頭と末尾が競合になっていない: \(document.segments)")
        }
    }

    func testParseWithoutBaseSection() throws {
        let output = "<<<<<<< ours\nA\n=======\nB\n>>>>>>> theirs\n"
        let document = try MergeText.parse(output, markerSize: 7)
        XCTAssertEqual(document.conflicts, [MergeConflictBlock(ours: ["A\n"], base: [], theirs: ["B\n"])])
    }

    func testParseCRLF() throws {
        let output = "a\r\n" + conflict(["b\r\n"], ["x\r\n"], ["c\r\n"], newline: "\r\n") + "z\r\n"
        let document = try MergeText.parse(output, markerSize: 7, lineEnding: .crlf)
        XCTAssertEqual(document.conflicts, [MergeConflictBlock(ours: ["b\r\n"], base: ["x\r\n"], theirs: ["c\r\n"])])
        XCTAssertEqual(try MergeText.compose(document, choices: [.theirs]), "a\r\nc\r\nz\r\n")
        XCTAssertEqual(try MergeText.compose(document, choices: [.oursThenTheirs]), "a\r\nb\r\nc\r\nz\r\n")
    }

    func testParseRestoresMissingTrailingNewline() throws {
        // git は改行で終わらない最後の行に改行を足してから印を書く。
        let output = "a\n" + conflict(["X\n"], ["b\n"], ["Y\n"])
        let trailing = MergeText.TrailingNewlines(ours: false, base: false, theirs: true)
        let document = try MergeText.parse(output, markerSize: 7, trailingNewlines: trailing)
        XCTAssertEqual(document.conflicts, [MergeConflictBlock(ours: ["X"], base: ["b"], theirs: ["Y\n"])])
        XCTAssertEqual(try MergeText.compose(document, choices: [.ours]), "a\nX")
        XCTAssertEqual(try MergeText.compose(document, choices: [.theirs]), "a\nY\n")
        // 改行の無い側を先にして続けるときは、改行を足してつなぐ。
        XCTAssertEqual(try MergeText.compose(document, choices: [.oursThenTheirs]), "a\nX\nY\n")
        XCTAssertEqual(try MergeText.compose(document, choices: [.theirsThenOurs]), "a\nY\nX")
    }

    func testTrailingNewlineIsNotTouchedWhenConflictIsNotLast() throws {
        let output = conflict(["X\n"], ["b\n"], ["Y\n"]) + "tail"
        let trailing = MergeText.TrailingNewlines(ours: false, base: false, theirs: false)
        let document = try MergeText.parse(output, markerSize: 7, trailingNewlines: trailing)
        XCTAssertEqual(try MergeText.compose(document, choices: [.ours]), "X\ntail")
    }

    func testParseMarkerLikeContentWithLongerMarkers() throws {
        let ours = ["<<<<<<< not a marker\n", "=======\n"]
        let theirs = [">>>>>>> also not\n", "|||||||\n"]
        let size = MergeText.markerSize(for: [ours.joined(), theirs.joined()])
        XCTAssertEqual(size, 8)
        let output = "=======\n" + conflict(ours, [], theirs, size: size) + "<<<<<<<\n"
        let document = try MergeText.parse(output, markerSize: size)
        XCTAssertEqual(document.segments, [
            .common(["=======\n"]),
            .conflict(MergeConflictBlock(ours: ours, base: [], theirs: theirs)),
            .common(["<<<<<<<\n"]),
        ])
    }

    func testParseRejectsBrokenMarkers() {
        XCTAssertThrowsError(try MergeText.parse("<<<<<<< ours\nA\n", markerSize: 7)) { error in
            guard case MergeDocumentError.malformedMergeOutput = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try MergeText.parse("a\n=======\n", markerSize: 7))
        XCTAssertThrowsError(try MergeText.parse("<<<<<<< ours\nA\n>>>>>>> theirs\n", markerSize: 7))
    }

    // MARK: - 組み立て

    func testComposeEachChoice() throws {
        let output = "head\n" + conflict(["o1\n", "o2\n"], ["b\n"], ["t1\n"]) + "tail\n"
        let document = try MergeText.parse(output, markerSize: 7)
        XCTAssertEqual(try MergeText.compose(document, choices: [.ours]), "head\no1\no2\ntail\n")
        XCTAssertEqual(try MergeText.compose(document, choices: [.theirs]), "head\nt1\ntail\n")
        XCTAssertEqual(try MergeText.compose(document, choices: [.oursThenTheirs]), "head\no1\no2\nt1\ntail\n")
        XCTAssertEqual(try MergeText.compose(document, choices: [.theirsThenOurs]), "head\nt1\no1\no2\ntail\n")
    }

    func testComposeUnresolvedKeepsMarkers() throws {
        let output = "head\n" + conflict(["o\n"], ["b\n"], ["t\n"], size: 9)
        let document = try MergeText.parse(output, markerSize: 9)
        let text = try MergeText.compose(document, choices: [.unresolved])
        XCTAssertEqual(text, output)
        // 組み立て直した印つきの文字列は、同じ長さの印で読み直せる。
        XCTAssertEqual(try MergeText.parse(text, markerSize: 9).conflicts, document.conflicts)
    }

    func testComposeRejectsWrongChoiceCount() throws {
        let document = try MergeText.parse(conflict(["o\n"], [], ["t\n"]), markerSize: 7)
        XCTAssertThrowsError(try MergeText.compose(document, choices: [])) { error in
            XCTAssertEqual(error as? MergeDocumentError, .choiceCountMismatch(expected: 1, actual: 0))
        }
    }

    func testUnresolvedCount() {
        XCTAssertEqual(MergeText.unresolvedCount([.ours, .unresolved, .theirs, .unresolved]), 2)
        XCTAssertEqual(MergeText.unresolvedCount([]), 0)
    }

    func testConflictMarkerLines() {
        let text = "a\n<<<<<<< ours\nb\n=======\nc\n>>>>>>> theirs\n==== short\n<<<<<<<<<<\n=======x\n"
        XCTAssertEqual(MergeText.conflictMarkerLines(in: text), [2, 4, 6, 8])
        XCTAssertEqual(MergeText.conflictMarkerLines(in: "plain\r\n|||||||\r\n"), [2])
        XCTAssertEqual(MergeText.conflictMarkerLines(in: "nothing here\n"), [])
    }
}
