import XCTest
@testable import TerrapinCore

/// 履歴の操作まわりの、固定文字列を読む部分と引数の組み立てのテスト。名前はすべて架空。
final class HistoryParserTests: XCTestCase {
    private let hashA = String(repeating: "a", count: 40)
    private let hashB = String(repeating: "b", count: 40)
    private let hashC = String(repeating: "c", count: 40)

    // MARK: - Reflog

    func testParseReflog() throws {
        let text = "reset: moving to HEAD~1\0\(hashA)\0HEAD@{1700000120}\0"
            + "\0\(hashB)\0HEAD@{1700000060}\0"   // 説明が空の記録
            + "commit (initial): sample-shop\0\(hashC)\0HEAD@{1700000000}\0"
        let entries = try HistoryOperations.parseReflog(Data(text.utf8))
        XCTAssertEqual(entries, [
            .init(hash: hashA, selector: "HEAD@{0}", date: Date(timeIntervalSince1970: 1_700_000_120), message: "reset: moving to HEAD~1"),
            .init(hash: hashB, selector: "HEAD@{1}", date: Date(timeIntervalSince1970: 1_700_000_060), message: ""),
            .init(hash: hashC, selector: "HEAD@{2}", date: Date(timeIntervalSince1970: 1_700_000_000), message: "commit (initial): sample-shop"),
        ])
    }

    func testParseReflogKeepsBranchNameWithBraces() throws {
        let text = "checkout: moving from main to feature/{cart}@badge\0\(hashA)\0feature/{cart}@badge@{1700000000}"
        let entries = try HistoryOperations.parseReflog(Data(text.utf8))
        XCTAssertEqual(entries.first?.selector, "feature/{cart}@badge@{0}")
    }

    func testParseReflogEmptyAndBroken() throws {
        XCTAssertEqual(try HistoryOperations.parseReflog(Data()), [])
        XCTAssertThrowsError(try HistoryOperations.parseReflog(Data("commit: x\0\(hashA)\0".utf8)))
        XCTAssertThrowsError(try HistoryOperations.parseReflog(Data("commit: x\0\(hashA)\0HEAD@{yesterday}".utf8)))
        XCTAssertThrowsError(try HistoryOperations.parseReflog(Data("commit: x\0not-a-hash\0HEAD@{1}".utf8)))
    }

    func testReflogArguments() {
        XCTAssertEqual(
            HistoryOperations.reflogArguments(ref: "main", limit: 5),
            ["log", "--walk-reflogs", "-z", "--date=unix", "--format=%gs%x00%H%x00%gd", "--max-count=5", "--end-of-options", "main", "--"]
        )
    }

    // MARK: - タグ

    func testParseTags() throws {
        let signature = "-----BEGIN PGP SIGNATURE-----\nAAAA\n-----END PGP SIGNATURE-----\n"
        let text =
            // 軽量タグ（contents はコミットのメッセージだが使わない）
            "refs/tags/v0.1.0\0commit\0\(hashA)\0\0\0\0\0first\n\0\0\n"
            // 注釈つきタグ
            + "refs/tags/v0.2.0\0tag\0\(hashB)\0\(hashA)\0Test User\0<test@example.invalid>\01700000000\0"
            + "2 番目の公開\n\n本文の行\n\0\0\n"
            // 署名つきタグ（署名の部分は除く）
            + "refs/tags/v1.0.0\0tag\0\(hashC)\0\(hashA)\0Test User\0<test@example.invalid>\01700000060\0"
            + "署名つき\n" + signature + "\0" + signature + "\0\n"
        let tags = try HistoryOperations.parseTags(Data(text.utf8))
        XCTAssertEqual(tags, [
            .init(name: "v0.1.0", targetHash: hashA, isAnnotated: false),
            .init(
                name: "v0.2.0", targetHash: hashA, isAnnotated: true, message: "2 番目の公開\n\n本文の行",
                taggerName: "Test User", taggerEmail: "test@example.invalid", date: Date(timeIntervalSince1970: 1_700_000_000)
            ),
            .init(
                name: "v1.0.0", targetHash: hashA, isAnnotated: true, message: "署名つき",
                taggerName: "Test User", taggerEmail: "test@example.invalid", date: Date(timeIntervalSince1970: 1_700_000_060)
            ),
        ])
    }

    func testParseTagsEmptyAndBroken() throws {
        XCTAssertEqual(try HistoryOperations.parseTags(Data()), [])
        XCTAssertThrowsError(try HistoryOperations.parseTags(Data("refs/tags/v1\0commit\0".utf8)))
        XCTAssertThrowsError(try HistoryOperations.parseTags(Data("refs/heads/main\0commit\0\(hashA)\0\0\0\0\0x\0\0\n".utf8)))
    }

    func testCreateTagArguments() {
        XCTAssertEqual(
            HistoryOperations.createTagArguments(name: "v1.0.0", target: "HEAD", kind: .lightweight),
            ["tag", "--no-sign", "--end-of-options", "v1.0.0", "HEAD"]
        )
        XCTAssertEqual(
            HistoryOperations.createTagArguments(name: "v1.0.0", target: "main", kind: .annotated(message: "公開")),
            ["tag", "-a", "--no-sign", "-m", "公開", "--end-of-options", "v1.0.0", "main"]
        )
        XCTAssertEqual(
            HistoryOperations.createTagArguments(name: "v1.0.0", target: "HEAD", kind: .signed(message: "署名", keyID: nil)),
            ["tag", "-s", "-m", "署名", "--end-of-options", "v1.0.0", "HEAD"]
        )
        XCTAssertEqual(
            HistoryOperations.createTagArguments(
                name: "-v1", target: "HEAD", kind: .signed(message: "-m で始まる文", keyID: "0123ABCD")
            ),
            ["tag", "--local-user=0123ABCD", "-m", "-m で始まる文", "--end-of-options", "-v1", "HEAD"]
        )
    }

    // MARK: - リモート

    func testParseRemotes() throws {
        let text = "remote.origin.url\nhttps://git.example.invalid/sample-shop.git\0"
            + "remote.origin.pushurl\nssh://git.example.invalid/sample-shop.git\0"
            + "remote.mirror.backup.url\n/srv/sample shop.git\0"
            + "remote.mirror.backup.url\n/srv/second.git\0"     // 2 つ目の url は使わない
            + "remote.pushonly.pushurl\nssh://git.example.invalid/x.git\0"   // url の無いリモートは含めない
        let remotes = try HistoryOperations.parseRemotes(Data(text.utf8))
        XCTAssertEqual(remotes, [
            .init(name: "origin", fetchURL: "https://git.example.invalid/sample-shop.git", pushURL: "ssh://git.example.invalid/sample-shop.git"),
            .init(name: "mirror.backup", fetchURL: "/srv/sample shop.git", pushURL: "/srv/sample shop.git"),
        ])
    }

    func testParseRemotesBroken() {
        XCTAssertThrowsError(try HistoryOperations.parseRemotes(Data("remote.origin.url\0".utf8)))
        XCTAssertThrowsError(try HistoryOperations.parseRemotes(Data("branch.main.remote\norigin\0".utf8)))
    }

    // MARK: - 引数と指示の組み立て

    func testMergeArguments() {
        XCTAssertEqual(
            HistoryOperations.mergeArguments(ref: "feature/cart-badge", options: .init()),
            ["merge", "--no-edit", "--ff", "--end-of-options", "feature/cart-badge"]
        )
        XCTAssertEqual(
            HistoryOperations.mergeArguments(
                ref: "feature/cart-badge", options: .init(fastForward: .never, squash: true, noCommit: true, message: "取り込む")
            ),
            ["merge", "--no-edit", "--no-ff", "--squash", "--no-commit", "-m", "取り込む", "--end-of-options", "feature/cart-badge"]
        )
        XCTAssertEqual(
            HistoryOperations.mergeArguments(ref: "main", options: .init(fastForward: .only)),
            ["merge", "--no-edit", "--ff-only", "--end-of-options", "main"]
        )
    }

    func testRebaseArguments() {
        XCTAssertEqual(
            HistoryOperations.rebaseArguments(onto: nil, upstream: "main", options: .init()),
            ["rebase", "--no-autosquash", "--end-of-options", "main"]
        )
        XCTAssertEqual(
            HistoryOperations.rebaseArguments(onto: "release/sample-shop", upstream: "main", options: .init(autosquash: true, rebaseMerges: true)),
            ["rebase", "--interactive", "--autosquash", "--rebase-merges", "--onto", "release/sample-shop", "--end-of-options", "main"]
        )
    }

    /// `--update-refs` は指定したときだけ付く（nil は何も付けない。2.38 より前の git に渡さないため）。
    func testRebaseArgumentsUpdateRefs() {
        XCTAssertEqual(
            HistoryOperations.rebaseArguments(onto: nil, upstream: "main", options: .init(updateRefs: true)),
            ["rebase", "--no-autosquash", "--update-refs", "--end-of-options", "main"]
        )
        XCTAssertEqual(
            HistoryOperations.rebaseArguments(onto: nil, upstream: "main", options: .init(autosquash: true, updateRefs: false)),
            ["rebase", "--interactive", "--autosquash", "--no-update-refs", "--end-of-options", "main"]
        )
    }

    /// 積んだブランチの update-ref の行は、指していたコミットの手順（とそれにまとめる squash / fixup）の後ろに入る。
    func testTodoTextPlacesUpdateRefAfterTheCommitAndItsFixups() {
        let plan = RebasePlan(upstream: "main", steps: [
            RebaseStep(commit: "c1", action: .pick),
            RebaseStep(commit: "c2", action: .reword(message: "新しい件名")),
            RebaseStep(commit: "c3", action: .fixup),
            RebaseStep(commit: "c4", action: .drop),
            RebaseStep(commit: "c5", action: .pick),
        ], updateRefs: true)
        let text = HistoryOperations.todoText(
            plan: plan, hashes: ["h1", "h2", "h3", "h4", "h5"],
            messageFiles: [1: "/tmp/message.txt"], gitPath: "/usr/bin/git",
            stackedBranches: [
                StackedBranch(name: "feature/first-step", commit: "h1"),
                StackedBranch(name: "feature/payment", commit: "h2"),
                StackedBranch(name: "feature/payment-copy", commit: "h2"),
                StackedBranch(name: "feature/dropped", commit: "h4"),
                StackedBranch(name: "feature/tip", commit: "h5"),
            ]
        )
        XCTAssertEqual(text, """
        pick h1
        update-ref refs/heads/feature/first-step
        pick h2
        exec '/usr/bin/git' commit --amend --allow-empty --cleanup=whitespace -F '/tmp/message.txt'
        fixup h3
        update-ref refs/heads/feature/payment
        update-ref refs/heads/feature/payment-copy
        drop h4
        update-ref refs/heads/feature/dropped
        pick h5
        update-ref refs/heads/feature/tip

        """)
    }

    func testParseStackedBranchesSkipsCheckedOutAndOutOfRangeBranches() {
        let text = """
        h2 0 refs/heads/feature/payment
        h9 0 refs/heads/main
        h3 1 refs/heads/feature/open-elsewhere
        h1 0 refs/heads/feature/first-step
        h2 0 refs/heads/feature/a

        """
        XCTAssertEqual(
            HistoryOperations.parseStackedBranches(text, position: ["h1": 0, "h2": 1, "h3": 2]),
            [
                StackedBranch(name: "feature/first-step", commit: "h1"),
                StackedBranch(name: "feature/a", commit: "h2"),
                StackedBranch(name: "feature/payment", commit: "h2"),
            ]
        )
    }

    func testCherryPickAndRevertArguments() {
        XCTAssertEqual(
            HistoryOperations.cherryPickArguments([hashA, hashB], options: .init(recordOrigin: true, mainline: 2)),
            ["cherry-pick", "-x", "-m", "2", "--end-of-options", hashA, hashB]
        )
        XCTAssertEqual(
            HistoryOperations.revertArguments([hashA], options: .init(mainline: 1)),
            ["revert", "--no-edit", "-m", "1", "--end-of-options", hashA]
        )
    }

    func testTodoText() {
        let plan = RebasePlan(upstream: "main", steps: [
            RebaseStep(commit: "c1", action: .pick),
            RebaseStep(commit: "c2", action: .reword(message: "新しい件名")),
            RebaseStep(commit: "c3", action: .squash),
            RebaseStep(commit: "c4", action: .fixup),
            RebaseStep(commit: "c5", action: .edit),
            RebaseStep(commit: "c6", action: .drop),
        ])
        let text = HistoryOperations.todoText(
            plan: plan, hashes: ["h1", "h2", "h3", "h4", "h5", "h6"],
            messageFiles: [1: "/tmp/sample shop/it's.txt"], gitPath: "/usr/bin/git"
        )
        XCTAssertEqual(text, """
        pick h1
        pick h2
        exec '/usr/bin/git' commit --amend --allow-empty --cleanup=whitespace -F '/tmp/sample shop/it'\\''s.txt'
        squash h3
        fixup h4
        edit h5
        drop h6

        """)
    }

    func testShellQuoted() {
        XCTAssertEqual(HistoryOperations.shellQuoted("plain"), "'plain'")
        XCTAssertEqual(HistoryOperations.shellQuoted("a b'c$d"), "'a b'\\''c$d'")
    }

    // MARK: - 状態

    func testDetectStateFromMarkers() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-state-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        var markers: [String: String] = [:]
        for name in RepositoryState.markerNames { markers[name] = directory + "/" + name }
        func touch(_ name: String, _ text: String = "") throws {
            let path = directory + "/" + name
            try FileManager.default.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true
            )
            try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        }

        XCTAssertEqual(RepositoryState.detect(markers: markers), .normal)
        try touch("BISECT_LOG")
        XCTAssertEqual(RepositoryState.detect(markers: markers), .bisecting)
        try touch("sequencer/todo", "# 説明\nrevert \(hashA) sample\n")
        XCTAssertEqual(RepositoryState.detect(markers: markers), .reverting)
        try touch("sequencer/todo", "pick \(hashA) sample\n")
        XCTAssertEqual(RepositoryState.detect(markers: markers), .cherryPicking)
        try touch("REVERT_HEAD")
        XCTAssertEqual(RepositoryState.detect(markers: markers), .reverting)
        try touch("CHERRY_PICK_HEAD")
        XCTAssertEqual(RepositoryState.detect(markers: markers), .cherryPicking)
        try touch("MERGE_HEAD")
        XCTAssertEqual(RepositoryState.detect(markers: markers), .merging)
        try touch("rebase-apply/next", "2\n")
        try touch("rebase-apply/last", "3\n")
        XCTAssertEqual(RepositoryState.detect(markers: markers), .rebasing(RebaseProgress(isInteractive: false, current: 2, total: 3)))
        try touch("rebase-apply/applying")
        XCTAssertEqual(RepositoryState.detect(markers: markers), .applyingPatches)
        try touch("rebase-merge/interactive")
        try touch("rebase-merge/msgnum", "4\n")
        try touch("rebase-merge/end", "5\n")
        XCTAssertEqual(RepositoryState.detect(markers: markers), .rebasing(RebaseProgress(isInteractive: true, current: 4, total: 5)))
    }

    func testGitDirectoryFromDotGitFile() {
        XCTAssertEqual(
            RepositoryState.gitDirectory(fromDotGitFile: "gitdir: /tmp/sample-shop/.git/worktrees/hotfix\n", root: "/tmp/hotfix"),
            "/tmp/sample-shop/.git/worktrees/hotfix"
        )
        XCTAssertEqual(
            RepositoryState.gitDirectory(fromDotGitFile: "gitdir: ../.git/modules/lib\n", root: "/tmp/sample-shop/lib"),
            "/tmp/sample-shop/.git/modules/lib", "相対パスは最上位からの相対"
        )
        XCTAssertNil(RepositoryState.gitDirectory(fromDotGitFile: "something else\n", root: "/tmp/x"))
        XCTAssertNil(RepositoryState.gitDirectory(fromDotGitFile: "gitdir: \n", root: "/tmp/x"))
    }

    func testDetectFromRootReadsDotGitFolderAndFile() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-root-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: base) }
        let main = base + "/sample-shop"
        let linked = base + "/sample-shop-hotfix"
        let linkedGitDir = main + "/.git/worktrees/hotfix"
        try FileManager.default.createDirectory(atPath: linkedGitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: linked, withIntermediateDirectories: true)
        try Data("gitdir: \(linkedGitDir)\n".utf8).write(to: URL(fileURLWithPath: linked + "/.git"))

        XCTAssertEqual(RepositoryState.detect(root: main), .normal)
        XCTAssertEqual(RepositoryState.detect(root: linked), .normal)
        try Data().write(to: URL(fileURLWithPath: linkedGitDir + "/MERGE_HEAD"))
        XCTAssertEqual(RepositoryState.detect(root: linked), .merging)
        XCTAssertEqual(RepositoryState.detect(root: main), .normal, "別の作業ツリーの目印は見ない")
        try Data().write(to: URL(fileURLWithPath: main + "/.git/BISECT_LOG"))
        XCTAssertEqual(RepositoryState.detect(root: main), .bisecting)
        XCTAssertEqual(RepositoryState.detect(root: base), .normal, ".git が無ければ途中の操作なし")
    }
}
