import XCTest
@testable import TerrapinCore

/// Conventional Commits の書き出しと、Commit 画面が覚えておくもの（書きかけ・対象外の印・コミット後の扱い）の保存を確かめる。
final class ConventionalCommitTypeTests: XCTestCase {
    func testPrefixIsInsertedAtStartOfFirstLine() {
        XCTAssertEqual(ConventionalCommitType.feat.apply(to: ""), "feat: ")
        XCTAssertEqual(ConventionalCommitType.fix.apply(to: "カートの合計を直す"), "fix: カートの合計を直す")
        XCTAssertEqual(ConventionalCommitType.docs.apply(to: "  README を更新\n\n本文\n"), "docs: README を更新\n\n本文\n")
        // 2 行目以降に種類らしきものがあっても触らない。
        XCTAssertEqual(ConventionalCommitType.test.apply(to: "件名\nfix: 本文"), "test: 件名\nfix: 本文")
    }

    func testExistingTypeIsReplacedKeepingScopeAndBang() {
        XCTAssertEqual(ConventionalCommitType.fix.apply(to: "feat: 支払い画面を追加"), "fix: 支払い画面を追加")
        XCTAssertEqual(ConventionalCommitType.refactor.apply(to: "fix(cart): 合計を直す\n\n本文"), "refactor(cart): 合計を直す\n\n本文")
        XCTAssertEqual(ConventionalCommitType.chore.apply(to: "feat!: 古い API を削除"), "chore!: 古い API を削除")
        XCTAssertEqual(ConventionalCommitType.feat.apply(to: "ci:設定を変更"), "feat: 設定を変更")
        XCTAssertEqual(ConventionalCommitType.feat.apply(to: "Fix: 大文字の種類"), "feat: 大文字の種類")
    }

    func testUnknownWordBeforeColonIsNotTreatedAsType() {
        XCTAssertEqual(ConventionalCommitType.feat.apply(to: "Note: 覚え書き"), "feat: Note: 覚え書き")
        XCTAssertEqual(ConventionalCommitType.feat.apply(to: "fix(cart 合計を直す"), "feat: fix(cart 合計を直す")
        XCTAssertEqual(ConventionalCommitType.feat.apply(to: "fixes: 複数"), "feat: fixes: 複数")
    }

    func testMenuOrder() {
        XCTAssertEqual(ConventionalCommitType.allCases.map(\.rawValue), ["feat", "fix", "docs", "refactor", "test", "chore"])
    }
}

final class CommitWindowStoreTests: XCTestCase {
    private var directory = ""

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-store-\(UUID().uuidString)").path
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    func testDraftDecision() {
        XCTAssertEqual(
            CommitMessageDraft.toSave(message: "支払いを追加", fromTemplate: false, isUntouchedTemplate: false, amendLoadedMessage: nil),
            CommitMessageDraft(text: "支払いを追加", fromTemplate: false)
        )
        XCTAssertEqual(
            CommitMessageDraft.toSave(message: "件名\n# メモ\n", fromTemplate: true, isUntouchedTemplate: false, amendLoadedMessage: nil),
            CommitMessageDraft(text: "件名\n# メモ\n", fromTemplate: true)
        )
        XCTAssertNil(CommitMessageDraft.toSave(message: " \n", fromTemplate: false, isUntouchedTemplate: false, amendLoadedMessage: nil))
        XCTAssertNil(CommitMessageDraft.toSave(message: "# ひな形\n", fromTemplate: true, isUntouchedTemplate: true, amendLoadedMessage: nil))
        XCTAssertNil(CommitMessageDraft.toSave(message: "直前の件名", fromTemplate: false, isUntouchedTemplate: false, amendLoadedMessage: "直前の件名"))
        XCTAssertNil(CommitMessageDraft.toSave(message: "直前の件名 直した", fromTemplate: false, isUntouchedTemplate: false, amendLoadedMessage: "直前の件名"))
    }

    func testMissingFileMeansNothingRemembered() throws {
        let store = CommitWindowStore(directory: directory)
        XCTAssertNil(try store.draft(for: "/tmp/sample-shop"))
        XCTAssertEqual(try store.excludedPaths(for: "/tmp/sample-shop"), [])
        XCTAssertEqual(try store.afterCommit(), .close, "既定は今までどおり閉じる")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.path), "読むだけではファイルを作らない")
    }

    func testDraftIsKeptPerRepositoryAndCleared() throws {
        let store = CommitWindowStore(directory: directory + "/まだ無い フォルダ")
        let shop = "/tmp/sample-shop"
        let other = "/tmp/sample-lib"
        try store.saveDraft(CommitMessageDraft(text: "feat: 支払い\n\n本文", fromTemplate: false), for: shop)
        XCTAssertEqual(try store.draft(for: shop)?.text, "feat: 支払い\n\n本文")
        XCTAssertNil(try store.draft(for: other), "ほかのリポジトリには出ない")

        // 別の実体（次に画面を開いたとき）からも読める。
        XCTAssertEqual(try CommitWindowStore(directory: directory + "/まだ無い フォルダ").draft(for: shop)?.fromTemplate, false)

        try store.saveDraft(nil, for: shop)
        XCTAssertNil(try store.draft(for: shop))
        XCTAssertEqual(try store.load().repositories, [:], "空になったリポジトリの記録は残さない")
    }

    func testExcludedPathsAndAfterCommit() throws {
        let store = CommitWindowStore(directory: directory)
        let shop = "/tmp/sample-shop"
        try store.setExcluded("Config/local 設定.json", true, for: shop)
        try store.setExcluded("App/Debug.swift", true, for: shop)
        try store.setExcluded("App/Debug.swift", true, for: shop)
        XCTAssertEqual(try store.excludedPaths(for: shop), ["Config/local 設定.json", "App/Debug.swift"])
        try store.saveDraft(CommitMessageDraft(text: "途中", fromTemplate: false), for: shop)
        try store.setExcluded("App/Debug.swift", false, for: shop)
        XCTAssertEqual(try store.excludedPaths(for: shop), ["Config/local 設定.json"])
        XCTAssertEqual(try store.draft(for: shop)?.text, "途中", "印を変えても書きかけは残る")

        try store.setAfterCommit(.keepOpen)
        XCTAssertEqual(try CommitWindowStore(directory: directory).afterCommit(), .keepOpen)
        XCTAssertEqual(try store.excludedPaths(for: shop), ["Config/local 設定.json"])
    }

    func testBrokenFileIsReportedNotIgnored() throws {
        let store = CommitWindowStore(directory: directory)
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try Data("{ broken".utf8).write(to: URL(fileURLWithPath: store.path))
        XCTAssertThrowsError(try store.draft(for: "/tmp/sample-shop")) { error in
            guard case .invalidFormat = error as? CommitWindowStoreError else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try store.saveDraft(nil, for: "/tmp/sample-shop"), "壊れたファイルを黙って上書きしない")
        XCTAssertEqual(try String(contentsOfFile: store.path, encoding: .utf8), "{ broken")

        try Data(#"{"version":99,"afterCommit":"close","repositories":{}}"#.utf8).write(to: URL(fileURLWithPath: store.path))
        XCTAssertThrowsError(try store.afterCommit()) { XCTAssertEqual($0 as? CommitWindowStoreError, .unsupportedVersion(99)) }
    }
}
