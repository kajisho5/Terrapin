import XCTest
@testable import TerrapinCore

/// ハンク単位のパッチの組み立てと、コミットのオプションの引数（git を呼ばない部分）。
final class HunkPatchTests: XCTestCase {
    private func line(_ kind: DiffLine.Kind, _ text: String, noNewline: Bool = false) -> DiffLine {
        DiffLine(kind: kind, oldNumber: nil, newNumber: nil, text: text, noNewlineAtEnd: noNewline)
    }

    /// 3 つのハンク。1 つ目は 1 行増やし、2 つ目は 2 行増やし、3 つ目は 1 行減らす。
    private var threeHunks: FileDiff {
        FileDiff(oldPath: "src/cart.txt", newPath: "src/cart.txt", kind: .modified, hunks: [
            DiffHunk(oldStart: 1, oldCount: 3, newStart: 1, newCount: 4, lines: [
                line(.context, "a"), line(.added, "a+"), line(.context, "b"), line(.context, "c"),
            ]),
            DiffHunk(oldStart: 10, oldCount: 2, newStart: 11, newCount: 4, heading: "func total()", lines: [
                line(.context, "j"), line(.added, "j+1"), line(.added, "j+2"), line(.context, "k"),
            ]),
            DiffHunk(oldStart: 20, oldCount: 3, newStart: 23, newCount: 2, lines: [
                line(.context, "t"), line(.deleted, "u"), line(.context, "v"),
            ]),
        ])
    }

    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func testStageSkipsUnselectedHunkAndShiftsNewSide() throws {
        let patch = try HunkPatch.make(file: threeHunks, hunks: [0, 2], direction: .stage)
        XCTAssertEqual(text(patch), """
        diff --git a/src/cart.txt b/src/cart.txt
        --- a/src/cart.txt
        +++ b/src/cart.txt
        @@ -1,3 +1,4 @@
         a
        +a+
         b
         c
        @@ -20,3 +21,2 @@
         t
        -u
         v

        """)
    }

    func testUnstageShiftsOldSide() throws {
        let patch = try HunkPatch.make(file: threeHunks, hunks: [2], direction: .unstage)
        XCTAssertEqual(text(patch), """
        diff --git a/src/cart.txt b/src/cart.txt
        --- a/src/cart.txt
        +++ b/src/cart.txt
        @@ -23,3 +23,2 @@
         t
        -u
         v

        """)
        let middle = try HunkPatch.make(file: threeHunks, hunks: [1], direction: .unstage)
        XCTAssertTrue(text(middle).contains("@@ -11,2 +11,4 @@ func total()\n"), text(middle))
    }

    func testNewFileWithSpaceInPathUsesModeAndTab() throws {
        let file = FileDiff(oldPath: nil, newPath: "資料 フォルダ/メモ 1.txt", kind: .added, hunks: [
            DiffHunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: 1, lines: [line(.added, "新しい", noNewline: true)]),
        ])
        let patch = try HunkPatch.make(file: file, hunks: [0], direction: .stage, mode: "100755")
        XCTAssertEqual(text(patch), """
        diff --git a/資料 フォルダ/メモ 1.txt b/資料 フォルダ/メモ 1.txt
        new file mode 100755
        --- /dev/null
        +++ b/資料 フォルダ/メモ 1.txt\t
        @@ -0,0 +1 @@
        +新しい
        \\ No newline at end of file

        """)
    }

    func testDeletedFile() throws {
        let file = FileDiff(oldPath: "old.txt", newPath: nil, kind: .deleted, hunks: [
            DiffHunk(oldStart: 1, oldCount: 2, newStart: 0, newCount: 0, lines: [line(.deleted, "x\r"), line(.deleted, "y")]),
        ])
        let patch = try HunkPatch.make(file: file, hunks: [0], direction: .stage, mode: "100644")
        XCTAssertEqual(text(patch), "diff --git a/old.txt b/old.txt\ndeleted file mode 100644\n--- a/old.txt\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-x\r\n-y\n")
    }

    func testQuotesPathsLikeGit() {
        XCTAssertEqual(HunkPatch.quoted("日本語 名前.txt", prefix: "a/"), "a/日本語 名前.txt")
        XCTAssertEqual(HunkPatch.quoted("say \"hi\".txt", prefix: "a/"), "\"a/say \\\"hi\\\".txt\"")
        XCTAssertEqual(HunkPatch.quoted("back\\slash", prefix: "b/"), "\"b/back\\\\slash\"")
        XCTAssertEqual(HunkPatch.quoted("tab\there", prefix: "b/"), "\"b/tab\\there\"")
        XCTAssertEqual(HunkPatch.quoted("bell\u{07}\u{1B}", prefix: "a/"), "\"a/bell\\a\\033\"")
        XCTAssertEqual(HunkPatch.fileLine("a \"q\"", prefix: "a/"), "\"a/a \\\"q\\\"\"\t")
        XCTAssertEqual(HunkPatch.fileLine("tab\tonly", prefix: "a/"), "\"a/tab\\tonly\"")
    }

    func testHunkHeaderOmitsCountOfOne() {
        XCTAssertEqual(HunkPatch.hunkHeader(oldStart: 1, oldCount: 1, newStart: 1, newCount: 1, heading: ""), "@@ -1 +1 @@")
        XCTAssertEqual(HunkPatch.hunkHeader(oldStart: 0, oldCount: 0, newStart: 1, newCount: 2, heading: "x"), "@@ -0,0 +1,2 @@ x")
    }

    func testRejectsBadSelections() {
        XCTAssertThrowsError(try HunkPatch.make(file: threeHunks, hunks: [], direction: .stage)) {
            XCTAssertEqual($0 as? CommitExtrasError, .noHunksSelected)
        }
        XCTAssertThrowsError(try HunkPatch.make(file: threeHunks, hunks: [3], direction: .stage)) {
            XCTAssertEqual($0 as? CommitExtrasError, .hunkOutOfRange(3))
        }
        let binary = FileDiff(oldPath: "a.png", newPath: "a.png", kind: .binary)
        XCTAssertThrowsError(try HunkPatch.make(file: binary, hunks: [0], direction: .stage))
        let renamed = FileDiff(oldPath: "a", newPath: "b", kind: .renamed, hunks: threeHunks.hunks)
        XCTAssertThrowsError(try HunkPatch.make(file: renamed, hunks: [0], direction: .stage)) {
            XCTAssertEqual($0 as? CommitExtrasError, .unsupportedFileKind(.renamed))
        }
        let added = FileDiff(oldPath: nil, newPath: "n.txt", kind: .added, hunks: [threeHunks.hunks[0]])
        XCTAssertThrowsError(try HunkPatch.make(file: added, hunks: [0], direction: .stage)) {
            XCTAssertEqual($0 as? CommitExtrasError, .fileModeUnknown("n.txt"))
        }
        let broken = FileDiff(oldPath: "s.txt", newPath: "s.txt", kind: .modified, hunks: [
            DiffHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 1, lines: [line(.deleted, "\u{FFFD}"), line(.added, "x")]),
        ])
        XCTAssertThrowsError(try HunkPatch.make(file: broken, hunks: [0], direction: .stage)) {
            XCTAssertEqual($0 as? CommitExtrasError, .undecodableText("s.txt"))
        }
    }

    // MARK: - コミットのオプション

    func testCommitOptionArguments() throws {
        XCTAssertEqual(try CommitOptions().arguments(), [])
        let tokyo = try XCTUnwrap(TimeZone(secondsFromGMT: 9 * 3600))
        let options = CommitOptions(
            signOff: true, sign: true, signingKey: "ABCD1234", author: "  見本 太郎 <taro@example.invalid> ",
            authorDate: Date(timeIntervalSince1970: 1_700_000_000), authorTimeZone: tokyo, allowEmpty: true, noVerify: true
        )
        XCTAssertEqual(try options.arguments(), [
            "--signoff", "-SABCD1234", "--author=見本 太郎 <taro@example.invalid>",
            "--date=2023-11-15 07:13:20 +0900", "--allow-empty", "--no-verify",
        ])
        XCTAssertEqual(try CommitOptions(sign: true).arguments(), ["-S"])
        // SSH の鍵は空白を含むことがあるが、1 つの引数なので壊れない。
        XCTAssertEqual(try CommitOptions(sign: true, signingKey: "key::ssh-ed25519 AAAA sample").arguments(),
                       ["-Skey::ssh-ed25519 AAAA sample"])
        // 鍵は署名しないときは使わない。
        XCTAssertEqual(try CommitOptions(signingKey: "ABCD").arguments(), [])
    }

    func testCommitOptionDateUsesNegativeOffset() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: -(3 * 3600 + 30 * 60)))
        XCTAssertEqual(CommitOptions.formatDate(Date(timeIntervalSince1970: 0), timeZone: zone), "1969-12-31 20:30:00 -0330")
    }

    func testRejectsMalformedAuthorAndKey() {
        for bad in ["見本 太郎", "<taro@example.invalid>", "a <b> <c>", "a <b\n>", "a <b", ""] {
            XCTAssertThrowsError(try CommitOptions(author: bad).arguments(), bad) {
                XCTAssertEqual($0 as? CommitExtrasError, .invalidAuthor(bad))
            }
        }
        XCTAssertThrowsError(try CommitOptions(sign: true, signingKey: " ").arguments())
        XCTAssertThrowsError(try CommitOptions(sign: true, signingKey: "a\nb").arguments())
    }

    func testCommitArgumentsOrder() {
        XCTAssertEqual(
            RepositoryOperations.commitArguments(messageFile: "/tmp/m", amend: true, only: true, options: ["--signoff"]),
            ["commit", "--only", "-F", "/tmp/m", "--amend", "--signoff"]
        )
        XCTAssertEqual(
            RepositoryOperations.commitArguments(messageFile: "/tmp/m", amend: false, only: false, options: []),
            ["commit", "-F", "/tmp/m"]
        )
    }
}

/// 一時リポジトリで、ハンク単位のステージとオプションつきのコミットを確かめる。
final class CommitExtrasIntegrationTests: XCTestCase {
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

    /// 1〜30 の行。`changed` に入れた行番号だけ書き換えたもの。
    private func numbered(changing changed: Set<Int> = []) -> String {
        (1...30).map { changed.contains($0) ? "行 \($0) 変更" : "行 \($0)" }.joined(separator: "\n") + "\n"
    }

    private func unstaged(_ path: String) async throws -> FileDiff {
        let all = try await diffs.unstagedDiff(root: ops.root)
        return try XCTUnwrap(all.first { $0.path == path }, "\(path) の未ステージの差分が無い")
    }

    private func staged(_ path: String) async throws -> FileDiff {
        let all = try await diffs.stagedDiff(root: ops.root)
        return try XCTUnwrap(all.first { $0.path == path }, "\(path) のステージ済みの差分が無い")
    }

    /// 索引に入っている内容。
    private func indexContent(_ path: String) async throws -> Data {
        try await sandbox.runner.run(["--literal-pathspecs", "show", ":" + path], in: ops.root).stdout
    }

    private func assertIndex(_ path: String, _ expected: Data, file: StaticString = #filePath, line: UInt = #line) async throws {
        let actual = try await indexContent(path)
        XCTAssertEqual(String(decoding: actual, as: UTF8.self), String(decoding: expected, as: UTF8.self), file: file, line: line)
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    func testStagesOnlySelectedHunksAndLeavesTheRest() async throws {
        let path = "資料 フォルダ/メモ 1.txt"
        try ops.write(path, numbered())
        try await ops.commit(message: "最初", paths: [path])
        try ops.write(path, numbered(changing: [2, 15, 28]))

        let file = try await unstaged(path)
        XCTAssertEqual(file.hunks.count, 3)
        try await ops.stageHunks(of: file, hunks: [0, 2])

        try await assertIndex(path, Data((numbered(changing: [2, 28])).utf8))
        let rest = try await unstaged(path)
        XCTAssertEqual(rest.hunks.count, 1)
        XCTAssertEqual(rest.hunks[0].lines.filter { $0.kind == .added }.map(\.text), ["行 15 変更"])
        XCTAssertEqual(try ops.read(path), numbered(changing: [2, 15, 28]))

        // 残りも入れると、作業ツリーと同じになる。
        try await ops.stageHunks(of: rest, hunks: [0])
        try await assertIndex(path, Data((numbered(changing: [2, 15, 28])).utf8))
    }

    func testUnstagesSelectedHunk() async throws {
        let path = "notes.txt"
        try ops.write(path, numbered())
        try await ops.commit(message: "最初", paths: [path])
        try ops.write(path, numbered(changing: [2, 15, 28]))
        try await ops.add(paths: [path])

        let file = try await staged(path)
        XCTAssertEqual(file.hunks.count, 3)
        try await ops.unstageHunks(of: file, hunks: [1])
        try await assertIndex(path, Data((numbered(changing: [2, 28])).utf8))
        XCTAssertEqual(try ops.read(path), numbered(changing: [2, 15, 28]))

        // 先頭のハンクを外すと、後ろのハンクの位置がずれても正しく外れる。
        let again = try await staged(path)
        try await ops.unstageHunks(of: again, hunks: [0])
        try await assertIndex(path, Data((numbered(changing: [28])).utf8))
    }

    /// 全部を選んだときのパッチが、git 自身の差分の見出しと同じ書き方になっていること。
    func testPatchHeadersMatchGitForTrickyPaths() async throws {
        let paths = ["空白 と 日本語.txt", "say \"hi\".txt", "back\\slash.txt", "tab\tname.txt", "dir/a b/c d.txt"]
        for path in paths { try ops.write(path, "one\ntwo\n") }
        try await ops.commit(message: "最初", paths: paths)
        for path in paths { try ops.write(path, "one\ntwo changed\n") }

        let raw = try await sandbox.runner.run(
            DiffService.diffCommand + DiffService.diffOptions, in: ops.root, readOnly: true
        ).stdout
        let expectedLines = String(decoding: raw, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("index ") }
        var builtLines: [Substring] = []
        for file in try DiffParser.parse(raw) {
            let patch = try HunkPatch.make(file: file, hunks: Set(file.hunks.indices), direction: .stage)
            builtLines += String(decoding: patch, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        }
        XCTAssertEqual(builtLines, Array(expectedLines.dropLast()))

        for path in paths {
            let file = try await unstaged(path)
            try await ops.stageHunks(of: file, hunks: [0])
        }
        let codes = try await ops.statusCodes()
        XCTAssertEqual(Set(codes.values), ["M."], "\(codes)")
    }

    func testNewAndDeletedFilesRoundTrip() async throws {
        try ops.write("keep.txt", "k\n")
        try ops.write("gone.sh", "#!/bin/sh\necho bye\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ops.root + "/gone.sh")
        try await ops.commit(message: "最初", paths: ["keep.txt", "gone.sh"])

        // 未追跡のファイル（実行権つき）を丸ごとステージする。
        // 削除するファイルと中身が似ていると、ステージ済みの差分ではリネームとして見えるので、中身を変えておく。
        try ops.write("新規 ツール.sh", "#!/usr/bin/env bash\nprintf '%s\\n' 新しい道具\nexit 0\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ops.root + "/新規 ツール.sh")
        let untracked = try await diffs.untrackedDiff(root: ops.root, path: "新規 ツール.sh")
        try await ops.stageHunks(of: untracked, hunks: [0])
        let entry = try await ops.output(["--literal-pathspecs", "ls-files", "-s", "--", "新規 ツール.sh"])
        XCTAssertTrue(entry.hasPrefix("100755 "), entry)

        // 削除をステージする。
        try ops.delete("gone.sh")
        let deleted = try await unstaged("gone.sh")
        XCTAssertEqual(deleted.kind, .deleted)
        try await ops.stageHunks(of: deleted, hunks: [0])
        var codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["新規 ツール.sh": "A.", "gone.sh": "D."])

        // どちらも外す。
        try await ops.unstageHunks(of: try await staged("新規 ツール.sh"), hunks: [0])
        try await ops.unstageHunks(of: try await staged("gone.sh"), hunks: [0])
        codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["新規 ツール.sh": "??", "gone.sh": ".D"])
        let restored = try await ops.output(["ls-files", "-s", "--", "gone.sh"])
        XCTAssertTrue(restored.hasPrefix("100755 "), restored)
    }

    func testKeepsMissingFinalNewlineAndCRLF() async throws {
        let path = "crlf.txt"
        let original = (1...12).map { "r\($0)\r\n" }.joined() + "末尾"
        try ops.write(path, original)
        try await ops.commit(message: "最初", paths: [path])
        let changed = original.replacingOccurrences(of: "r1\r\n", with: "r1 変更\r\n")
            .replacingOccurrences(of: "末尾", with: "末尾 変更")
        try ops.write(path, changed)

        let file = try await unstaged(path)
        XCTAssertEqual(file.hunks.count, 2)
        try await ops.stageHunks(of: file, hunks: [1])
        let expected = original.replacingOccurrences(of: "末尾", with: "末尾 変更")
        try await assertIndex(path, Data(expected.utf8))

        try await ops.stageHunks(of: try await unstaged(path), hunks: [0])
        try await assertIndex(path, Data(changed.utf8))
    }

    // MARK: - コミット

    func testCommitStagedAfterPartialStage() async throws {
        let path = "notes.txt"
        try ops.write(path, numbered())
        try await ops.commit(message: "最初", paths: [path])
        do {
            try await ops.commitStaged(message: "何もない")
            XCTFail("索引が空なのにコミットできた")
        } catch {
            XCTAssertEqual(error as? CommitExtrasError, .nothingStaged)
        }

        try ops.write(path, numbered(changing: [2, 28]))
        try await ops.stageHunks(of: try await unstaged(path), hunks: [1])
        let hash = try await ops.commitStaged(message: "後ろだけ")
        let head = try await ops.output(["rev-parse", "HEAD"])
        XCTAssertEqual(hash, head)
        let committed = try await ops.output(["show", "HEAD:notes.txt"])
        XCTAssertEqual(committed + "\n", numbered(changing: [28]))
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, [path: ".M"])
    }

    func testCommitWithOptions() async throws {
        try ops.write("a.txt", "a1\n")
        try await ops.commit(message: "最初", paths: ["a.txt"])
        // 必ず失敗する pre-commit フック。--no-verify で飛ばせること。
        let hook = ops.root + "/.git/hooks/pre-commit"
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: URL(fileURLWithPath: hook))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook)

        try ops.write("a.txt", "a2\n")
        try ops.write("b c.txt", "b\n")
        do {
            try await ops.commit(message: "フックで止まる", paths: ["a.txt"], options: CommitOptions())
            XCTFail("フックが効いていない")
        } catch {
            XCTAssertTrue(error is GitError, "\(error)")
        }

        let tokyo = try XCTUnwrap(TimeZone(secondsFromGMT: 9 * 3600))
        let options = CommitOptions(
            signOff: true, author: "見本 花子 <hanako@example.invalid>",
            authorDate: Date(timeIntervalSince1970: 1_700_000_000), authorTimeZone: tokyo, noVerify: true
        )
        try await ops.commit(message: "オプションつき", paths: ["a.txt", "b c.txt"], options: options)
        let committed = try await ops.pathsInLastCommit()
        XCTAssertEqual(committed, ["a.txt", "b c.txt"])
        let authorLine = try await ops.output(["log", "-1", "--format=%an <%ae>|%at|%ai"])
        XCTAssertEqual(authorLine, "見本 花子 <hanako@example.invalid>|1700000000|2023-11-15 07:13:20 +0900")
        let body = try await ops.output(["log", "-1", "--format=%B"])
        XCTAssertTrue(body.hasSuffix("Signed-off-by: Test User <test@example.invalid>"), body)

        // 空のコミット（パスなし）。
        let before = try await ops.commitCount()
        try await ops.commit(message: "空", paths: [], options: CommitOptions(allowEmpty: true, noVerify: true))
        let after = try await ops.commitCount()
        XCTAssertEqual(after, before + 1)
        let emptyPaths = try await ops.pathsInLastCommit()
        XCTAssertTrue(emptyPaths.isEmpty, "\(emptyPaths)")
        do {
            try await ops.commit(message: "空", paths: [], options: CommitOptions(noVerify: true))
            XCTFail("パスなしで通った")
        } catch {
            XCTAssertEqual(error as? RepositoryOperationError, .noPathsSelected)
        }
    }

    /// 競合を解決したあとは、パスを指定したコミットを git が断るので、索引をそのままコミットする。
    func testCommitStagedFinishesConflictedMerge() async throws {
        try ops.write("cart.txt", "base\n")
        try await ops.commit(message: "最初", paths: ["cart.txt"])
        try await ops.output(["switch", "-q", "-c", "feature/sample"])
        try ops.write("cart.txt", "feature\n")
        try await ops.commit(message: "feature 側", paths: ["cart.txt"])
        try await ops.output(["switch", "-q", "main"])
        try ops.write("cart.txt", "main\n")
        try ops.write("other.txt", "o\n")
        try await ops.commit(message: "main 側", paths: ["cart.txt", "other.txt"])

        do {
            try await ops.output(["merge", "feature/sample"])
            XCTFail("競合するはず")
        } catch {}
        try ops.write("cart.txt", "resolved\n")
        try await ops.add(paths: ["cart.txt"])

        do {
            try await ops.commit(message: "部分", paths: ["cart.txt"], options: CommitOptions())
            XCTFail("マージの途中の部分コミットが通った")
        } catch {
            XCTAssertTrue(error is GitError, "\(error)")
        }
        let hash = try await ops.commitStaged(message: "マージ", options: CommitOptions(signOff: true))
        let parents = try await ops.output(["rev-list", "--parents", "-n", "1", hash])
        XCTAssertEqual(parents.split(separator: " ").count, 3, parents)
        let content = try await ops.output(["show", "HEAD:cart.txt"])
        XCTAssertEqual(content, "resolved")
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, [:])
    }
}
