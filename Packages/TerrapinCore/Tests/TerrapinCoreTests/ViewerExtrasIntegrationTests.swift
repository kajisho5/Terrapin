import XCTest
@testable import TerrapinCore

/// 差分・履歴に足した機能を、一時フォルダの本物のリポジトリで確かめる。名前はすべて架空。
final class ViewerExtrasIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var root = ""

    override func setUp() async throws {
        sandbox = try GitSandbox()
        root = try await sandbox.makeRepository("sample-shop").root
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private var runner: GitRunner { sandbox.runner }

    private func write(_ relativePath: String, _ text: String, in directory: String? = nil) throws {
        let url = URL(fileURLWithPath: directory ?? root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @discardableResult
    private func commitAll(_ message: String, in directory: String? = nil) async throws -> String {
        let place = directory ?? root
        try await runner.run(["add", "-A"], in: place)
        try await runner.run(["commit", "-m", message], in: place)
        let result = try await runner.run(["rev-parse", "HEAD"], in: place)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 差分

    /// CRLF を LF に変えただけのファイルは、改行コードの違いを無視すると差分が無くなる。中身の変更は残る。
    func testIgnoreCRAtEndOfLineHidesLineEndingOnlyChanges() async throws {
        try write("menu.txt", "cake\r\ntart\r\n")
        try write("price.txt", "100\r\n")
        try await commitAll("first")
        try write("menu.txt", "cake\ntart\n")
        try write("price.txt", "120\n")

        let service = DiffService(runner: runner)
        let exact = try await service.unstagedDiff(root: root)
        XCTAssertEqual(exact.map(\.path).sorted(), ["menu.txt", "price.txt"])
        let ignoring = try await service.unstagedDiff(root: root, options: DiffOptions(whitespace: .ignoreCRAtEndOfLine))
        XCTAssertEqual(ignoring.map(\.path), ["price.txt"])
        XCTAssertEqual(ignoring[0].hunks.flatMap(\.lines).filter { $0.kind != .context }.map(\.text), ["100\r", "120"])
    }

    /// 書き出した文字を `git apply --check` に通すと、そのまま当てられる形になっている。
    func testExportedTextAppliesWithGit() async throws {
        try write("menu.txt", "cake\ntart\npudding\n")
        try await commitAll("first")
        try write("menu.txt", "cake\nsweet tart\npudding\n")
        try write("new item.txt", "cookie\n")
        try await runner.run(["add", "-N", "new item.txt"], in: root)
        let diffs = try await DiffService(runner: runner).unstagedDiff(root: root)
        let patch = sandbox.path("changes.diff")
        try Data(DiffExport.unifiedText(diffs).utf8).write(to: URL(fileURLWithPath: patch))
        // 作業ツリーをコミットの状態に戻してから当てられるか確かめ、実際に当てて元の中身になることを見る。
        try await runner.run(["reset", "-q"], in: root)
        try await runner.run(["checkout", "--", "menu.txt"], in: root)
        try FileManager.default.removeItem(atPath: (root as NSString).appendingPathComponent("new item.txt"))
        try await runner.run(["apply", "--check", patch], in: root)
        try await runner.run(["apply", patch], in: root)
        let menu = try String(contentsOfFile: (root as NSString).appendingPathComponent("menu.txt"), encoding: .utf8)
        XCTAssertEqual(menu, "cake\nsweet tart\npudding\n")
        let item = try String(contentsOfFile: (root as NSString).appendingPathComponent("new item.txt"), encoding: .utf8)
        XCTAssertEqual(item, "cookie\n")
    }

    /// サブモジュールの記録を進めると、差分はサブモジュールとして読め、間のコミットを数えられる。
    func testSubmoduleChangeAndCommitCount() async throws {
        let library = sandbox.path("payment-lib")
        try FileManager.default.createDirectory(atPath: library, withIntermediateDirectories: true)
        try await runner.run(["init", "-b", "main"], in: library)
        try write("Money.swift", "struct Money {}\n", in: library)
        let first = try await commitAll("Add money", in: library)
        try write("Money.swift", "struct Money { let yen: Int }\n", in: library)
        try await commitAll("Add yen", in: library)
        try write("Tax.swift", "struct Tax {}\n", in: library)
        let third = try await commitAll("Add tax", in: library)

        let allowFile = sandbox.runner(adding: [
            "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "protocol.file.allow", "GIT_CONFIG_VALUE_0": "always",
        ])
        try await allowFile.run(["submodule", "add", library, "libs/payment"], in: root)
        let submodule = (root as NSString).appendingPathComponent("libs/payment")
        try await runner.run(["checkout", "-q", first], in: submodule)
        try await runner.run(["add", "libs/payment"], in: root)
        try await runner.run(["commit", "-m", "Add payment library"], in: root)
        try await runner.run(["checkout", "-q", third], in: submodule)

        let service = DiffService(runner: runner)
        let diffs = try await service.diffAgainstHead(root: root, path: "libs/payment")
        XCTAssertEqual(diffs.count, 1)
        let change = try XCTUnwrap(SubmoduleChange.detect(diffs[0]))
        XCTAssertEqual(change, SubmoduleChange(path: "libs/payment", oldCommit: first, newCommit: third))
        let count = try await service.submoduleCommitCount(root: root, change: change)
        XCTAssertEqual(count, .counted(ahead: 2, behind: 0))

        // 戻した向きでは、古い側にだけあるコミットとして数える。
        let reversed = SubmoduleChange(path: "libs/payment", oldCommit: third, newCommit: first)
        let reversedCount = try await service.submoduleCommitCount(root: root, change: reversed)
        XCTAssertEqual(reversedCount, .counted(ahead: 0, behind: 2))

        // 中身を取り出していないサブモジュールでは数えない（親のリポジトリで数えてしまわない）。
        try await runner.run(["submodule", "deinit", "-f", "libs/payment"], in: root)
        let notCheckedOut = try await service.submoduleCommitCount(root: root, change: change)
        XCTAssertEqual(notCheckedOut, .notCheckedOut)
    }

    // MARK: - 履歴

    /// 拡張正規表現の検索では `|` で 2 つの語のどちらかに当たるコミットが出る。文字どおりの検索では `|` を文字として探す。
    /// 大文字小文字を区別すると、大文字で書いたメッセージには当たらない。
    func testRegexSearch() async throws {
        try write("a.txt", "1\n")
        try await commitAll("Add cart")
        try write("a.txt", "2\n")
        try await commitAll("add payment")
        try write("a.txt", "3\n")
        try await commitAll("Update readme")
        let service = LogService(runner: runner)

        let extended = try await service.commits(
            root: root, query: LogQuery(messageSearch: "cart|payment", searchMatching: .extendedRegex)
        )
        XCTAssertEqual(extended.map(\.subject), ["add payment", "Add cart"])
        let fixed = try await service.commits(root: root, query: LogQuery(messageSearch: "cart|payment"))
        XCTAssertEqual(fixed, [])
        let caseSensitive = try await service.commits(
            root: root, query: LogQuery(messageSearch: "^add", searchMatching: .basicRegex, ignoresCase: false)
        )
        XCTAssertEqual(caseSensitive.map(\.subject), ["add payment"])

        // 正規表現として読めない検索語は、git のエラーのまま返す（握りつぶさない）。
        do {
            _ = try await service.commits(root: root, query: LogQuery(messageSearch: "(", searchMatching: .extendedRegex))
            XCTFail("読めない正規表現でエラーにならない")
        } catch is GitError {
        }
    }
}
