import XCTest
@testable import TerrapinCore

/// 固定の文字列で `DiffParser` を確かめるテスト。名前はすべて架空。
final class DiffParserTests: XCTestCase {
    private func line(_ kind: DiffLine.Kind, _ old: Int?, _ new: Int?, _ text: String, noNewline: Bool = false) -> DiffLine {
        DiffLine(kind: kind, oldNumber: old, newNumber: new, text: text, noNewlineAtEnd: noNewline)
    }

    func testEmptyInput() throws {
        XCTAssertEqual(try DiffParser.parse(""), [])
        XCTAssertEqual(try DiffParser.parse(Data()), [])
    }

    func testMultipleFilesAndHunksWithLineNumbers() throws {
        let text = """
            diff --git a/README.md b/README.md
            index 3333333..4444444 100644
            --- a/README.md
            +++ b/README.md
            @@ -1 +1 @@
            -sample-shop
            +# sample-shop
            diff --git a/Sources/Cart/CartView.swift b/Sources/Cart/CartView.swift
            index 1111111..2222222 100644
            --- a/Sources/Cart/CartView.swift
            +++ b/Sources/Cart/CartView.swift
            @@ -1,4 +1,5 @@ import SwiftUI
             struct CartView {
            -    let title = "Cart"
            +    let title = "カート"
            +    let badge = 0
                 var items: [String]
             }
            @@ -20,3 +21,2 @@ func total() -> Int {
                 let sum = 0
            -    print(sum)
                 return sum

            """
        let files = try DiffParser.parse(text)
        XCTAssertEqual(files.count, 2)

        XCTAssertEqual(files[0], FileDiff(oldPath: "README.md", newPath: "README.md", kind: .modified, hunks: [
            DiffHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 1, heading: "", lines: [
                line(.deleted, 1, nil, "sample-shop"),
                line(.added, nil, 1, "# sample-shop"),
            ]),
        ]))

        XCTAssertEqual(files[1].oldPath, "Sources/Cart/CartView.swift")
        XCTAssertEqual(files[1].newPath, "Sources/Cart/CartView.swift")
        XCTAssertEqual(files[1].path, "Sources/Cart/CartView.swift")
        XCTAssertEqual(files[1].kind, .modified)
        XCTAssertEqual(files[1].hunks, [
            DiffHunk(oldStart: 1, oldCount: 4, newStart: 1, newCount: 5, heading: "import SwiftUI", lines: [
                line(.context, 1, 1, "struct CartView {"),
                line(.deleted, 2, nil, "    let title = \"Cart\""),
                line(.added, nil, 2, "    let title = \"カート\""),
                line(.added, nil, 3, "    let badge = 0"),
                line(.context, 3, 4, "    var items: [String]"),
                line(.context, 4, 5, "}"),
            ]),
            DiffHunk(oldStart: 20, oldCount: 3, newStart: 21, newCount: 2, heading: "func total() -> Int {", lines: [
                line(.context, 20, 21, "    let sum = 0"),
                line(.deleted, 21, nil, "    print(sum)"),
                line(.context, 22, 22, "    return sum"),
            ]),
        ])
    }

    func testAddedFile() throws {
        let text = """
            diff --git a/Sources/Cart/BadgeLabel.swift b/Sources/Cart/BadgeLabel.swift
            new file mode 100644
            index 0000000..1111111
            --- /dev/null
            +++ b/Sources/Cart/BadgeLabel.swift
            @@ -0,0 +1,2 @@
            +struct BadgeLabel {}
            +// 新規

            """
        XCTAssertEqual(try DiffParser.parse(text), [
            FileDiff(oldPath: nil, newPath: "Sources/Cart/BadgeLabel.swift", kind: .added, hunks: [
                DiffHunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: 2, lines: [
                    line(.added, nil, 1, "struct BadgeLabel {}"),
                    line(.added, nil, 2, "// 新規"),
                ]),
            ], newMode: "100644"),
        ])
    }

    func testDeletedFile() throws {
        let text = """
            diff --git a/Sources/Legacy/OldCart.swift b/Sources/Legacy/OldCart.swift
            deleted file mode 100644
            index 1111111..0000000
            --- a/Sources/Legacy/OldCart.swift
            +++ /dev/null
            @@ -1,2 +0,0 @@
            -struct OldCart {}
            -// 廃止

            """
        let files = try DiffParser.parse(text)
        XCTAssertEqual(files, [
            FileDiff(oldPath: "Sources/Legacy/OldCart.swift", newPath: nil, kind: .deleted, hunks: [
                DiffHunk(oldStart: 1, oldCount: 2, newStart: 0, newCount: 0, lines: [
                    line(.deleted, 1, nil, "struct OldCart {}"),
                    line(.deleted, 2, nil, "// 廃止"),
                ]),
            ], oldMode: "100644"),
        ])
        XCTAssertEqual(files[0].path, "Sources/Legacy/OldCart.swift")
    }

    func testEmptyAddedFileHasNoHunks() throws {
        let text = """
            diff --git a/空 ファイル.txt b/空 ファイル.txt
            new file mode 100644
            index 0000000..e69de29

            """
        XCTAssertEqual(try DiffParser.parse(text), [FileDiff(oldPath: nil, newPath: "空 ファイル.txt", kind: .added, newMode: "100644")])
    }

    func testRenameWithChanges() throws {
        // 空白を含むパスでは `---` / `+++` の行末にタブが付く。
        let text = """
            diff --git a/docs/old name.md b/docs/new name.md
            similarity index 80%
            rename from docs/old name.md
            rename to docs/new name.md
            index 5555555..6666666 100644
            --- a/docs/old name.md\t
            +++ b/docs/new name.md\t
            @@ -1,2 +1,2 @@
             見出し
            -旧い本文
            +新しい本文

            """
        XCTAssertEqual(try DiffParser.parse(text), [
            FileDiff(oldPath: "docs/old name.md", newPath: "docs/new name.md", kind: .renamed, hunks: [
                DiffHunk(oldStart: 1, oldCount: 2, newStart: 1, newCount: 2, lines: [
                    line(.context, 1, 1, "見出し"),
                    line(.deleted, 2, nil, "旧い本文"),
                    line(.added, nil, 2, "新しい本文"),
                ]),
            ]),
        ])
    }

    func testPureRenameUsesRenameLinesNotHeader() throws {
        // `diff --git` 行は ` b/` を含むパスだと正しく分けられない。`rename from` / `rename to` を使うこと。
        let text = """
            diff --git a/メモ b/下書き.md b/メモ b/清書.md
            similarity index 100%
            rename from メモ b/下書き.md
            rename to メモ b/清書.md
            diff --git a/other.txt b/other.txt
            index 1111111..2222222 100644
            --- a/other.txt
            +++ b/other.txt
            @@ -1 +1 @@
            -v1
            +v2

            """
        let files = try DiffParser.parse(text)
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(files[0], FileDiff(oldPath: "メモ b/下書き.md", newPath: "メモ b/清書.md", kind: .renamed))
        XCTAssertEqual(files[1].path, "other.txt")
    }

    func testBinaryFiles() throws {
        let text = """
            diff --git a/Assets/logo.png b/Assets/logo.png
            index 7777777..8888888 100644
            Binary files a/Assets/logo.png and b/Assets/logo.png differ
            diff --git a/画像/アイコン 1.png b/画像/アイコン 1.png
            new file mode 100644
            index 0000000..9999999
            Binary files /dev/null and b/画像/アイコン 1.png differ
            diff --git a/Assets/old banner.png b/Assets/old banner.png
            deleted file mode 100644
            index 9999999..0000000
            Binary files a/Assets/old banner.png and /dev/null differ

            """
        XCTAssertEqual(try DiffParser.parse(text), [
            FileDiff(oldPath: "Assets/logo.png", newPath: "Assets/logo.png", kind: .binary),
            FileDiff(oldPath: nil, newPath: "画像/アイコン 1.png", kind: .binary, newMode: "100644"),
            FileDiff(oldPath: "Assets/old banner.png", newPath: nil, kind: .binary, oldMode: "100644"),
        ])
    }

    func testNoNewlineAtEndOnBothSides() throws {
        let text = """
            diff --git a/notes.txt b/notes.txt
            index 1111111..2222222 100644
            --- a/notes.txt
            +++ b/notes.txt
            @@ -1,2 +1,2 @@
             one
            -two
            \\ No newline at end of file
            +two!
            \\ No newline at end of file

            """
        XCTAssertEqual(try DiffParser.parse(text)[0].hunks, [
            DiffHunk(oldStart: 1, oldCount: 2, newStart: 1, newCount: 2, lines: [
                line(.context, 1, 1, "one"),
                line(.deleted, 2, nil, "two", noNewline: true),
                line(.added, nil, 2, "two!", noNewline: true),
            ]),
        ])
    }

    func testNoNewlineAtEndOnOldSideOnly() throws {
        // 末尾に改行を足しただけの変更。次のファイルが続いても行を取り違えない。
        let text = """
            diff --git a/notes.txt b/notes.txt
            index 1111111..2222222 100644
            --- a/notes.txt
            +++ b/notes.txt
            @@ -1 +1 @@
            -最後の行
            \\ No newline at end of file
            +最後の行
            diff --git a/z.txt b/z.txt
            index 1111111..2222222 100644
            --- a/z.txt
            +++ b/z.txt
            @@ -1 +1 @@
            -v1
            +v2
            \\ No newline at end of file

            """
        let files = try DiffParser.parse(text)
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(files[0].hunks[0].lines, [
            line(.deleted, 1, nil, "最後の行", noNewline: true),
            line(.added, nil, 1, "最後の行"),
        ])
        XCTAssertEqual(files[1].hunks[0].lines, [
            line(.deleted, 1, nil, "v1"),
            line(.added, nil, 1, "v2", noNewline: true),
        ])
    }

    func testPathWithSpacesAndJapanese() throws {
        let text = """
            diff --git a/ドキュメント/設計 メモ.md b/ドキュメント/設計 メモ.md
            index 1111111..2222222 100644
            --- a/ドキュメント/設計 メモ.md\t
            +++ b/ドキュメント/設計 メモ.md\t
            @@ -1 +1 @@
            -v1
            +v2

            """
        let files = try DiffParser.parse(text)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files[0].oldPath, "ドキュメント/設計 メモ.md")
        XCTAssertEqual(files[0].newPath, "ドキュメント/設計 メモ.md")
        XCTAssertEqual(files[0].kind, .modified)
    }

    func testModeOnlyChangeTakesPathFromHeader() throws {
        // `---` / `+++` も `rename` 行もないので、`diff --git` 行を半分に分けて読む。
        let text = """
            diff --git a/Scripts/build all.sh b/Scripts/build all.sh
            old mode 100644
            new mode 100755

            """
        XCTAssertEqual(try DiffParser.parse(text), [
            FileDiff(
                oldPath: "Scripts/build all.sh", newPath: "Scripts/build all.sh", kind: .modified, oldMode: "100644",
                newMode: "100755"
            ),
        ])
    }

    func testPathIsNormalizedToComposedForm() throws {
        // 「が」を「か」+ 濁点（結合文字）で書いたパス。`StatusParser` と同じく合成済みの形にそろえる。
        let text = "diff --git a/か\u{3099}いよう.md b/か\u{3099}いよう.md\nold mode 100644\nnew mode 100755\n"
        let files = try DiffParser.parse(text)
        XCTAssertEqual(files[0].newPath, "がいよう.md")
        XCTAssertEqual(files[0].newPath?.unicodeScalars.count, 7)
    }

    func testQuotedPaths() throws {
        // タブや `"` を含むパスは `core.quotepath=false` でも引用される。8 進数の表記も読める。
        let text = """
            diff --git "a/tab\\there.txt" "b/tab\\there.txt"
            index 1111111..2222222 100644
            --- "a/tab\\there.txt"
            +++ "b/tab\\there.txt"
            @@ -1 +1 @@
            -v1
            +v2
            diff --git "a/\\343\\201\\202 \\"x\\".txt" "b/\\343\\201\\202 \\"x\\".txt"
            old mode 100644
            new mode 100755
            diff --git a/plain.txt "b/back\\\\slash.txt"
            similarity index 100%
            rename from plain.txt
            rename to "back\\\\slash.txt"

            """
        let files = try DiffParser.parse(text)
        XCTAssertEqual(files.map(\.oldPath), ["tab\there.txt", "あ \"x\".txt", "plain.txt"])
        XCTAssertEqual(files.map(\.newPath), ["tab\there.txt", "あ \"x\".txt", "back\\slash.txt"])
        XCTAssertEqual(files.map(\.kind), [.modified, .modified, .renamed])
    }

    func testContentThatLooksLikeHeaders() throws {
        // 本文が `-- ` や `++ ` で始まると、差分の行は `--- ` / `+++ ` になる。行数で区切るので見出しと取り違えない。
        let text = """
            diff --git a/query.sql b/query.sql
            index 1111111..2222222 100644
            --- a/query.sql
            +++ b/query.sql
            @@ -1,3 +1,3 @@
            --- a/旧いコメント
            +++ b/新しいコメント
             SELECT 1;
            -diff --git a/x b/x
            +@@ -1 +1 @@

            """
        let files = try DiffParser.parse(text)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files[0].path, "query.sql")
        XCTAssertEqual(files[0].hunks.count, 1)
        XCTAssertEqual(files[0].hunks[0].lines, [
            line(.deleted, 1, nil, "-- a/旧いコメント"),
            line(.added, nil, 1, "++ b/新しいコメント"),
            line(.context, 2, 2, "SELECT 1;"),
            line(.deleted, 3, nil, "diff --git a/x b/x"),
            line(.added, nil, 3, "@@ -1 +1 @@"),
        ])
    }

    func testCarriageReturnAndCombiningCharacterAtLineStart() throws {
        // CRLF のファイルは `\r` が本文に残る。結合文字（濁点）で始まる行でも先頭の `+` を正しく外す。
        let text = "diff --git a/win.txt b/win.txt\n--- a/win.txt\n+++ b/win.txt\n@@ -1,2 +1,2 @@\n one\r\n-two\r\n+\u{3099}two\r\n"
        let lines = try DiffParser.parse(text)[0].hunks[0].lines
        XCTAssertEqual(lines.map(\.kind), [.context, .deleted, .added])
        XCTAssertEqual(lines.map(\.text), ["one\r", "two\r", "\u{3099}two\r"])
        XCTAssertEqual(Array(lines[2].text.unicodeScalars).first, "\u{3099}")
    }

    func testEmptyContextLineWithoutLeadingSpace() throws {
        let text = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1,3 +1,3 @@\n one\n\n-three\n+3\n"
        XCTAssertEqual(try DiffParser.parse(text)[0].hunks[0].lines, [
            line(.context, 1, 1, "one"),
            line(.context, 2, 2, ""),
            line(.deleted, 3, nil, "three"),
            line(.added, nil, 3, "3"),
        ])
    }

    func testSkipsCommitHeaderBeforeFirstFile() throws {
        let text = """
            commit 1111111111111111111111111111111111111111
            Author: Test User <test@example.invalid>
            Date:   Thu Jan 1 00:00:00 2026 +0000

                バッジを追加

            diff --git a/README.md b/README.md
            index 3333333..4444444 100644
            --- a/README.md
            +++ b/README.md
            @@ -3,0 +4 @@ 見出し
            +追記

            """
        XCTAssertEqual(try DiffParser.parse(text), [
            FileDiff(oldPath: "README.md", newPath: "README.md", kind: .modified, hunks: [
                DiffHunk(oldStart: 3, oldCount: 0, newStart: 4, newCount: 1, heading: "見出し", lines: [
                    line(.added, nil, 4, "追記"),
                ]),
            ]),
        ])
    }

    func testMalformedHunkHeaderThrows() {
        let text = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -x,1 +1 @@\n-a\n+b\n"
        XCTAssertThrowsError(try DiffParser.parse(text)) { error in
            XCTAssertEqual(error as? DiffParseError, DiffParseError(line: "@@ -x,1 +1 @@"))
        }
    }

    func testTruncatedHunkThrows() {
        let text = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1,3 +1,3 @@\n one\n-two"
        XCTAssertThrowsError(try DiffParser.parse(text)) { error in
            XCTAssertEqual(error as? DiffParseError, DiffParseError(line: "@@ -1,3 +1,3 @@"))
        }
    }

    func testUnexpectedLineInsideHunkThrows() {
        let text = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1,2 +1,2 @@\n one\n?two\n+2\n"
        XCTAssertThrowsError(try DiffParser.parse(text)) { error in
            XCTAssertEqual(error as? DiffParseError, DiffParseError(line: "?two"))
        }
    }

    func testMoreLinesThanHeaderSaysThrows() {
        // 見出しでは旧 1 行なのに、削除行が 2 行ある。
        let text = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1,2 @@\n-one\n-two\n+1\n+2\n"
        XCTAssertThrowsError(try DiffParser.parse(text)) { error in
            XCTAssertEqual(error as? DiffParseError, DiffParseError(line: "-two"))
        }
    }

    func testCombinedDiffThrows() {
        let text = "diff --cc Package.resolved\nindex 1111111,2222222..3333333\n--- a/Package.resolved\n+++ b/Package.resolved\n"
        XCTAssertThrowsError(try DiffParser.parse(text)) { error in
            XCTAssertEqual(error as? DiffParseError, DiffParseError(line: "diff --cc Package.resolved"))
        }
    }
}
