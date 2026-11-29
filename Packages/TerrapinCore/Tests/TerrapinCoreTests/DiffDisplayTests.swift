import XCTest
@testable import TerrapinCore

final class DiffDisplayTests: XCTestCase {
    private func parseOne(_ text: String) throws -> FileDiff {
        try XCTUnwrap(DiffParser.parse(text).first)
    }

    private let sample = """
    diff --git a/Sources/Cart/CartView.swift b/Sources/Cart/CartView.swift
    index 1111111..2222222 100644
    --- a/Sources/Cart/CartView.swift
    +++ b/Sources/Cart/CartView.swift
    @@ -1,5 +1,6 @@ struct CartView: View {
         Image(systemName: "cart")
    -    Text("\\(store.items.count)")
    -    .padding(4)
    +    Text("\\(store.totalQuantity)")
    +    .padding(.horizontal, 10)
    +    .padding(.vertical, 6)
         .onTapGesture { store.open() }
     }

    """

    func testHunkTitle() throws {
        let file = try parseOne(sample)
        XCTAssertEqual(DiffDisplay.hunkTitle(file.hunks[0]), "@@ -1,5 +1,6 @@ struct CartView: View {")
        XCTAssertEqual(DiffDisplay.hunkTitle(DiffHunk(oldStart: 3, oldCount: 0, newStart: 4, newCount: 2, lines: [])), "@@ -3,0 +4,2 @@")
    }

    func testUnifiedRowsPairDeletedWithAdded() throws {
        let rows = DiffDisplay.unified(try parseOne(sample))
        XCTAssertEqual(rows.count, 9)   // 見出し 1 + 行 8
        guard case .hunk = rows[0] else { return XCTFail("先頭は見出し") }

        func line(_ index: Int) -> DiffDisplayLine? {
            if case .line(let line) = rows[index] { return line }
            return nil
        }
        // 文脈行は強調なし
        XCTAssertNil(line(1)?.highlight)
        // 1 組目: items.count → totalQuantity だけが強調される
        let deleted = try XCTUnwrap(line(2))
        let added = try XCTUnwrap(line(4))
        XCTAssertEqual(substring(deleted), "items.count")
        XCTAssertEqual(substring(added), "totalQuantity")
        // 2 組目: .padding(4) → .padding(.horizontal, 10)
        XCTAssertEqual(substring(try XCTUnwrap(line(3))), "4")
        XCTAssertEqual(substring(try XCTUnwrap(line(5))), ".horizontal, 10")
        // 相手のいない追加行は強調なし
        XCTAssertNil(line(6)?.highlight)
    }

    func testCompletelyDifferentLinesAreNotHighlighted() throws {
        let text = """
        diff --git a/a.txt b/a.txt
        --- a/a.txt
        +++ b/a.txt
        @@ -1 +1 @@
        -りんご
        +xyz

        """
        let rows = DiffDisplay.unified(try parseOne(text))
        for row in rows {
            if case .line(let line) = row { XCTAssertNil(line.highlight) }
        }
    }

    func testSideBySideRows() throws {
        let rows = DiffDisplay.sideBySide(try parseOne(sample))
        XCTAssertEqual(rows.count, 7)   // 見出し 1 + 文脈 1 + 対 3 + 文脈 2
        guard case .pair(let left, let right) = rows[2] else { return XCTFail("3 行目は対") }
        XCTAssertEqual(left.map(substring), "items.count")
        XCTAssertEqual(right.map(substring), "totalQuantity")
        guard case .pair(let lonelyLeft, let lonelyRight) = rows[4] else { return XCTFail("5 行目は対") }
        XCTAssertNil(lonelyLeft)
        XCTAssertEqual(lonelyRight?.line.text, "    .padding(.vertical, 6)")
        XCTAssertNil(lonelyRight?.highlight)
    }

    func testJapaneseHighlightUsesCharacterOffsets() throws {
        let text = """
        diff --git a/メモ.md b/メモ.md
        --- a/メモ.md
        +++ b/メモ.md
        @@ -1 +1 @@
        -件数を表示する👍
        +数量の合計を表示する👍

        """
        let rows = DiffDisplay.unified(try parseOne(text))
        guard case .line(let deleted) = rows[1], case .line(let added) = rows[2] else { return XCTFail("行が無い") }
        XCTAssertEqual(substring(deleted), "件数")
        XCTAssertEqual(substring(added), "数量の合計")
    }

    private func substring(_ line: DiffDisplayLine) -> String? {
        guard let range = line.highlight else { return nil }
        let characters = Array(line.line.text)
        return String(characters[range])
    }
}
