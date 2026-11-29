import XCTest
@testable import TerrapinCore

/// blame・掃除・bisect の出力の読み取りと、引数の組み立てを、固定の文字列で確かめるテスト。名前はすべて架空。
final class ToolsParserTests: XCTestCase {
    private let h1 = String(repeating: "1", count: 40)
    private let h2 = String(repeating: "2", count: 40)
    private let zero = String(repeating: "0", count: 40)

    private func meta(author: String, mail: String, time: Int, summary: String, filename: String, boundary: Bool = false) -> String {
        "author \(author)\nauthor-mail <\(mail)>\nauthor-time \(time)\nauthor-tz +0900\n"
            + "committer \(author)\ncommitter-mail <\(mail)>\ncommitter-time \(time)\ncommitter-tz +0900\n"
            + "summary \(summary)\n" + (boundary ? "boundary\n" : "") + "filename \(filename)\n"
    }

    // MARK: blame

    func testPorcelainOmitsRepeatedCommitInformationAndItIsFilledIn() throws {
        let aliceMeta = meta(author: "Alice Sample", mail: "alice@example.invalid", time: 1_709_254_800,
                             summary: "カートを追加", filename: "Sources/Cart/CartView.swift", boundary: true)
        let bobMeta = meta(author: "Bob Sample", mail: "bob@example.invalid", time: 1_709_341_200,
                           summary: "Fix total", filename: "Sources/Cart/CartView.swift")
        let output =
            "\(h1) 1 1 2\n" + aliceMeta + "\tstruct CartView {\n"
            + "\(h1) 2 2\n" + "\t    let title = \"sample-shop\"\n"            // 同じ塊の 2 行目: 見出しだけ
            + "\(h2) 3 3 1\n" + bobMeta + "\t    var total = 0\n"
            + "\(h1) 4 4 1\n" + "\t}\n"                                       // 離れた塊だが同じコミット: 見出しだけ
        let lines = try BlameParser.parse(Data(output.utf8))

        XCTAssertEqual(lines.map(\.lineNumber), [1, 2, 3, 4])
        XCTAssertEqual(lines.map(\.text), ["struct CartView {", "    let title = \"sample-shop\"", "    var total = 0", "}"])
        XCTAssertEqual(lines.map(\.commit), [h1, h1, h2, h1])
        for index in [0, 1, 3] {
            XCTAssertEqual(lines[index].authorName, "Alice Sample")
            XCTAssertEqual(lines[index].authorEmail, "alice@example.invalid")
            XCTAssertEqual(lines[index].authorDate, Date(timeIntervalSince1970: 1_709_254_800))
            XCTAssertEqual(lines[index].summary, "カートを追加")
            XCTAssertEqual(lines[index].originalPath, "Sources/Cart/CartView.swift")
            XCTAssertTrue(lines[index].isBoundary)
        }
        XCTAssertEqual(lines[2].authorName, "Bob Sample")
        XCTAssertEqual(lines[2].summary, "Fix total")
        XCTAssertFalse(lines[2].isBoundary)
        XCTAssertEqual(lines[3].originalLineNumber, 4)
        XCTAssertTrue(lines.allSatisfy { !$0.isUncommitted })
    }

    func testLinePorcelainRepeatsEverythingAndIsReadTheSame() throws {
        let aliceMeta = meta(author: "Alice Sample", mail: "alice@example.invalid", time: 100, summary: "s", filename: "A.swift")
        let output = "\(h1) 1 1 2\n" + aliceMeta + "\tone\n" + "\(h1) 2 2\n" + aliceMeta + "\ttwo\n"
        let lines = try BlameParser.parse(Data(output.utf8))
        XCTAssertEqual(lines.map(\.text), ["one", "two"])
        XCTAssertEqual(lines.map(\.authorName), ["Alice Sample", "Alice Sample"])
    }

    func testUncommittedLineIsRecognized() throws {
        let uncommitted = meta(author: "Not Committed Yet", mail: "not.committed.yet", time: 1_709_400_000,
                               summary: "Version of A.swift from A.swift", filename: "A.swift")
        let output = "\(zero) 1 1 1\n" + uncommitted + "\tlet x = 1\n"
        let line = try XCTUnwrap(BlameParser.parse(Data(output.utf8)).first)
        XCTAssertTrue(line.isUncommitted)
        XCTAssertEqual(line.commit, zero)
        XCTAssertEqual(line.authorEmail, "not.committed.yet")
    }

    func testRenamedFileKeepsOriginalPathAndLine() throws {
        let renamed = meta(author: "Alice Sample", mail: "alice@example.invalid", time: 100, summary: "s", filename: "Old/Cart.swift")
        let output = "\(h1) 7 3 1\n" + renamed + "\tbody\n"
        let line = try XCTUnwrap(BlameParser.parse(Data(output.utf8)).first)
        XCTAssertEqual(line.lineNumber, 3)
        XCTAssertEqual(line.originalLineNumber, 7)
        XCTAssertEqual(line.originalPath, "Old/Cart.swift")
    }

    func testEmptyOutputIsNoLinesAndBlankAndTabContentSurvive() throws {
        XCTAssertEqual(try BlameParser.parse(Data()), [])
        let info = meta(author: "Alice Sample", mail: "alice@example.invalid", time: 1, summary: "s", filename: "A.txt")
        let output = "\(h1) 1 1 2\n" + info + "\t\n" + "\(h1) 2 2\n" + "\t\tindented\r\n"
        let lines = try BlameParser.parse(Data(output.utf8))
        XCTAssertEqual(lines.map(\.text), ["", "\tindented\r"])
    }

    func testBlameParseFailures() {
        XCTAssertThrowsError(try BlameParser.parse(Data("not a header\n\tx\n".utf8)))
        // 最初に出てきたコミットなのに情報が無い。
        XCTAssertThrowsError(try BlameParser.parse(Data("\(h1) 1 1 1\n\tx\n".utf8)))
        // 本文の行が無いまま終わる。
        let info = meta(author: "Alice Sample", mail: "alice@example.invalid", time: 1, summary: "s", filename: "A.txt")
        XCTAssertThrowsError(try BlameParser.parse(Data(("\(h1) 1 1 1\n" + info).utf8)))
    }

    // MARK: 掃除

    func testDryRunOutputWithSpacesJapaneseAndDirectories() {
        let output = """
        Would remove build.log
        Would remove sp ace.txt
        Would remove 日本語 メモ.txt
        Would remove 新 dir/
        Would skip repository nested-lib/

        """
        XCTAssertEqual(CleanupParser.parseDryRun(Data(output.utf8)), [
            CleanupEntry(path: "build.log", isDirectory: false),
            CleanupEntry(path: "sp ace.txt", isDirectory: false),
            CleanupEntry(path: "日本語 メモ.txt", isDirectory: false),
            CleanupEntry(path: "新 dir", isDirectory: true),
        ])
    }

    func testQuotedPathsAreRestored() {
        let output = """
        Would remove "back\\\\slash.txt"
        Would remove "q\\"uote.txt"
        Would remove "tab\\tname.txt"
        Would remove "caf\\303\\251.txt"

        """
        XCTAssertEqual(CleanupParser.parseDryRun(Data(output.utf8)).map(\.path), [
            "back\\slash.txt", "q\"uote.txt", "tab\tname.txt", "café.txt",
        ])
    }

    func testRemovedOutputAndEmptyOutput() {
        XCTAssertEqual(CleanupParser.parseRemoved(Data("Removing a b.txt\nRemoving 新/\n".utf8)), [
            CleanupEntry(path: "a b.txt", isDirectory: false),
            CleanupEntry(path: "新", isDirectory: true),
        ])
        XCTAssertEqual(CleanupParser.parseDryRun(Data()), [])
    }

    func testCleanupArguments() {
        XCTAssertEqual(CleanupService.arguments(CleanupOptions(), dryRun: true), ["clean", "-n"])
        XCTAssertEqual(CleanupService.arguments(CleanupOptions(target: .ignoredOnly, includeDirectories: true), dryRun: false),
                       ["clean", "-f", "-d", "-X"])
        XCTAssertEqual(CleanupService.arguments(CleanupOptions(target: .untrackedAndIgnored), dryRun: true),
                       ["clean", "-n", "-x"])
    }

    // MARK: bisect・書き出し

    func testBisectVariablesAreParsed() {
        let text = "bisect_rev='abc'\nbisect_nr=4\nbisect_good=4\nbisect_bad=3\nbisect_all=9\nbisect_steps=2\n"
        let values = BisectService.parseVariables(Data(text.utf8))
        XCTAssertEqual(values["bisect_rev"], "abc")
        XCTAssertEqual(values["bisect_nr"], "4")
        XCTAssertEqual(values["bisect_steps"], "2")
    }

    func testExportArguments() throws {
        let request = ExportRequest(
            revision: "v1.0", outputPath: "/tmp/out.tar.gz", format: .tarGz, paths: ["docs", "ドキュメント/設計 メモ.md"], prefix: "sample-shop-1.0"
        )
        XCTAssertEqual(try ExportService.arguments(for: request), [
            "archive", "--format=tar.gz", "--output=/tmp/out.tar.gz", "--prefix=sample-shop-1.0/", "v1.0", "--", "docs", "ドキュメント/設計 メモ.md",
        ])
        let plain = ExportRequest(revision: "main", outputPath: "/tmp/o.zip", format: .zip, prefix: "x/")
        XCTAssertEqual(try ExportService.arguments(for: plain), ["archive", "--format=zip", "--output=/tmp/o.zip", "--prefix=x/", "main"])
    }

    func testOptionLikeRevisionsAreRefused() {
        XCTAssertThrowsError(try ExportService.arguments(for: ExportRequest(revision: "--exec=evil", outputPath: "/tmp/o.zip", format: .zip)))
        XCTAssertThrowsError(try ExportService.arguments(for: ExportRequest(revision: "", outputPath: "/tmp/o.zip", format: .zip)))
        XCTAssertThrowsError(try ExportService.arguments(for: ExportRequest(revision: "main", outputPath: "", format: .zip)))
    }
}
