import XCTest
@testable import TerrapinCore

// 差分・履歴・マージエディタ・リビジョングラフに足した機能（Issue #50〜#53・#44）の、git を呼ばない計算のテスト。
// 名前はすべて架空。

// MARK: - 差分（#50）

final class DiffViewerExtrasTests: XCTestCase {
    func testIgnoreCRAtEndOfLineArguments() {
        XCTAssertEqual(DiffOptions(whitespace: .ignoreCRAtEndOfLine).arguments, ["--ignore-cr-at-eol"])
        XCTAssertTrue(DiffOptions(whitespace: .ignoreCRAtEndOfLine).ignoresWhitespace)
        XCTAssertTrue(DiffWhitespace.allCases.contains(.ignoreCRAtEndOfLine))
        XCTAssertEqual(DiffWhitespace.ignoreCRAtEndOfLine.title, "改行コードの違いを無視（--ignore-cr-at-eol）")
    }

    func testWhitespaceMarksOffKeepsTextAndExpandsTabs() {
        XCTAssertEqual(WhitespaceMarks.render("let a = 1", visible: false), .init(text: "let a = 1", marks: []))
        XCTAssertEqual(WhitespaceMarks.render("\tx", visible: false), .init(text: "    x", marks: []))
    }

    func testWhitespaceMarksShowSpacesAndTabs() {
        let rendered = WhitespaceMarks.render("a b\tc ", visible: true)
        XCTAssertEqual(rendered.text, "a·b→   c·")
        XCTAssertEqual(rendered.marks, [1..<2, 3..<4, 8..<9])
        // 空白は 1 文字のまま置き換わるので、タブの無い行では文字数が変わらない（行内の強調範囲をそのまま使える）。
        let plain = "total = price  "
        XCTAssertEqual(WhitespaceMarks.render(plain, visible: true).text.count, plain.count)
        // 全角の空白や日本語はそのまま。
        XCTAssertEqual(WhitespaceMarks.render("お菓子　店", visible: true).text, "お菓子　店")
    }

    private let sample = """
    diff --git a/menu.txt b/menu.txt
    index 1111111..2222222 100644
    --- a/menu.txt
    +++ b/menu.txt
    @@ -1,3 +1,3 @@ section
     cake
    -tart
    +sweet tart
     pudding
    diff --git a/docs/old name.md b/docs/new name.md
    similarity index 90%
    rename from docs/old name.md
    rename to docs/new name.md
    index 3333333..4444444 100644
    --- a/docs/old name.md\t
    +++ b/docs/new name.md\t
    @@ -1 +1 @@
    -old
    \\ No newline at end of file
    +new
    \\ No newline at end of file
    diff --git a/added.txt b/added.txt
    new file mode 100644
    index 0000000..5555555
    --- /dev/null
    +++ b/added.txt
    @@ -0,0 +1,2 @@
    +one
    +two
    diff --git a/gone.txt b/gone.txt
    deleted file mode 100644
    index 6666666..0000000
    --- a/gone.txt
    +++ /dev/null
    @@ -1 +0,0 @@
    -bye
    diff --git a/moved.txt b/renamed.txt
    similarity index 100%
    rename from moved.txt
    rename to renamed.txt

    """

    func testExportRoundTripsThroughParser() throws {
        let files = try DiffParser.parse(sample)
        XCTAssertEqual(files.count, 5, "事前準備")
        let exported = DiffExport.unifiedText(files)
        XCTAssertEqual(try DiffParser.parse(exported), files)
        XCTAssertTrue(exported.contains("@@ -1,3 +1,3 @@ section\n cake\n-tart\n+sweet tart\n pudding\n"))
        XCTAssertTrue(exported.contains("--- a/docs/old name.md\t\n+++ b/docs/new name.md\t\n"), "空白を含むパスには行末にタブ")
        XCTAssertTrue(exported.contains("-old\n\\ No newline at end of file\n+new\n\\ No newline at end of file\n"))
        XCTAssertTrue(exported.contains("--- /dev/null\n+++ b/added.txt\n"))
        XCTAssertTrue(exported.contains("rename from moved.txt\nrename to renamed.txt\n"))
        XCTAssertTrue(exported.hasSuffix("\n"))
    }

    func testExportSkipsFilesWithoutChangesAndQuotesSpecialPaths() throws {
        let unchanged = FileDiff(oldPath: "same.txt", newPath: "same.txt", kind: .modified)
        XCTAssertEqual(DiffExport.unifiedText([unchanged]), "")

        let tricky = FileDiff(oldPath: "a\"b\tc.txt", newPath: "a\"b\tc.txt", kind: .modified, hunks: [
            DiffHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 1, lines: [
                DiffLine(kind: .deleted, oldNumber: 1, newNumber: nil, text: "x"),
                DiffLine(kind: .added, oldNumber: nil, newNumber: 1, text: "y"),
            ]),
        ])
        let exported = DiffExport.unifiedText([tricky])
        XCTAssertTrue(exported.hasPrefix("diff --git \"a/a\\\"b\\tc.txt\" \"b/a\\\"b\\tc.txt\"\n"), exported)
        XCTAssertEqual(try DiffParser.parse(exported), [tricky])

        let binary = FileDiff(oldPath: "logo.png", newPath: "logo.png", kind: .binary)
        XCTAssertEqual(DiffExport.unifiedText([binary]), "diff --git a/logo.png b/logo.png\nBinary files a/logo.png and b/logo.png differ\n")
    }

    // MARK: サブモジュール

    private let oldHash = String(repeating: "a", count: 40)
    private let newHash = String(repeating: "b", count: 40)

    func testParserMarksSubmoduleFromIndexMode() throws {
        let text = """
        diff --git a/libs/payment b/libs/payment
        index aaaaaaa..bbbbbbb 160000
        --- a/libs/payment
        +++ b/libs/payment
        @@ -1 +1 @@
        -Subproject commit \(oldHash)
        +Subproject commit \(newHash)-dirty

        """
        let files = try DiffParser.parse(text)
        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(files[0].isSubmodule)
        XCTAssertEqual(
            SubmoduleChange.detect(files[0]),
            SubmoduleChange(path: "libs/payment", oldCommit: oldHash, newCommit: newHash, isDirty: true)
        )
        XCTAssertEqual(SubmoduleChange.detect(files[0])?.summary, "サブモジュール libs/payment: aaaaaaaa → bbbbbbbb")
    }

    func testParserMarksAddedSubmoduleAndIgnoresOrdinaryFiles() throws {
        let text = """
        diff --git a/libs/payment b/libs/payment
        new file mode 160000
        index 0000000..bbbbbbb
        --- /dev/null
        +++ b/libs/payment
        @@ -0,0 +1 @@
        +Subproject commit \(newHash)
        diff --git a/notes.txt b/notes.txt
        index 1111111..2222222 100644
        --- a/notes.txt
        +++ b/notes.txt
        @@ -1 +1 @@
        -Subproject commit \(oldHash)
        +Subproject commit \(newHash)

        """
        let files = try DiffParser.parse(text)
        XCTAssertEqual(SubmoduleChange.detect(files[0]), SubmoduleChange(path: "libs/payment", oldCommit: nil, newCommit: newHash))
        XCTAssertFalse(files[1].isSubmodule, "ふつうのファイルは中身が同じ形でもサブモジュールにしない")
        XCTAssertNil(SubmoduleChange.detect(files[1]))
    }

    func testSubmoduleDetectRejectsOtherShapes() {
        let odd = FileDiff(oldPath: "libs/x", newPath: "libs/x", kind: .modified, hunks: [
            DiffHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 1, lines: [
                DiffLine(kind: .deleted, oldNumber: 1, newNumber: nil, text: "Subproject commit 1234"),
                DiffLine(kind: .added, oldNumber: nil, newNumber: 1, text: "Subproject commit \(newHash)"),
            ]),
        ], isSubmodule: true)
        XCTAssertNil(SubmoduleChange.detect(odd), "ハッシュの長さが合わない行は読まない")
    }

    func testSubmoduleCountParseAndText() {
        XCTAssertEqual(SubmoduleCommitCount.parse("0\t3\n"), .counted(ahead: 3, behind: 0))
        XCTAssertEqual(SubmoduleCommitCount.parse("2\t1"), .counted(ahead: 1, behind: 2))
        XCTAssertNil(SubmoduleCommitCount.parse("fatal"))
        XCTAssertEqual(SubmoduleCommitCount.counted(ahead: 3, behind: 0).text, "間のコミット 3 件")
        XCTAssertEqual(SubmoduleCommitCount.counted(ahead: 1, behind: 2).text, "間のコミット 1 件（古い側にだけあるコミット 2 件）")
    }
}

// MARK: - 履歴（#52・#53）

final class LogViewerExtrasTests: XCTestCase {
    func testSearchMatchingArguments() {
        let base = ["log"] + LogParser.outputArguments + ["--date-order"]
        XCTAssertEqual(
            LogService.logArguments(LogQuery(messageSearch: "fix")),
            base + ["--regexp-ignore-case", "--fixed-strings", "--grep=fix"], "既定は今までどおり"
        )
        XCTAssertEqual(
            LogService.logArguments(LogQuery(messageSearch: "fix|feat", searchMatching: .extendedRegex, ignoresCase: false)),
            base + ["--extended-regexp", "--grep=fix|feat"]
        )
        XCTAssertEqual(
            LogService.logArguments(LogQuery(authorSearch: "^Kana", searchMatching: .basicRegex)),
            base + ["--regexp-ignore-case", "--basic-regexp", "--author=^Kana"]
        )
        // 検索語が無ければ、解釈の指定も渡さない。
        XCTAssertEqual(LogService.logArguments(LogQuery(searchMatching: .extendedRegex, ignoresCase: false)), base)
    }

    func testDisplayQueryPassesMatching() {
        let query = LogDisplay.query(
            scope: .current, searchText: " pay(ment)? ", searchField: .message, pageSize: 200, skip: 0,
            matching: .extendedRegex, ignoresCase: false
        )
        XCTAssertEqual(query.messageSearch, "pay(ment)?")
        XCTAssertEqual(query.searchMatching, .extendedRegex)
        XCTAssertFalse(query.ignoresCase)
        let standard = LogDisplay.query(scope: .current, searchText: "x", searchField: .message, pageSize: 200, skip: 0)
        XCTAssertEqual(standard.searchMatching, .fixedStrings)
        XCTAssertTrue(standard.ignoresCase)
    }

    func testJumpTargetsOrder() {
        let branches = BranchList(
            current: "main",
            local: [Branch(name: "main", fullName: "refs/heads/main", isRemote: false, commitHash: "m1", isCurrent: true)],
            remote: [Branch(name: "origin/main", fullName: "refs/remotes/origin/main", isRemote: true, commitHash: "r1")]
        )
        let tags = [HistoryOperations.Tag(name: "v1.0.0", targetHash: "t1", isAnnotated: true)]
        let targets = LogDisplay.jumpTargets(branches: branches, tags: tags)
        XCTAssertEqual(targets.map(\.id), ["refs/heads/main", "refs/remotes/origin/main", "refs/tags/v1.0.0"])
        XCTAssertEqual(targets.map(\.commitHash), ["m1", "r1", "t1"])
    }

    func testColumnVisibilityStorage() {
        XCTAssertEqual(LogColumnVisibility(storedValue: nil), LogColumnVisibility())
        var visibility = LogColumnVisibility(storedValue: "hash, unknown ,author")
        XCTAssertFalse(visibility.isShown(.author))
        XCTAssertFalse(visibility.isShown(.hash))
        XCTAssertTrue(visibility.isShown(.date))
        XCTAssertEqual(visibility.storedValue, "author,hash")
        visibility.set(.author, shown: true)
        visibility.set(.issue, shown: false)
        XCTAssertEqual(visibility.storedValue, "hash,issue")
        XCTAssertEqual(LogColumnVisibility(storedValue: visibility.storedValue), visibility)
    }

    private func commit(_ hash: String, parents: [String], subject: String = "Change", body: String = "") -> Commit {
        Commit(
            hash: hash, shortHash: String(hash.prefix(7)), parents: parents, authorName: "Test User",
            authorEmail: "test@example.invalid", authorDate: Date(timeIntervalSince1970: 0), subject: subject, body: body
        )
    }

    func testIssueColumn() throws {
        let bugtraq = BugtraqConfig(url: "https://issues.example.com/%BUGID%", logRegex: "#(\\d+)")
        let item = commit("c1", parents: [], subject: "Fix cart #12", body: "See #34 and #12")
        let issues = try LogDisplay.issues(in: item, bugtraq: bugtraq)
        XCTAssertEqual(issues.map(\.id), ["12", "34"])
        XCTAssertEqual(issues.first?.url?.absoluteString, "https://issues.example.com/12")
        XCTAssertEqual(LogDisplay.issueText(issues), "12, 34")

        XCTAssertTrue(LogDisplay.showsIssueColumn(bugtraq: bugtraq, visibility: LogColumnVisibility()))
        XCTAssertFalse(LogDisplay.showsIssueColumn(bugtraq: nil, visibility: LogColumnVisibility()), "設定が無ければ出さない")
        XCTAssertFalse(LogDisplay.showsIssueColumn(bugtraq: BugtraqConfig(), visibility: LogColumnVisibility()))
        XCTAssertFalse(LogDisplay.showsIssueColumn(bugtraq: bugtraq, visibility: LogColumnVisibility(hidden: [.issue])))

        let broken = BugtraqConfig(logRegex: "(")
        XCTAssertThrowsError(try LogDisplay.issues(in: item, bugtraq: broken), "設定の誤りは握りつぶさない")
    }

    func testRebasePresetReword() {
        let child = commit("c2", parents: ["c1"])
        XCTAssertEqual(LogRebasePreset.reword(child), LogRebasePreset(upstream: "c1", choices: ["c2": .reword]))
        XCTAssertNil(LogRebasePreset.reword(commit("c1", parents: [])), "最初のコミットは対象にできない")
        XCTAssertNil(LogRebasePreset.reword(commit("m", parents: ["a", "b"])), "マージコミットは対象にできない")
    }

    func testRebasePresetSquashRange() {
        // 新しい順: c4 → c3 → c2 → c1（一直線）。
        let commits = [
            commit("c4", parents: ["c3"]), commit("c3", parents: ["c2"]), commit("c2", parents: ["c1"]),
            commit("c1", parents: []),
        ]
        let range = LogRebasePreset.range(in: commits, between: 2, and: 0)
        XCTAssertEqual(range?.map(\.hash), ["c4", "c3", "c2"])
        XCTAssertEqual(
            range.flatMap(LogRebasePreset.squash(newestFirst:)),
            LogRebasePreset(upstream: "c1", choices: ["c2": .pick, "c3": .squash, "c4": .squash])
        )
        XCTAssertNil(LogRebasePreset.range(in: commits, between: 1, and: 1), "1 件だけは範囲にしない")
        XCTAssertNil(
            LogRebasePreset.squash(newestFirst: Array(commits[2...3])), "いちばん古いコミットに親が無いとまとめられない"
        )
        // 一覧の隣どうしでも、親でつながっていない（間が絞り込みで抜けている）なら範囲にしない。
        let gapped = [commit("c4", parents: ["c3"]), commit("c2", parents: ["c1"])]
        XCTAssertNil(LogRebasePreset.range(in: gapped, between: 0, and: 1))
        // マージを含む範囲も不可。
        let merged = [commit("m", parents: ["c2", "x"]), commit("c2", parents: ["c1"])]
        XCTAssertNil(LogRebasePreset.range(in: merged, between: 0, and: 1))
    }

    func testRebasePresetApplied() {
        let rows = [
            RebaseEditorRow(id: "c2", shortHash: "c2", subject: "Two", originalMessage: "Two"),
            RebaseEditorRow(id: "c3", shortHash: "c3", subject: "Three", originalMessage: "Three"),
        ]
        let preset = LogRebasePreset(upstream: "c1", choices: ["c2": .pick, "c3": .squash, "zz": .squash])
        let applied = preset.applied(to: rows)
        XCTAssertEqual(applied.rows.map(\.choice), [.pick, .squash])
        XCTAssertEqual(applied.missing, ["zz"])
    }

    // MARK: Issue #67 バッチ 1（#52・#43・#44）

    func testRebasePresetOnto() {
        let target = commit("c2", parents: ["c1"])
        let preset = LogRebasePreset.onto(target)
        XCTAssertEqual(preset, LogRebasePreset(upstream: "c2", choices: [:]))
        let rows = [RebaseEditorRow(id: "c3", shortHash: "c3", subject: "Three", originalMessage: "Three")]
        let applied = preset.applied(to: rows)
        XCTAssertEqual(applied.rows.map(\.choice), [.pick], "指示が無いので全部 Pick のまま")
        XCTAssertEqual(applied.missing, [])
    }

    func testRebasePresetSquashIntoParent() {
        let first = commit("c1", parents: [])
        let second = commit("c2", parents: ["c1"])
        let third = commit("c3", parents: ["c2"])
        XCTAssertEqual(
            LogRebasePreset.squashIntoParent(third, parent: second),
            LogRebasePreset(upstream: "c1", choices: ["c2": .pick, "c3": .squash])
        )
        XCTAssertNil(LogRebasePreset.squashIntoParentProblem(third, parent: second))

        // 親が最初のコミット・そのコミットが最初のコミット。
        XCTAssertEqual(LogRebasePreset.squashIntoParentProblem(second, parent: first), .firstCommit)
        XCTAssertNil(LogRebasePreset.squashIntoParent(second, parent: first))
        XCTAssertEqual(LogRebasePreset.squashIntoParentProblem(first, parent: nil), .firstCommit)
        // マージコミットと、親がマージのコミット。
        let merge = commit("m", parents: ["c2", "x"])
        XCTAssertEqual(LogRebasePreset.squashIntoParentProblem(merge, parent: second), .mergeCommit)
        let afterMerge = commit("c4", parents: ["m"])
        XCTAssertEqual(LogRebasePreset.squashIntoParentProblem(afterMerge, parent: merge), .mergeCommit)
        XCTAssertNil(LogRebasePreset.squashIntoParent(afterMerge, parent: merge))
        // 親が一覧に無い・違うコミットを渡した。
        XCTAssertEqual(LogRebasePreset.squashIntoParentProblem(third, parent: nil), .parentNotShown)
        XCTAssertEqual(LogRebasePreset.squashIntoParentProblem(third, parent: first), .parentNotShown)
    }

    func testChildrenAreFoundInTheShownCommitsOnly() {
        // 新しい順: c4（c2 の子）、c3（c2 の子）、c2、c1。
        let commits = [
            commit("c4", parents: ["c2"]), commit("c3", parents: ["c2"]), commit("c2", parents: ["c1"]),
            commit("c1", parents: []),
        ]
        XCTAssertEqual(LogNavigation.children(of: "c2", in: commits).map(\.hash), ["c4", "c3"], "分かれ目では子が 2 つ")
        XCTAssertEqual(LogNavigation.children(of: "c1", in: commits).map(\.hash), ["c2"])
        XCTAssertEqual(LogNavigation.children(of: "c4", in: commits), [], "いちばん新しいコミットには子が無い")
        // マージの 2 番目の親から見ても子になる。
        let merged = [commit("m", parents: ["c2", "f1"])] + commits
        XCTAssertEqual(LogNavigation.children(of: "f1", in: merged).map(\.hash), ["m"])
    }

    func testSwitchRefChoices() {
        let refs = [
            CommitRef(kind: .head, name: "HEAD"),
            CommitRef(kind: .localBranch, name: "main", isCurrent: true),
            CommitRef(kind: .localBranch, name: "feature/payment"),
            CommitRef(kind: .remoteBranch, name: "origin/main"),
            CommitRef(kind: .tag, name: "v1.0"),
        ]
        XCTAssertEqual(
            SwitchRefChoice.choices(for: refs), [SwitchRefChoice(kind: .localBranch, name: "feature/payment")],
            "現在のブランチ・タグ・HEAD は出さず、手元のブランチがあればリモートのブランチも出さない"
        )
        let remoteOnly = [
            CommitRef(kind: .remoteBranch, name: "origin/HEAD"), CommitRef(kind: .remoteBranch, name: "origin/feature/coupon"),
        ]
        let choices = SwitchRefChoice.choices(for: remoteOnly)
        XCTAssertEqual(choices, [SwitchRefChoice(kind: .remoteBranch, name: "origin/feature/coupon")])
        XCTAssertEqual(choices.first?.switchItemID, "remote:origin/feature/coupon")
        XCTAssertEqual(SwitchRefChoice(kind: .localBranch, name: "main").switchItemID, "local:main")
        XCTAssertEqual(SwitchRefChoice.choices(for: [CommitRef(kind: .localBranch, name: "main", isCurrent: true)]), [])
    }

    func testLocalBranchesPointingAtACommit() {
        let branches = BranchList(current: "main", local: [
            Branch(name: "main", fullName: "refs/heads/main", isRemote: false, commitHash: "c2", isCurrent: true),
            Branch(name: "feature/receipt", fullName: "refs/heads/feature/receipt", isRemote: false, commitHash: "c2"),
            Branch(name: "feature/cart", fullName: "refs/heads/feature/cart", isRemote: false, commitHash: "c2"),
            Branch(name: "feature/payment", fullName: "refs/heads/feature/payment", isRemote: false, commitHash: "c1"),
        ], remote: [
            Branch(name: "origin/feature/coupon", fullName: "refs/remotes/origin/feature/coupon", isRemote: true, commitHash: "c2"),
        ])
        XCTAssertEqual(
            SwitchRefChoice.localBranches(pointingAt: "c2", in: branches), ["feature/cart", "feature/receipt"],
            "現在のブランチとリモートのブランチは含めず、名前の順"
        )
        XCTAssertEqual(SwitchRefChoice.localBranches(pointingAt: "c9", in: branches), [])
    }
}

// MARK: - マージエディタ（#51）

final class MergeViewerExtrasTests: XCTestCase {
    func testAlignedRowsIncludeBase() throws {
        let output = "header\n<<<<<<< ours\nmain side\n||||||| base\nv1\nv1 second\n=======\npayment side\n>>>>>>> theirs\nfooter\n"
        let document = try MergeText.parse(output, markerSize: 7)
        let rows = MergeText.alignedRows(document, includeBase: true)
        XCTAssertEqual(rows.map(\.kind), [.common, .header(conflict: 0), .conflict(conflict: 0), .conflict(conflict: 0), .common])
        XCTAssertEqual(rows[2].base, MergeAlignedRow.Cell(number: 2, text: "v1"))
        XCTAssertEqual(rows[3].base, MergeAlignedRow.Cell(number: 3, text: "v1 second"))
        XCTAssertEqual(rows[2].theirs?.text, "payment side")
        XCTAssertEqual(rows[2].ours?.text, "main side")
        XCTAssertNil(rows[3].ours, "短い側は空きにする")
        XCTAssertEqual(rows[4].base?.number, 4)
        XCTAssertEqual(rows[4].ours?.number, 3)

        // 共通の元を出さないときは、今までどおり相手側と自分側の長いほうの行数で並べる。
        let withoutBase = MergeText.alignedRows(document, includeBase: false)
        XCTAssertEqual(withoutBase.count, 4)
        XCTAssertTrue(withoutBase.allSatisfy { $0.base == nil })
    }
}

// MARK: - リビジョングラフ（#44）

final class RevisionGraphZoomTests: XCTestCase {
    func testZoomSteps() {
        var zoom = RevisionGraphZoom.standard
        XCTAssertEqual(zoom.percentText, "100%")
        XCTAssertEqual(RevisionGraphZoom.scales.count, 5)
        zoom = zoom.zoomedIn().zoomedIn()
        XCTAssertEqual(zoom.percentText, "150%")
        XCTAssertFalse(zoom.canZoomIn)
        XCTAssertEqual(zoom.zoomedIn(), zoom, "いちばん大きい段階より先へは行かない")
        zoom = RevisionGraphZoom(level: -3)
        XCTAssertEqual(zoom.percentText, "75%")
        XCTAssertFalse(zoom.canZoomOut)
        XCTAssertEqual(zoom.zoomedIn().percentText, "90%")
    }
}
