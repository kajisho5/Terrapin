import XCTest
@testable import TerrapinCore

/// 行内の変わった範囲（`InlineDiff`）と、Side by Side の並べ替え（`SideBySide`）のテスト。
final class DiffPresentationTests: XCTestCase {
    /// 範囲を実際の文字に戻す（期待値を読みやすくするため）。
    private func slice(_ text: String, _ range: Range<Int>) -> String {
        String(Array(text)[range])
    }

    // MARK: - 行内の変わった範囲

    func testInlineASCII() {
        let old = "    let title = \"Cart\""
        let new = "    let title = \"Wagon\""
        let change = InlineDiff.changedRanges(old: old, new: new)
        XCTAssertEqual(change, InlineChange(old: 17..<21, new: 17..<22))
        XCTAssertEqual(slice(old, change.old), "Cart")
        XCTAssertEqual(slice(new, change.new), "Wagon")
        XCTAssertFalse(change.isEmpty)
    }

    func testInlineJapanese() {
        let old = "合計は100円です"
        let new = "合計は2500円です"
        let change = InlineDiff.changedRanges(old: old, new: new)
        // 末尾の「00円です」は共通なので、変わったのは「1」と「25」だけ。
        XCTAssertEqual(change, InlineChange(old: 3..<4, new: 3..<5))
        XCTAssertEqual(slice(old, change.old), "1")
        XCTAssertEqual(slice(new, change.new), "25")
    }

    func testInlineEmoji() {
        // 肌の色つきの絵文字と、複数の絵文字をつないだ家族の絵文字。どちらも見た目は 1 文字。
        let old = "状態: 👍🏽 完了"
        let new = "状態: 👨‍👩‍👧 完了"
        let change = InlineDiff.changedRanges(old: old, new: new)
        XCTAssertEqual(change, InlineChange(old: 4..<5, new: 4..<5))
        XCTAssertEqual(slice(old, change.old), "👍🏽")
        XCTAssertEqual(slice(new, change.new), "👨‍👩‍👧")
    }

    func testInlineEmojiSharingLeadingScalarIsNotSplit() {
        // 「👍」と「👍🏽」は先頭の符号位置が同じだが、別の文字として丸ごと変わった範囲に入る。
        let change = InlineDiff.changedRanges(old: "評価 👍 です", new: "評価 👍🏽 です")
        XCTAssertEqual(change, InlineChange(old: 3..<4, new: 3..<4))
    }

    func testInlineCombiningCharacterIsNotSplit() {
        // 「か」+ 濁点（結合文字）は 1 文字。「か」と途中まで同じ、とは扱わない。
        let change = InlineDiff.changedRanges(old: "か\u{3099}ら", new: "から")
        XCTAssertEqual(change, InlineChange(old: 0..<1, new: 0..<1))
    }

    func testInlineIdentical() {
        let change = InlineDiff.changedRanges(old: "同じ行 same", new: "同じ行 same")
        XCTAssertEqual(change, InlineChange(old: 8..<8, new: 8..<8))
        XCTAssertTrue(change.isEmpty)
    }

    func testInlineCompletelyDifferent() {
        let change = InlineDiff.changedRanges(old: "abc", new: "あいうえ")
        XCTAssertEqual(change, InlineChange(old: 0..<3, new: 0..<4))
    }

    func testInlineInsertionAndDeletionOnly() {
        XCTAssertEqual(InlineDiff.changedRanges(old: "ab", new: "aXYb"), InlineChange(old: 1..<1, new: 1..<3))
        XCTAssertEqual(InlineDiff.changedRanges(old: "aXYb", new: "ab"), InlineChange(old: 1..<3, new: 1..<1))
    }

    func testInlinePrefixAndSuffixDoNotOverlap() {
        // 短い側の文字を先頭と末尾で二重に数えないこと。
        XCTAssertEqual(InlineDiff.changedRanges(old: "aa", new: "a"), InlineChange(old: 1..<2, new: 1..<1))
        XCTAssertEqual(InlineDiff.changedRanges(old: "abab", new: "ab"), InlineChange(old: 2..<4, new: 2..<2))
    }

    func testInlineEmptyStrings() {
        XCTAssertEqual(InlineDiff.changedRanges(old: "", new: "abc"), InlineChange(old: 0..<0, new: 0..<3))
        XCTAssertEqual(InlineDiff.changedRanges(old: "abc", new: ""), InlineChange(old: 0..<3, new: 0..<0))
        XCTAssertTrue(InlineDiff.changedRanges(old: "", new: "").isEmpty)
    }

    // MARK: - Side by Side

    private func context(_ number: Int, _ text: String) -> DiffLine {
        DiffLine(kind: .context, oldNumber: number, newNumber: number, text: text)
    }

    private func deleted(_ number: Int, _ text: String) -> DiffLine {
        DiffLine(kind: .deleted, oldNumber: number, newNumber: nil, text: text)
    }

    private func added(_ number: Int, _ text: String) -> DiffLine {
        DiffLine(kind: .added, oldNumber: nil, newNumber: number, text: text)
    }

    private func hunk(_ lines: [DiffLine]) -> DiffHunk {
        DiffHunk(oldStart: 1, oldCount: 0, newStart: 1, newCount: 0, lines: lines)
    }

    func testSideBySidePairsDeletedWithAdded() {
        let rows = SideBySide.rows(for: hunk([
            context(1, "a"),
            deleted(2, "b"), deleted(3, "c"),
            added(2, "B"), added(3, "C"),
            context(4, "d"),
        ]))
        XCTAssertEqual(rows, [
            SideBySideRow(left: context(1, "a"), right: context(1, "a")),
            SideBySideRow(left: deleted(2, "b"), right: added(2, "B")),
            SideBySideRow(left: deleted(3, "c"), right: added(3, "C")),
            SideBySideRow(left: context(4, "d"), right: context(4, "d")),
        ])
    }

    func testSideBySideFillsShorterSideWithEmpty() {
        let moreDeleted = SideBySide.rows(for: hunk([deleted(1, "a"), deleted(2, "b"), deleted(3, "c"), added(1, "A")]))
        XCTAssertEqual(moreDeleted, [
            SideBySideRow(left: deleted(1, "a"), right: added(1, "A")),
            SideBySideRow(left: deleted(2, "b"), right: nil),
            SideBySideRow(left: deleted(3, "c"), right: nil),
        ])
        let moreAdded = SideBySide.rows(for: hunk([deleted(1, "a"), added(1, "A"), added(2, "B"), added(3, "C")]))
        XCTAssertEqual(moreAdded, [
            SideBySideRow(left: deleted(1, "a"), right: added(1, "A")),
            SideBySideRow(left: nil, right: added(2, "B")),
            SideBySideRow(left: nil, right: added(3, "C")),
        ])
    }

    func testSideBySideOnlyAddedOrOnlyDeleted() {
        XCTAssertEqual(SideBySide.rows(for: hunk([added(1, "A"), added(2, "B")])), [
            SideBySideRow(left: nil, right: added(1, "A")),
            SideBySideRow(left: nil, right: added(2, "B")),
        ])
        XCTAssertEqual(SideBySide.rows(for: hunk([deleted(1, "a"), deleted(2, "b")])), [
            SideBySideRow(left: deleted(1, "a"), right: nil),
            SideBySideRow(left: deleted(2, "b"), right: nil),
        ])
        XCTAssertEqual(SideBySide.rows(for: hunk([])), [])
    }

    func testSideBySideSeparateChangeBlocks() {
        // 文脈行をはさんだ変更は別々に対にする。追加のあとに来た削除は、前の追加とは並べない。
        let rows = SideBySide.rows(for: hunk([
            deleted(1, "a"),
            context(2, "b"),
            added(3, "C"),
            deleted(3, "d"), deleted(4, "e"),
            added(4, "D"),
        ]))
        XCTAssertEqual(rows, [
            SideBySideRow(left: deleted(1, "a"), right: nil),
            SideBySideRow(left: context(2, "b"), right: context(2, "b")),
            SideBySideRow(left: nil, right: added(3, "C")),
            SideBySideRow(left: deleted(3, "d"), right: added(4, "D")),
            SideBySideRow(left: deleted(4, "e"), right: nil),
        ])
    }

    func testSideBySideFromParsedDiff() throws {
        let text = """
            diff --git a/Sources/Cart/CartView.swift b/Sources/Cart/CartView.swift
            --- a/Sources/Cart/CartView.swift
            +++ b/Sources/Cart/CartView.swift
            @@ -1,3 +1,4 @@
             struct CartView {
            -    let title = "Cart"
            +    let title = "カート"
            +    let badge = 0
             }

            """
        let parsed = try DiffParser.parse(text)[0].hunks[0]
        let rows = SideBySide.rows(for: parsed)
        XCTAssertEqual(rows.map { $0.left?.oldNumber }, [1, 2, nil, 3])
        XCTAssertEqual(rows.map { $0.right?.newNumber }, [1, 2, 3, 4])
        XCTAssertEqual(rows[1].left?.text, "    let title = \"Cart\"")
        XCTAssertEqual(rows[1].right?.text, "    let title = \"カート\"")
        XCTAssertNil(rows[2].left)
    }
}
