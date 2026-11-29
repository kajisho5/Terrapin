import XCTest
@testable import TerrapinCore

/// 画面に出す文言と、ハンクを選べる差分の判定（git を呼ばない部分）。
final class HunkCommitMessageTests: XCTestCase {
    func testEveryCommitExtrasErrorHasJapaneseMessage() {
        let errors: [CommitExtrasError] = [
            .noHunksSelected, .hunkOutOfRange(2), .unsupportedFileKind(.binary), .unsupportedFileKind(.renamed),
            .partialSelectionOfWholeFileChange, .undecodableText("資料/メモ.txt"), .fileModeUnknown("bin/run"),
            .invalidAuthor("見本 花子"), .invalidSigningKey(" "), .nothingStaged,
        ]
        for error in errors {
            XCTAssertFalse(error.message.isEmpty, "\(error)")
            XCTAssertFalse(error.message.contains("版"), error.message)
        }
        XCTAssertEqual(CommitExtrasError.hunkOutOfRange(2).message, "存在しないハンクが指定されました（3 番目）。差分を読み込み直してください。")
        XCTAssertTrue(CommitExtrasError.invalidAuthor("見本 花子").message.contains("見本 花子"))
        XCTAssertTrue(CommitExtrasError.undecodableText("資料/メモ.txt").message.contains("「資料/メモ.txt」"))
        XCTAssertTrue(CommitExtrasError.unsupportedFileKind(.binary).message.hasPrefix("テキストではないファイルは"))
        XCTAssertTrue(HunkCommitError.diffChanged("a.txt").message.contains("「a.txt」"))
        XCTAssertFalse(HunkCommitError.operationInProgress.message.isEmpty)
        XCTAssertFalse(HunkCommitError.overlappingSelection("a.txt").message.isEmpty)
    }

    func testAllowsHunkSelectionOnlyForReadableModifiedText() {
        let hunk = DiffHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 1, lines: [
            DiffLine(kind: .deleted, oldNumber: 1, newNumber: nil, text: "a"),
            DiffLine(kind: .added, oldNumber: nil, newNumber: 1, text: "b"),
        ])
        let broken = DiffHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 1, lines: [
            DiffLine(kind: .added, oldNumber: nil, newNumber: 1, text: "x\u{FFFD}"),
        ])
        XCTAssertTrue(HunkPatch.allowsHunkSelection(FileDiff(oldPath: "a", newPath: "a", kind: .modified, hunks: [hunk])))
        XCTAssertFalse(HunkPatch.allowsHunkSelection(FileDiff(oldPath: "a", newPath: "a", kind: .modified, hunks: [hunk, broken])))
        XCTAssertFalse(HunkPatch.allowsHunkSelection(FileDiff(oldPath: "a", newPath: "b", kind: .renamed, hunks: [hunk])))
        XCTAssertFalse(HunkPatch.allowsHunkSelection(FileDiff(oldPath: nil, newPath: "a", kind: .added, hunks: [hunk])))
        XCTAssertFalse(HunkPatch.allowsHunkSelection(FileDiff(oldPath: "a", newPath: "a", kind: .binary)))
        XCTAssertFalse(HunkPatch.allowsHunkSelection(FileDiff(oldPath: "a", newPath: "a", kind: .modified)))
    }
}

/// 一時リポジトリで、ハンクを選んだコミットの流れを確かめる。
final class HunkCommitIntegrationTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var ops: RepositoryOperations!
    private var diffs: DiffService { DiffService(runner: sandbox.runner) }

    override func setUp() async throws {
        sandbox = try GitSandbox()
        ops = try await sandbox.makeRepository()
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    private func numbered(changing changed: Set<Int> = []) -> String {
        (1...30).map { changed.contains($0) ? "行 \($0) 変更" : "行 \($0)" }.joined(separator: "\n") + "\n"
    }

    /// 画面に出す差分（HEAD と作業ツリーの差）。
    private func shown(_ path: String) async throws -> FileDiff {
        let all = try await diffs.diffAgainstHead(root: ops.root, path: path)
        return try XCTUnwrap(all.first, "\(path) の差分が無い")
    }

    func testCommitsSelectedHunksWholeFilesAndLeavesUncheckedStagedChanges() async throws {
        let partial = "資料 フォルダ/在庫 一覧.txt"
        try ops.write(partial, numbered())
        try ops.write("whole.txt", "w1\n")
        try ops.write("unchecked.txt", "u1\n")
        try await ops.commit(message: "最初", paths: [partial, "whole.txt", "unchecked.txt"])

        try ops.write(partial, numbered(changing: [2, 15, 28]))
        try ops.write("whole.txt", "w2\n")
        try ops.write("new file.txt", "n\n")
        try ops.write("unchecked.txt", "u2\n")
        // チェックしていないファイルが先にステージされていても、コミットには入らないこと。
        try await ops.add(paths: ["unchecked.txt"])
        // 一部を選ぶファイルが、別の内容でステージ済みでもよいこと。
        try await ops.add(paths: [partial])
        try ops.write(partial, numbered(changing: [2, 15, 28]))

        let file = try await shown(partial)
        XCTAssertEqual(file.hunks.count, 3)
        let hash = try await ops.commitSelectingHunks(
            message: "一部だけ", wholePaths: ["whole.txt", "new file.txt"],
            selections: [HunkSelection(diff: file, hunks: [0, 2])],
            options: CommitOptions(signOff: true)
        )
        let head = try await ops.output(["rev-parse", "HEAD"])
        XCTAssertEqual(hash, head)
        let committed = try await ops.pathsInLastCommit()
        XCTAssertEqual(committed, [partial, "whole.txt", "new file.txt"])
        let content = try await ops.output(["show", "HEAD:" + partial])
        XCTAssertEqual(content + "\n", numbered(changing: [2, 28]))
        let body = try await ops.output(["log", "-1", "--format=%B"])
        XCTAssertTrue(body.hasSuffix("Signed-off-by: Test User <test@example.invalid>"), body)
        // 作業ツリーはそのまま。選ばなかったハンクとチェックしていないファイルは、未ステージで残る。
        XCTAssertEqual(try ops.read(partial), numbered(changing: [2, 15, 28]))
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, [partial: ".M", "unchecked.txt": ".M"])
    }

    func testAmendWithSelectedHunk() async throws {
        let path = "notes.txt"
        try ops.write(path, numbered())
        try await ops.commit(message: "最初", paths: [path])
        try ops.write("extra.txt", "e\n")
        try await ops.commit(message: "二つ目", paths: ["extra.txt"])
        try ops.write(path, numbered(changing: [3, 27]))

        let before = try await ops.commitCount()
        try await ops.commitSelectingHunks(
            message: "二つ目（直し）", wholePaths: [], selections: [HunkSelection(diff: try await shown(path), hunks: [1])],
            amend: true
        )
        let after = try await ops.commitCount()
        XCTAssertEqual(after, before)
        let committed = try await ops.pathsInLastCommit()
        XCTAssertEqual(committed, ["extra.txt", path])
        let content = try await ops.output(["show", "HEAD:" + path])
        XCTAssertEqual(content + "\n", numbered(changing: [27]))
    }

    func testRejectsChangedDiffWithoutTouchingIndex() async throws {
        let path = "notes.txt"
        try ops.write(path, numbered())
        try ops.write("other.txt", "o1\n")
        try await ops.commit(message: "最初", paths: [path, "other.txt"])
        try ops.write(path, numbered(changing: [2, 28]))
        let file = try await shown(path)
        try ops.write("other.txt", "o2\n")
        try await ops.add(paths: ["other.txt"])
        // 選んだあとでファイルが書き換わった。
        try ops.write(path, numbered(changing: [2, 20, 28]))

        let error = await expectError {
            try await ops.commitSelectingHunks(message: "m", wholePaths: [], selections: [HunkSelection(diff: file, hunks: [0])])
        }
        XCTAssertEqual(error as? HunkCommitError, .diffChanged(path))
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, [path: ".M", "other.txt": "M."], "索引が変わっている")
        let count = try await ops.commitCount()
        XCTAssertEqual(count, 1)
    }

    func testRejectsBadInputBeforeTouchingIndex() async throws {
        let path = "notes.txt"
        try ops.write(path, numbered())
        try await ops.commit(message: "最初", paths: [path])
        try ops.write(path, numbered(changing: [2, 28]))
        try ops.write("staged.txt", "s\n")
        try await ops.add(paths: ["staged.txt"])
        let file = try await shown(path)

        let badAuthor = await expectError {
            try await ops.commitSelectingHunks(
                message: "m", wholePaths: [], selections: [HunkSelection(diff: file, hunks: [0])],
                options: CommitOptions(author: "名前だけ")
            )
        }
        XCTAssertEqual(badAuthor as? CommitExtrasError, .invalidAuthor("名前だけ"))
        let none = await expectError {
            try await ops.commitSelectingHunks(message: "m", wholePaths: [], selections: [HunkSelection(diff: file, hunks: [])])
        }
        XCTAssertEqual(none as? CommitExtrasError, .noHunksSelected)
        let overlap = await expectError {
            try await ops.commitSelectingHunks(message: "m", wholePaths: [path], selections: [HunkSelection(diff: file, hunks: [0])])
        }
        XCTAssertEqual(overlap as? HunkCommitError, .overlappingSelection(path))
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, [path: ".M", "staged.txt": "A."])
    }

    func testRefusesDuringMerge() async throws {
        try ops.write("cart.txt", "base\n")
        try ops.write("notes.txt", numbered())
        try await ops.commit(message: "最初", paths: ["cart.txt", "notes.txt"])
        try await ops.output(["switch", "-q", "-c", "feature/sample"])
        try ops.write("cart.txt", "feature\n")
        try await ops.commit(message: "feature 側", paths: ["cart.txt"])
        try await ops.output(["switch", "-q", "main"])
        try ops.write("cart.txt", "main\n")
        try await ops.commit(message: "main 側", paths: ["cart.txt"])
        _ = await expectError("競合するはず") { try await ops.output(["merge", "feature/sample"]) }
        try ops.write("cart.txt", "resolved\n")
        try await ops.add(paths: ["cart.txt"])
        try ops.write("notes.txt", numbered(changing: [2, 28]))

        let error = await expectError {
            try await ops.commitSelectingHunks(
                message: "m", wholePaths: ["cart.txt"], selections: [HunkSelection(diff: try await shown("notes.txt"), hunks: [0])]
            )
        }
        XCTAssertEqual(error as? HunkCommitError, .operationInProgress)
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["cart.txt": "M.", "notes.txt": ".M"])
    }
}
