import XCTest
@testable import TerrapinCore

/// 一時リポジトリで、手元だけで完結する操作（コミット・取り消し・ブランチ・Stash・無視）を確かめる。
final class RepositoryOperationsTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var ops: RepositoryOperations!

    override func setUp() async throws {
        sandbox = try GitSandbox()
        ops = try await sandbox.makeRepository()
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    /// 3 つのファイルを持つ最初のコミットを作る。
    private func commitBase() async throws {
        try ops.write("a.txt", "a1\n")
        try ops.write("b.txt", "b1\n")
        try ops.write("ドキュメント/設計 メモ.md", "c1\n")
        try await ops.commit(message: "最初のコミット", paths: ["a.txt", "b.txt", "ドキュメント/設計 メモ.md"])
    }

    // MARK: - コミット

    func testFirstCommitAddsUntrackedSelection() async throws {
        try ops.write("a.txt", "a1\n")
        try ops.write("残す.txt", "まだコミットしない\n")
        let hash = try await ops.commit(message: "最初のコミット", paths: ["a.txt"])

        let head = try await ops.output(["rev-parse", "HEAD"])
        XCTAssertEqual(hash, head)
        let committed = try await ops.pathsInLastCommit()
        XCTAssertEqual(committed, ["a.txt"])
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["残す.txt": "??"])
    }

    func testCommitsOnlySelectedPaths() async throws {
        try await commitBase()
        try ops.write("a.txt", "a2\n")                       // 選ぶ（未ステージの変更）
        try ops.write("b.txt", "b2\n")                       // 選ばない（ステージ済み）
        try await ops.add(paths: ["b.txt"])
        try ops.write("ドキュメント/設計 メモ.md", "c2\n")      // 選ばない（未ステージ）
        try ops.write("new *file?.txt", "n1\n")              // 選ぶ（未追跡。記号入りの名前）
        try ops.write("other.txt", "o1\n")                   // 選ばない（未追跡）
        try ops.write("new 1file2.txt", "記号を文字どおりに扱わないと巻き込まれる\n")

        try await ops.commit(message: "選んだものだけ", paths: ["a.txt", "new *file?.txt"])

        let committed = try await ops.pathsInLastCommit()
        XCTAssertEqual(committed, ["a.txt", "new *file?.txt"])
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, [
            "b.txt": "M.", "ドキュメント/設計 メモ.md": ".M", "other.txt": "??", "new 1file2.txt": "??",
        ])
        let count = try await ops.commitCount()
        XCTAssertEqual(count, 2)
    }

    func testCommitMessageIsStoredVerbatim() async throws {
        try await commitBase()
        let messages = [
            "-m で始まる件名: 「かぎ括弧」 \"二重\" '一重' $HOME `echo x` \\n %s\n\n本文の 2 行目\n# 見出しのような行\n--amend",
            "--allow-empty",
            "件名だけ（日本語）🐢",
        ]
        for (number, message) in messages.enumerated() {
            try ops.write("a.txt", "変更 \(number)\n")
            try await ops.commit(message: message, paths: ["a.txt"])
            let stored = try await ops.lastCommitMessage()
            XCTAssertEqual(stored, message)
        }
        let recent = try await ops.recentMessages(limit: 3)
        XCTAssertEqual(recent, messages.reversed())
    }

    func testCommitDeletedFiles() async throws {
        try await commitBase()
        try ops.delete("a.txt")                                   // 消しただけ（未ステージ）
        try await ops.output(["rm", "-q", "b.txt"])               // 削除をステージ済み
        try await ops.commit(message: "削除", paths: ["a.txt", "b.txt"])

        let tracked = try await ops.output(["ls-files"])
        XCTAssertEqual(tracked, "ドキュメント/設計 メモ.md")
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, [:])
    }

    func testCommitUntrackedFolderAndAbsolutePath() async throws {
        try await commitBase()
        try ops.write("新機能/一覧.swift", "1\n")
        try ops.write("新機能/詳細/画面.swift", "2\n")
        try ops.write("a.txt", "a2\n")
        try await ops.commit(message: "フォルダごと", paths: ["新機能/", ops.root + "/a.txt"])

        let committed = try await ops.pathsInLastCommit()
        XCTAssertEqual(committed, ["新機能/一覧.swift", "新機能/詳細/画面.swift", "a.txt"])
    }

    func testAmendAddsFileAndReplacesMessage() async throws {
        try await commitBase()
        try ops.write("a.txt", "a2\n")
        try ops.write("b.txt", "b2\n")
        try await ops.add(paths: ["b.txt"])
        try await ops.commit(message: "書き直した\nメッセージ", paths: ["a.txt"], amend: true)

        let count = try await ops.commitCount()
        XCTAssertEqual(count, 1)
        let message = try await ops.lastCommitMessage()
        XCTAssertEqual(message, "書き直した\nメッセージ")
        let content = try await ops.output(["show", "HEAD:a.txt"])
        XCTAssertEqual(content, "a2")
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["b.txt": "M."], "選んでいないステージ済みの変更は残る")
    }

    func testAmendMessageOnly() async throws {
        try await commitBase()
        try ops.write("b.txt", "b2\n")
        try await ops.add(paths: ["b.txt"])
        let before = try await ops.output(["rev-parse", "HEAD^{tree}"])
        try await ops.commit(message: "メッセージだけ直す", paths: [], amend: true)

        let after = try await ops.output(["rev-parse", "HEAD^{tree}"])
        XCTAssertEqual(after, before)
        let message = try await ops.lastCommitMessage()
        XCTAssertEqual(message, "メッセージだけ直す")
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["b.txt": "M."])
    }

    func testCommitWithoutSelectionIsRejected() async throws {
        try await commitBase()
        try ops.write("a.txt", "a2\n")
        try await ops.add(paths: ["a.txt"])
        let error = await expectError { try await ops.commit(message: "何も選んでいない", paths: []) }
        XCTAssertEqual(error as? RepositoryOperationError, .noPathsSelected)
        let count = try await ops.commitCount()
        XCTAssertEqual(count, 1)
    }

    func testEmptyMessageFailsWithGitError() async throws {
        try await commitBase()
        try ops.write("a.txt", "a2\n")
        let error = await expectError { try await ops.commit(message: "  \n", paths: ["a.txt"]) }
        XCTAssertNotEqual((error as? GitError)?.exitCode, 0)
        XCTAssertNotNil(error as? GitError)
    }

    func testMessagesInRepositoryWithoutCommits() async throws {
        let last = try await ops.lastCommitMessage()
        XCTAssertNil(last)
        let recent = try await ops.recentMessages(limit: 10)
        XCTAssertEqual(recent, [])
    }

    func testRecentMessagesDropsDuplicates() async throws {
        try await commitBase()
        for (number, message) in ["修正", "修正", "追加"].enumerated() {
            try ops.write("a.txt", "\(number)\n")
            try await ops.commit(message: message, paths: ["a.txt"])
        }
        let recent = try await ops.recentMessages(limit: 10)
        XCTAssertEqual(recent, ["追加", "修正", "最初のコミット"])
        let limited = try await ops.recentMessages(limit: 1)
        XCTAssertEqual(limited, ["追加"])
    }

    // MARK: - ステージ

    func testAddAndUnstage() async throws {
        try await commitBase()
        try ops.write("a.txt", "a2\n")
        try ops.write(":(top)記号.txt", "n\n")
        try ops.delete("b.txt")
        try await ops.add(paths: ["a.txt", ":(top)記号.txt", "b.txt"])
        var codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["a.txt": "M.", ":(top)記号.txt": "A.", "b.txt": "D."])

        try await ops.unstage(paths: ["a.txt", ":(top)記号.txt"])
        codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["a.txt": ".M", ":(top)記号.txt": "??", "b.txt": "D."])
        XCTAssertEqual(try ops.read("a.txt"), "a2\n")

        try await ops.add(paths: [])   // 空なら何もしない（全部を対象にしない）
        codes = try await ops.statusCodes()
        XCTAssertEqual(codes["a.txt"], ".M")
    }

    func testAddUntrackedFolderSkipsIgnoredFilesInside() async throws {
        try await commitBase()
        try ops.write(".gitignore", "*.log\n")
        try ops.write("Sources/Payment/Cart.swift", "c\n")
        try ops.write("Sources/Payment/内訳 表示.swift", "d\n")
        try ops.write("Sources/Payment/trace.log", "t\n")

        let ignored = try await ops.ignoredPaths(["Sources/Payment"])
        XCTAssertEqual(ignored, [], "フォルダ自体は無視されていない")
        try await ops.add(paths: ["Sources/Payment"])
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes["Sources/Payment/Cart.swift"], "A.")
        XCTAssertEqual(codes["Sources/Payment/内訳 表示.swift"], "A.")
        XCTAssertNil(codes["Sources/Payment/trace.log"], "中の無視されたファイルは追加されない")
    }

    func testIgnoredFileIsRefusedUnlessForced() async throws {
        try await commitBase()
        try ops.write(".gitignore", "*.log\nbuild/\n")
        try ops.write("debug 記録.log", "d\n")
        try ops.write("build/out.bin", "b\n")
        try ops.write("a.txt", "a2\n")

        let ignored = try await ops.ignoredPaths(["a.txt", "debug 記録.log", "build", ".gitignore"])
        XCTAssertEqual(ignored, ["debug 記録.log", "build"])
        let none = try await ops.ignoredPaths(["a.txt"])
        XCTAssertEqual(none, [])

        let error = await expectError { try await ops.add(paths: ["debug 記録.log"]) }
        XCTAssertNotNil(error as? GitError, "無視されたファイルは -f なしでは git が断る")
        var codes = try await ops.statusCodes()
        XCTAssertNil(codes["debug 記録.log"])

        try await ops.add(paths: ["debug 記録.log"], force: true)
        codes = try await ops.statusCodes()
        XCTAssertEqual(codes["debug 記録.log"], "A.")
        // 追跡されたものは、規則に当たっていても無視されたものとは見なされない。
        let afterAdd = try await ops.ignoredPaths(["debug 記録.log"])
        XCTAssertEqual(afterAdd, [])
    }

    func testAddExceptIgnoredAddsTheRestAndReportsIgnored() async throws {
        try await commitBase()
        try ops.write(".gitignore", "*.log\n")
        try ops.write("a.txt", "a2\n")
        try ops.write("記録 デバッグ.log", "d\n")
        // Finder から届くパスは分解された形（NFD）のことがある。
        let decomposed = "記録 デバッグ.log".decomposedStringWithCanonicalMapping
        let ignored = try await ops.addExceptIgnored(paths: ["a.txt", decomposed])
        XCTAssertEqual(ignored, ["記録 デバッグ.log"])
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes["a.txt"], "M.")
        XCTAssertNil(codes["記録 デバッグ.log"])
        let none = try await ops.addExceptIgnored(paths: ["b.txt"])
        XCTAssertEqual(none, [])
    }

    func testUnstageBeforeFirstCommit() async throws {
        try ops.write("a.txt", "a1\n")
        try await ops.add(paths: ["a.txt"])
        try await ops.unstage(paths: ["a.txt"])
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["a.txt": "??"])
    }

    // MARK: - 取り消し

    func testRevertRestoresCommittedState() async throws {
        try await commitBase()
        try ops.write("extra.txt", "e1\n")
        try await ops.commit(message: "追加", paths: ["extra.txt"])

        try ops.write("a.txt", "a2\n")                               // 未ステージの変更
        try ops.write("b.txt", "b2\n")                               // ステージ済みの変更＋さらに変更
        try await ops.add(paths: ["b.txt"])
        try ops.write("b.txt", "b3\n")
        try ops.delete("ドキュメント/設計 メモ.md")                     // 消しただけ
        try await ops.output(["rm", "-q", "extra.txt"])              // 削除をステージ済み
        try ops.write("メモ.txt", "未追跡\n")

        try await ops.revert(paths: ["a.txt", "b.txt", "ドキュメント", "extra.txt"])

        XCTAssertEqual(try ops.read("a.txt"), "a1\n")
        XCTAssertEqual(try ops.read("b.txt"), "b1\n")
        XCTAssertEqual(try ops.read("ドキュメント/設計 メモ.md"), "c1\n")
        XCTAssertEqual(try ops.read("extra.txt"), "e1\n")
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["メモ.txt": "??"])
    }

    func testRevertKeepsNewlyAddedFileOnDisk() async throws {
        try await commitBase()
        try ops.write("新規.txt", "書きかけ\n")
        try await ops.add(paths: ["新規.txt"])
        try await ops.revert(paths: ["新規.txt"])

        XCTAssertEqual(try ops.read("新規.txt"), "書きかけ\n", "追加しただけのファイルは消さない")
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["新規.txt": "??"])
    }

    func testRevertRejectsUntrackedAndChangesNothing() async throws {
        try await commitBase()
        try ops.write("a.txt", "a2\n")
        try ops.write("メモ.txt", "未追跡\n")
        try ops.write("下書き/案.txt", "未追跡フォルダ\n")

        let error = await expectError { try await ops.revert(paths: ["a.txt", "メモ.txt", "下書き"]) }
        XCTAssertEqual(error as? RepositoryOperationError, .untrackedPathsCannotBeReverted(["メモ.txt", "下書き"]))
        XCTAssertEqual(try ops.read("a.txt"), "a2\n", "一部だけ取り消したりしない")
        XCTAssertEqual(try ops.read("メモ.txt"), "未追跡\n")
        XCTAssertTrue(ops.exists("下書き/案.txt"))
    }

    func testRevertFolderLeavesUntrackedFilesInside() async throws {
        try await commitBase()
        try ops.write("ドキュメント/設計 メモ.md", "c2\n")
        try ops.write("ドキュメント/下書き.md", "未追跡\n")
        try await ops.revert(paths: ["ドキュメント"])

        XCTAssertEqual(try ops.read("ドキュメント/設計 メモ.md"), "c1\n")
        XCTAssertEqual(try ops.read("ドキュメント/下書き.md"), "未追跡\n")
    }

    func testRevertRename() async throws {
        try await commitBase()
        try await ops.output(["mv", "a.txt", "renamed.txt"])
        try await ops.revert(paths: ["renamed.txt"])

        XCTAssertEqual(try ops.read("a.txt"), "a1\n")
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["renamed.txt": "??"], "新しい名前のファイルは未追跡として残す")
    }

    func testRevertUnknownPathFails() async throws {
        try await commitBase()
        let error = await expectError { try await ops.revert(paths: ["存在しない.txt"]) }
        let gitError = try XCTUnwrap(error as? GitError)
        XCTAssertNotEqual(gitError.exitCode, 0)
        XCTAssertFalse(gitError.stderr.isEmpty)
    }

    func testRevertConflictedFile() async throws {
        try await commitBase()
        try await ops.createBranch(name: "feature/cart-badge", switchTo: true)
        try ops.write("a.txt", "feature\n")
        try await ops.commit(message: "feature", paths: ["a.txt"])
        try await ops.switchBranch(name: "main")
        try ops.write("a.txt", "main\n")
        try await ops.commit(message: "main", paths: ["a.txt"])
        _ = await expectError("競合するはず") { try await ops.output(["merge", "feature/cart-badge"]) }

        try await ops.revert(paths: ["a.txt"])
        XCTAssertEqual(try ops.read("a.txt"), "main\n")
    }

    // MARK: - ブランチ

    func testCreateAndSwitchBranch() async throws {
        try await commitBase()
        try await ops.createBranch(name: "feature/一覧")
        var current = try await ops.output(["branch", "--show-current"])
        XCTAssertEqual(current, "main", "作っただけでは切り替わらない")

        try await ops.switchBranch(name: "feature/一覧")
        current = try await ops.output(["branch", "--show-current"])
        XCTAssertEqual(current, "feature/一覧")
        try ops.write("a.txt", "a2\n")
        try await ops.commit(message: "ブランチ側", paths: ["a.txt"])

        try await ops.createBranch(name: "hotfix/from-main", from: "main", switchTo: true)
        current = try await ops.output(["branch", "--show-current"])
        XCTAssertEqual(current, "hotfix/from-main")
        XCTAssertEqual(try ops.read("a.txt"), "a1\n", "起点に指定した main の内容になる")
    }

    func testSwitchFailsWhenLocalChangesWouldBeOverwritten() async throws {
        try await commitBase()
        try await ops.createBranch(name: "feature/cart-badge", switchTo: true)
        try ops.write("a.txt", "feature\n")
        try await ops.commit(message: "feature", paths: ["a.txt"])
        try await ops.switchBranch(name: "main")
        try ops.write("a.txt", "未コミットの変更\n")

        let error = await expectError { try await ops.switchBranch(name: "feature/cart-badge") }
        let gitError = try XCTUnwrap(error as? GitError)
        XCTAssertNotEqual(gitError.exitCode, 0)
        XCTAssertFalse(gitError.stderr.isEmpty)
        XCTAssertTrue(gitError.arguments.contains("switch"))
        let current = try await ops.output(["branch", "--show-current"])
        XCTAssertEqual(current, "main")
        XCTAssertEqual(try ops.read("a.txt"), "未コミットの変更\n")
    }

    func testBranchNamesThatLookLikeOptionsAreRejected() async throws {
        try await commitBase()
        for name in ["", "-D", "--force"] {
            let switchError = await expectError { try await ops.switchBranch(name: name) }
            XCTAssertEqual(switchError as? RepositoryOperationError, .invalidArgument(name))
            let createError = await expectError { try await ops.createBranch(name: name) }
            XCTAssertEqual(createError as? RepositoryOperationError, .invalidArgument(name))
        }
        let error = await expectError { try await ops.switchBranch(name: "存在しないブランチ") }
        XCTAssertNotNil(error as? GitError)
    }

    // MARK: - Stash

    func testStashSaveListApplyDropPop() async throws {
        try await commitBase()
        let nothing = try await ops.stashSave(message: "空", includeUntracked: true)
        XCTAssertFalse(nothing, "退避するものが無い")
        let empty = try await ops.stashList()
        XCTAssertEqual(empty, [])

        try ops.write("a.txt", "退避 1\n")
        try ops.write("未追跡.txt", "u\n")
        let first = try await ops.stashSave(message: "1 つ目: バッジの調整", includeUntracked: true)
        XCTAssertTrue(first)
        XCTAssertEqual(try ops.read("a.txt"), "a1\n")
        XCTAssertFalse(ops.exists("未追跡.txt"), "未追跡も退避される")

        try ops.write("b.txt", "退避 2\n")
        try ops.write("残る.txt", "u\n")
        let second = try await ops.stashSave(message: nil, includeUntracked: false)
        XCTAssertTrue(second)
        XCTAssertTrue(ops.exists("残る.txt"), "未追跡を含めない指定")
        try ops.delete("残る.txt")

        let list = try await ops.stashList()
        XCTAssertEqual(list.map(\.index), [0, 1])
        XCTAssertTrue(list[1].message.hasSuffix("1 つ目: バッジの調整"), list[1].message)
        XCTAssertFalse(list[0].message.isEmpty)
        for entry in list {
            XCTAssertLessThan(abs(entry.date.timeIntervalSinceNow), 300)
            XCTAssertEqual(entry.hash.count, 40)
        }

        try await ops.stashApply(index: 1)
        XCTAssertEqual(try ops.read("a.txt"), "退避 1\n")
        XCTAssertTrue(ops.exists("未追跡.txt"))
        var count = try await ops.stashList().count
        XCTAssertEqual(count, 2, "apply では消えない")

        try await ops.revert(paths: ["a.txt"])
        try ops.delete("未追跡.txt")
        try await ops.stashDrop(index: 1)
        let remaining = try await ops.stashList()
        XCTAssertEqual(remaining.map(\.hash), [list[0].hash])

        try await ops.stashPop(index: 0)
        XCTAssertEqual(try ops.read("b.txt"), "退避 2\n")
        count = try await ops.stashList().count
        XCTAssertEqual(count, 0)
    }

    // MARK: - Stash をパッチとして保存（Issue #83）

    func testStashPatchArguments() throws {
        XCTAssertEqual(try RepositoryOperations.stashPatchArguments(index: 2), [
            "stash", "show", "--include-untracked", "-p", "--binary", "--no-color", "--no-ext-diff", "--no-textconv",
            "--src-prefix=a/", "--dst-prefix=b/", "stash@{2}",
        ])
        XCTAssertThrowsError(try RepositoryOperations.stashPatchArguments(index: -1))
    }

    /// 退避のパッチには、変更・索引に載せた新しいファイル・未追跡のファイル・バイナリが全部入り、
    /// きれいな作業ツリーに `git apply` で当て直すと、退避する前と同じ中身になる。保存しても退避は一覧に残る。
    func testStashPatchRestoresEverythingIncludingUntrackedAndBinary() async throws {
        try await commitBase()
        let binary = Data([0x00, 0x01, 0x02, 0xFF, 0xFE, 0x00, 0x10])
        try ops.write("a.txt", "退避する変更\n")
        try ops.write("staged new.txt", "索引に載せた新しいファイル\n")
        try await ops.add(paths: ["staged new.txt"])
        try ops.write("ドキュメント/未追跡 メモ.md", "未追跡\n")
        try binary.write(to: URL(fileURLWithPath: ops.root + "/image.bin"))
        let saved = try await ops.stashSave(message: "決済の途中", includeUntracked: true)
        XCTAssertTrue(saved)
        let clean = try await ops.statusCodes()
        XCTAssertEqual(clean, [:])

        let patch = try await ops.stashPatch(index: 0)
        let text = String(decoding: patch, as: UTF8.self)
        XCTAssertTrue(text.contains("diff --git a/a.txt b/a.txt"), text)
        XCTAssertTrue(text.contains("GIT binary patch"), "バイナリの中身も入る")
        let count = try await ops.stashList().count
        XCTAssertEqual(count, 1, "読むだけで、退避は残る")
        let stillClean = try await ops.statusCodes()
        XCTAssertEqual(stillClean, [:], "作業ツリーも変えない")

        let file = sandbox.path("stash-0.patch")
        try patch.write(to: URL(fileURLWithPath: file))
        let service = PatchService(runner: sandbox.runner(adding: [:]))
        let check = try await service.check(root: ops.root, patchFile: file)
        XCTAssertEqual(check, PatchCheckResult(canApply: true, message: ""))
        try await service.apply(root: ops.root, patchFile: file)
        XCTAssertEqual(try ops.read("a.txt"), "退避する変更\n")
        XCTAssertEqual(try ops.read("staged new.txt"), "索引に載せた新しいファイル\n")
        XCTAssertEqual(try ops.read("ドキュメント/未追跡 メモ.md"), "未追跡\n")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: ops.root + "/image.bin")), binary)
    }

    /// 未追跡を含まない退避でも同じ引数で作れる。利用者の設定（接頭辞なし・色を常に付ける）があっても、当て直せる形になる。
    func testStashPatchIgnoresUserDiffSettings() async throws {
        try await commitBase()
        _ = try await ops.output(["config", "diff.noprefix", "true"])
        _ = try await ops.output(["config", "color.ui", "always"])
        _ = try await ops.output(["config", "stash.showStat", "true"])
        try ops.write("b.txt", "退避 2\n")
        let saved = try await ops.stashSave(message: nil, includeUntracked: false)
        XCTAssertTrue(saved)

        let text = String(decoding: try await ops.stashPatch(), as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("diff --git a/b.txt b/b.txt\n"), text)
        XCTAssertFalse(text.contains("\u{1B}["), "色の制御文字が入らない")
        XCTAssertFalse(text.contains(" | "), "統計の行は入らない")
        let file = sandbox.path("stash.patch")
        try Data(text.utf8).write(to: URL(fileURLWithPath: file))
        try await PatchService(runner: sandbox.runner(adding: [:])).apply(root: ops.root, patchFile: file)
        XCTAssertEqual(try ops.read("b.txt"), "退避 2\n")
    }

    func testStashPatchOfMissingEntryFails() async throws {
        try await commitBase()
        let error = await expectError { _ = try await self.ops.stashPatch(index: 3) }
        XCTAssertTrue(error is GitError, String(describing: error))
    }

    /// 選んだパスだけを退避する。記号入りの名前も文字どおりに扱い、ほかの変更は手元に残す。
    /// 未追跡のものしか無いパスは、未追跡も含める指定が無ければ何もせずに断り、指定があれば選んだ未追跡だけを退避する。
    func testStashSaveOnlySelectedPaths() async throws {
        try await commitBase()
        try ops.write("x*.txt", "x1\n")
        try ops.write("xy.txt", "y1\n")
        try await ops.commit(message: "記号入りの名前", paths: ["x*.txt", "xy.txt"])
        try ops.write("a.txt", "a2\n")
        try ops.write("b.txt", "b2\n")
        try ops.write("ドキュメント/設計 メモ.md", "c2\n")
        try ops.write("x*.txt", "x2\n")
        try ops.write("xy.txt", "y2\n")       // `x*.txt` をパターンとして読むと巻き込まれる
        try ops.write("未追跡.txt", "u\n")
        try ops.write("下書き/メモ.txt", "u\n")

        let saved = try await ops.stashSave(message: "選んだものだけ", paths: ["a.txt", "x*.txt", "ドキュメント"])
        XCTAssertTrue(saved)
        let stashed = try await ops.output(["stash", "show", "--name-only", "stash@{0}"])
        XCTAssertEqual(stashed.split(separator: "\n").map(String.init).sorted(), ["a.txt", "x*.txt", "ドキュメント/設計 メモ.md"])
        var codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["b.txt": ".M", "xy.txt": ".M", "未追跡.txt": "??", "下書き/メモ.txt": "??"])
        XCTAssertEqual(try ops.read("a.txt"), "a1\n")

        // 未追跡のものしか無いパス（ファイルとフォルダ）は、未追跡を含めないと断る。何も退避しない。
        let error = await expectError { try await ops.stashSave(paths: ["b.txt", "未追跡.txt", "下書き"]) }
        XCTAssertEqual(error as? RepositoryOperationError, .untrackedPathsNeedIncludeUntracked(["未追跡.txt", "下書き"]))
        var count = try await ops.stashList().count
        XCTAssertEqual(count, 1)

        // 未追跡も含めると、選んだ未追跡だけが退避される（下書き/ は残る）。
        let withUntracked = try await ops.stashSave(includeUntracked: true, paths: ["b.txt", "未追跡.txt"])
        XCTAssertTrue(withUntracked)
        codes = try await ops.statusCodes()
        XCTAssertEqual(codes, ["xy.txt": ".M", "下書き/メモ.txt": "??"])
        count = try await ops.stashList().count
        XCTAssertEqual(count, 2)

        // 変更の無いファイルだけを選んだときは、何も退避しない。
        let nothing = try await ops.stashSave(paths: ["a.txt"])
        XCTAssertFalse(nothing)

        try await ops.stashPop(index: 1)
        XCTAssertEqual(try ops.read("a.txt"), "a2\n")
        XCTAssertEqual(try ops.read("x*.txt"), "x2\n")
    }

    func testStashPopConflictKeepsStash() async throws {
        try await commitBase()
        try ops.write("a.txt", "退避した内容\n")
        try await ops.stashSave(message: "ぶつかる", includeUntracked: false)
        try ops.write("a.txt", "先にコミットした内容\n")
        try await ops.commit(message: "先に変更", paths: ["a.txt"])

        let error = await expectError { try await ops.stashPop(index: 0) }
        XCTAssertNotNil(error as? GitError)
        let count = try await ops.stashList().count
        XCTAssertEqual(count, 1, "失敗したら退避は残る")

        let invalid = await expectError { try await ops.stashDrop(index: -1) }
        XCTAssertEqual(invalid as? RepositoryOperationError, .invalidArgument("-1"))
    }

    func testParseStashList() {
        let data = Data("aaaa\u{1f}1700000000\u{1f}On main: 作業: 途中\u{0}bbbb\u{1f}1600000000\u{1f}WIP on main: 1a2b3c4 件名\u{0}".utf8)
        XCTAssertEqual(RepositoryOperations.parseStashList(data), [
            StashEntry(index: 0, message: "On main: 作業: 途中", date: Date(timeIntervalSince1970: 1_700_000_000), hash: "aaaa"),
            StashEntry(index: 1, message: "WIP on main: 1a2b3c4 件名", date: Date(timeIntervalSince1970: 1_600_000_000), hash: "bbbb"),
        ])
        XCTAssertEqual(RepositoryOperations.parseStashList(Data()), [])
    }

    // MARK: - 無視

    func testAddToGitignoreCreatesFile() async throws {
        let added = try await ops.addToGitignore(pattern: "build/")
        XCTAssertTrue(added)
        XCTAssertEqual(try ops.read(".gitignore"), "build/\n")
    }

    func testAddToGitignoreAppendsAfterMissingNewline() async throws {
        try ops.write(".gitignore", "# 生成物\n*.log")
        let added = try await ops.addToGitignore(pattern: " /下書き メモ.txt ")
        XCTAssertTrue(added)
        XCTAssertEqual(try ops.read(".gitignore"), "# 生成物\n*.log\n/下書き メモ.txt\n")

        try ops.write("下書き メモ.txt", "x\n")
        try ops.write("debug.log", "x\n")
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, [".gitignore": "??"], "足したパターンが効いている")
    }

    func testAddToGitignoreSkipsDuplicate() async throws {
        try ops.write(".gitignore", "build/\n*.log\n")
        for pattern in ["build/", "*.log"] {
            let added = try await ops.addToGitignore(pattern: pattern)
            XCTAssertFalse(added)
        }
        XCTAssertEqual(try ops.read(".gitignore"), "build/\n*.log\n")

        let similar = try await ops.addToGitignore(pattern: "build")   // 似ているが別の行
        XCTAssertTrue(similar)
        XCTAssertEqual(try ops.read(".gitignore"), "build/\n*.log\nbuild\n")
    }

    func testAddToGitignoreRejectsUnusablePattern() async throws {
        for pattern in ["", "   ", "a\nb"] {
            let error = await expectError { try await ops.addToGitignore(pattern: pattern) }
            XCTAssertEqual(error as? RepositoryOperationError, .invalidArgument(pattern))
        }
        XCTAssertFalse(ops.exists(".gitignore"))
    }

    func testGitignoreAddition() {
        func addition(_ pattern: String, _ existing: String) -> String? {
            RepositoryOperations.gitignoreAddition(pattern: pattern, existing: Data(existing.utf8)).map {
                String(decoding: $0, as: UTF8.self)
            }
        }
        XCTAssertEqual(addition("build/", ""), "build/\n")
        XCTAssertEqual(addition("build/", "*.log\n"), "build/\n")
        XCTAssertEqual(addition("build/", "*.log"), "\nbuild/\n")
        XCTAssertNil(addition("build/", "build/"))
        XCTAssertNil(addition("build/", "a\nbuild/\nb\n"))
        XCTAssertEqual(addition("build/", "a\r\nb\r\n"), "build/\r\n", "改行の種類を既存に合わせる")
        XCTAssertEqual(addition("build/", "a\r\nb"), "\r\nbuild/\r\n")
        XCTAssertNil(addition("build/", "a\r\nbuild/\r\n"))
    }

    // MARK: - 作成

    func testInitRepository() async throws {
        let folder = sandbox.path("新しい 置き場")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let created = try await RepositoryOperations.initRepository(at: folder, runner: sandbox.runner)
        XCTAssertEqual(created.root, folder)
        XCTAssertTrue(created.exists(".git"))

        try created.write("README.md", "hello\n")
        try await created.commit(message: "最初", paths: ["README.md"])
        let count = try await created.commitCount()
        XCTAssertEqual(count, 1)
    }

    func testInitInsideRepositoryIsRejected() async throws {
        try ops.write("Sources/Cart/CartView.swift", "v1\n")
        for folder in [ops.root, ops.root + "/Sources/Cart"] {
            let error = await expectError { try await RepositoryOperations.initRepository(at: folder, runner: sandbox.runner) }
            XCTAssertEqual(error as? RepositoryOperationError, .alreadyInsideRepository(ops.root))
        }
        XCTAssertFalse(ops.exists("Sources/Cart/.git"))

        let bare = try await sandbox.makeBareRepository()
        let error = await expectError { try await RepositoryOperations.initRepository(at: bare, runner: sandbox.runner) }
        XCTAssertEqual(error as? RepositoryOperationError, .alreadyInsideRepository(bare))
    }

    // MARK: - 内部の判定

    func testSelectionsCovering() {
        let selected: Set<String> = ["docs", "docs/guide/intro.md", "src"]
        XCTAssertEqual(RepositoryOperations.selections(covering: "docs/guide/intro.md", in: selected), ["docs", "docs/guide/intro.md"])
        XCTAssertEqual(RepositoryOperations.selections(covering: "docs2/a.md", in: selected), [])
        XCTAssertEqual(RepositoryOperations.selections(covering: "src", in: selected), ["src"])
    }

    func testExistsInHead() {
        func entry(_ xy: String, conflict: Bool = false, original: String? = nil) -> StatusEntry {
            StatusEntry(path: "p", state: conflict ? .conflict : .modified, xy: xy, originalPath: original)
        }
        XCTAssertTrue(RepositoryOperations.existsInHead(entry(".M")))
        XCTAssertTrue(RepositoryOperations.existsInHead(entry("D.")))
        XCTAssertFalse(RepositoryOperations.existsInHead(entry("A.")))
        XCTAssertFalse(RepositoryOperations.existsInHead(entry("AM")))
        XCTAssertFalse(RepositoryOperations.existsInHead(entry(".A")))
        XCTAssertFalse(RepositoryOperations.existsInHead(entry("R.", original: "old")))
        XCTAssertTrue(RepositoryOperations.existsInHead(entry("UU", conflict: true)))
        XCTAssertTrue(RepositoryOperations.existsInHead(entry("AA", conflict: true)))
        XCTAssertTrue(RepositoryOperations.existsInHead(entry("UD", conflict: true)))
        XCTAssertFalse(RepositoryOperations.existsInHead(entry("UA", conflict: true)))
        XCTAssertFalse(RepositoryOperations.existsInHead(entry("DU", conflict: true)))
        XCTAssertFalse(RepositoryOperations.existsInHead(entry("DD", conflict: true)))
    }
}
