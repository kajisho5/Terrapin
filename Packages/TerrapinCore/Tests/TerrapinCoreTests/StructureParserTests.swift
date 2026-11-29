import XCTest
@testable import TerrapinCore

/// サブモジュール・ワークツリー・Git LFS の出力を、固定の文字列で読むテスト。名前はすべて架空。
/// 出力例は git 2.43 / git-lfs 3.4 で実際に採取したもの（NUL は `\0`）。
final class StructureParserTests: XCTestCase {
    private let commitA = "437c8c278de779db936c2d823d112b08feaa52e2"
    private let commitB = "6a91f1a3ecaa024c8056419089c60ae9861095e6"

    private func nul(_ text: String) -> Data {
        Data(text.replacingOccurrences(of: "\\0", with: "\0").utf8)
    }

    // MARK: git submodule status

    func testSubmoduleStatusPrefixes() throws {
        let text = """
         \(commitA) vendor/sample-lib (heads/main)
        +\(commitB) vendor/other-lib (6a91f1a)
        -\(commitA) vendor/not-yet
        U0000000000000000000000000000000000000000 vendor/conflicted
        """ + "\n"
        let lines = try SubmoduleParser.parseStatus(text)
        XCTAssertEqual(lines.map(\.prefix), [" ", "+", "-", "U"])
        XCTAssertEqual(lines.map(\.path), ["vendor/sample-lib", "vendor/other-lib", "vendor/not-yet", "vendor/conflicted"])
        XCTAssertEqual(lines[0].commit, commitA)
        XCTAssertEqual(lines[1].commit, commitB)
    }

    func testSubmoduleStatusPathWithSpacesAndDescribe() throws {
        let text = " \(commitA) vendor/サンプル ライブラリ (v1.0-2-gabc1234)\n-\(commitA) vendor/a b (c)\n"
        let lines = try SubmoduleParser.parseStatus(text)
        XCTAssertEqual(lines[0].path, "vendor/サンプル ライブラリ")
        // 未初期化の行には describe が付かないので、括弧つきのパスを削らない。
        XCTAssertEqual(lines[1].path, "vendor/a b (c)")
    }

    func testSubmoduleStatusRejectsGarbage() {
        XCTAssertThrowsError(try SubmoduleParser.parseStatus("?? something\n"))
        XCTAssertThrowsError(try SubmoduleParser.parseStatus("+nopath\n"))
        XCTAssertEqual(try SubmoduleParser.parseStatus(""), [])
    }

    // MARK: .gitmodules

    func testGitmodulesList() {
        let data = nul(
            "submodule.vendor/sample-lib.path\nvendor/sample-lib\\0"
            + "submodule.vendor/sample-lib.url\nhttps://example.invalid/sample-lib.git\\0"
            + "submodule.vendor/sample-lib.branch\nrelease\\0"
            + "submodule.docs.theme.path\nthemes/sample theme\\0"
            + "submodule.docs.theme.url\n../theme.git\\0"
            + "core.unrelated\nvalue\\0"
        )
        let configs = SubmoduleParser.parseGitmodules(data)
        XCTAssertEqual(configs, [
            SubmoduleConfig(name: "vendor/sample-lib", path: "vendor/sample-lib",
                            url: "https://example.invalid/sample-lib.git", branch: "release"),
            // 名前に `.` を含んでもよい。
            SubmoduleConfig(name: "docs.theme", path: "themes/sample theme", url: "../theme.git", branch: nil),
        ])
    }

    func testGitmodulesWithoutPathIsIgnoredAndEmptyIsEmpty() {
        XCTAssertEqual(SubmoduleParser.parseGitmodules(nul("submodule.x.url\nhttps://example.invalid/x.git\\0")), [])
        XCTAssertEqual(SubmoduleParser.parseGitmodules(Data()), [])
    }

    // MARK: 索引（ls-files -s）

    func testGitlinks() {
        let data = nul(
            "100644 \(commitA) 0\tREADME.md\\0"
            + "160000 \(commitB) 0\tvendor/sample-lib\\0"
            + "160000 \(commitA) 1\tvendor/conflicted\\0"
            + "160000 \(commitA) 2\tvendor/conflicted\\0"
        )
        XCTAssertEqual(SubmoduleParser.parseGitlinks(data), [
            Gitlink(path: "vendor/sample-lib", commit: commitB, stage: 0),
            Gitlink(path: "vendor/conflicted", commit: commitA, stage: 1),
            Gitlink(path: "vendor/conflicted", commit: commitA, stage: 2),
        ])
    }

    // MARK: 親の git status の <sub> 欄

    func testWorkStatesFromRealOutputs() throws {
        let line = { (xy: String, sub: String) in
            "1 \(xy) \(sub) 160000 160000 160000 \(self.commitA) \(self.commitA) vendor/sample-lib\\0"
        }
        // 記録と違うコミットにいる
        var states = try SubmoduleParser.parseWorkStates(nul(line(".M", "SC..")))
        XCTAssertEqual(states["vendor/sample-lib"], SubmoduleWorkState(commitChanged: true, trackedModified: false, hasUntracked: false))
        XCTAssertEqual(states["vendor/sample-lib"]?.isDirty, false)
        // 中の追跡ファイルを変更
        states = try SubmoduleParser.parseWorkStates(nul(line(".M", "S.M.")))
        XCTAssertEqual(states["vendor/sample-lib"], SubmoduleWorkState(commitChanged: false, trackedModified: true, hasUntracked: false))
        // 中に未追跡
        states = try SubmoduleParser.parseWorkStates(nul(line(".M", "S..U")))
        XCTAssertEqual(states["vendor/sample-lib"]?.hasUntracked, true)
        XCTAssertEqual(states["vendor/sample-lib"]?.isDirty, true)
        // 変更 + 未追跡
        states = try SubmoduleParser.parseWorkStates(nul(line(".M", "S.MU")))
        XCTAssertEqual(states["vendor/sample-lib"], SubmoduleWorkState(commitChanged: false, trackedModified: true, hasUntracked: true))
        // 参照をステージ済み
        states = try SubmoduleParser.parseWorkStates(nul(line("M.", "S...")))
        XCTAssertEqual(states["vendor/sample-lib"]?.isDirty, false)
    }

    func testWorkStatesSkipsOrdinaryRecords() throws {
        let data = nul(
            "# branch.head main\\0"
            + "1 .M N... 100644 100644 100644 \(commitA) \(commitA) README.md\\0"
            + "2 R. N... 100644 100644 100644 \(commitA) \(commitA) R100 new name.md\\0old name.md\\0"
            + "1 .M S.M. 160000 160000 160000 \(commitA) \(commitA) vendor/sample lib\\0"
            + "? untracked.txt\\0"
            + "! ignored.log\\0"
        )
        let states = try SubmoduleParser.parseWorkStates(data)
        XCTAssertEqual(Array(states.keys), ["vendor/sample lib"])
    }

    func testWorkStatesUnmergedRecord() throws {
        let data = nul("u UU S... 160000 160000 160000 160000 \(commitA) \(commitA) \(commitB) vendor/conflicted\\0")
        XCTAssertEqual(try SubmoduleParser.parseWorkStates(data)["vendor/conflicted"]?.isDirty, false)
    }

    func testWorkStatesRejectsTruncatedRecord() {
        XCTAssertThrowsError(try SubmoduleParser.parseWorkStates(nul("1 .M S.M.\\0")))
    }

    // MARK: 組み立て

    func testAssembleStates() {
        let status = [
            SubmoduleStatusLine(prefix: " ", commit: commitA, path: "a"),
            SubmoduleStatusLine(prefix: "+", commit: commitB, path: "b"),
            SubmoduleStatusLine(prefix: "-", commit: commitA, path: "c"),
            SubmoduleStatusLine(prefix: "U", commit: String(repeating: "0", count: 40), path: "d"),
            SubmoduleStatusLine(prefix: "+", commit: commitB, path: "e"),
            SubmoduleStatusLine(prefix: " ", commit: commitA, path: "f"),
        ]
        let configs = [SubmoduleConfig(name: "a-name", path: "a", url: "u", branch: "br")]
        let gitlinks = [
            Gitlink(path: "a", commit: commitA, stage: 0), Gitlink(path: "b", commit: commitA, stage: 0),
            Gitlink(path: "c", commit: commitA, stage: 0), Gitlink(path: "d", commit: commitA, stage: 1),
            Gitlink(path: "e", commit: commitA, stage: 0), Gitlink(path: "f", commit: commitA, stage: 0),
        ]
        let work = [
            "e": SubmoduleWorkState(commitChanged: true, trackedModified: true, hasUntracked: false),
            "f": SubmoduleWorkState(commitChanged: false, trackedModified: false, hasUntracked: true),
        ]
        let result = SubmoduleParser.assemble(status: status, configs: configs, gitlinks: gitlinks, workStates: work)
        XCTAssertEqual(result.map(\.state), [.upToDate, .differentCommit, .uninitialized, .conflict, .dirty, .dirty])
        XCTAssertEqual(result[0], Submodule(path: "a", name: "a-name", url: "u", branch: "br",
                                            recordedCommit: commitA, checkedOutCommit: commitA, state: .upToDate))
        XCTAssertEqual(result[1].recordedCommit, commitA)
        XCTAssertEqual(result[1].checkedOutCommit, commitB)
        XCTAssertNil(result[1].name)
        XCTAssertEqual(result[2].recordedCommit, commitA)
        XCTAssertNil(result[2].checkedOutCommit)
        XCTAssertNil(result[3].recordedCommit)
        XCTAssertNil(result[3].checkedOutCommit)
    }

    // MARK: git worktree list --porcelain -z

    func testWorktreeListFromRealOutput() {
        let data = nul(
            "worktree /work/sample-shop\\0HEAD \(commitA)\\0branch refs/heads/main\\0\\0"
            + "worktree /work/sample-shop-feat\\0HEAD \(commitA)\\0branch refs/heads/feature/cart\\0\\0"
            + "worktree /work/sample shop detached\\0HEAD \(commitB)\\0detached\\0locked usb disk\\0\\0"
        )
        let list = WorktreeParser.parse(data)
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[0], Worktree(
            path: "/work/sample-shop", head: commitA, branch: "refs/heads/main", isMain: true, isDetached: false,
            isBare: false, isLocked: false, lockReason: nil, isPrunable: false, prunableReason: nil
        ))
        XCTAssertEqual(list[1].branchName, "feature/cart")
        XCTAssertFalse(list[1].isMain)
        XCTAssertEqual(list[2].path, "/work/sample shop detached")
        XCTAssertTrue(list[2].isDetached)
        XCTAssertNil(list[2].branch)
        XCTAssertTrue(list[2].isLocked)
        XCTAssertEqual(list[2].lockReason, "usb disk")
    }

    func testWorktreeBareLockedWithoutReasonAndPrunable() {
        let data = nul(
            "worktree /work/sample-shop.git\\0bare\\0\\0"
            + "worktree /work/gone\\0HEAD \(commitA)\\0branch refs/heads/gone\\0locked\\0prunable gitdir file points to non-existent location\\0\\0"
        )
        let list = WorktreeParser.parse(data)
        XCTAssertEqual(list.count, 2)
        XCTAssertTrue(list[0].isBare)
        XCTAssertNil(list[0].head)
        XCTAssertTrue(list[1].isLocked)
        XCTAssertNil(list[1].lockReason)
        XCTAssertTrue(list[1].isPrunable)
        XCTAssertEqual(list[1].prunableReason, "gitdir file points to non-existent location")
    }

    func testWorktreeEmptyAndMissingTrailingTerminator() {
        XCTAssertEqual(WorktreeParser.parse(Data()), [])
        // 末尾の区切りが無くても最後の 1 件を落とさない。
        let list = WorktreeParser.parse(nul("worktree /work/a\\0HEAD \(commitA)\\0branch refs/heads/main\\0"))
        XCTAssertEqual(list.map(\.path), ["/work/a"])
    }

    // MARK: LFS ポインタ

    private let oid = "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"

    func testPointerParse() {
        let text = "version https://git-lfs.github.com/spec/v1\noid sha256:\(oid)\nsize 12345\n"
        XCTAssertEqual(LFSPointer.parse(Data(text.utf8)), LFSPointer(oidType: "sha256", oid: oid, size: 12345))
    }

    func testPointerWithExtensionLinesAndNoTrailingNewline() {
        let text = "version https://git-lfs.github.com/spec/v1\next-0-foo sha256:\(oid)\noid sha256:\(oid)\nsize 6"
        XCTAssertEqual(LFSPointer.parse(Data(text.utf8))?.size, 6)
    }

    func testPointerRejectsNonPointers() {
        let header = "version https://git-lfs.github.com/spec/v1\n"
        let cases: [String] = [
            "",
            "hello\n",
            "oid sha256:\(oid)\nsize 6\n",                                       // version 行が無い
            " " + header + "oid sha256:\(oid)\nsize 6\n",                         // 先頭が version でない
            header + "size 6\n",                                                  // oid が無い
            header + "oid sha256:\(oid)\n",                                       // size が無い
            header + "oid sha256:zz\nsize 6\n",                                   // 16 進数でない
            header + "oid sha256:\(oid)\nsize abc\n",                             // 数でない
            header + "oid sha256:\(oid)\nsize -1\n",                              // 負
            header + "oid \(oid)\nsize 6\n",                                      // 方式が無い
            header + "oid sha256:\(oid)\nsize 6\ngarbage\n",                      // 「キー 値」でない行
        ]
        for text in cases {
            XCTAssertNil(LFSPointer.parse(Data(text.utf8)), text)
        }
        XCTAssertNil(LFSPointer.parse(Data([0xFF, 0xFE, 0x00])))
    }

    func testPointerRejectsLargeFile() {
        let text = "version https://git-lfs.github.com/spec/v1\noid sha256:\(oid)\nsize 6\n"
            + String(repeating: "x", count: LFSPointer.maximumSize)
        XCTAssertNil(LFSPointer.parse(Data(text.utf8)))
    }

    // MARK: LFS の JSON と一覧

    func testLFSFilesJSON() throws {
        let json = """
        {
         "files": [
          {
           "name": "assets/ロゴ 原画.psd",
           "size": 6,
           "checkout": true,
           "downloaded": true,
           "oid_type": "sha256",
           "oid": "\(oid)",
           "version": "https://git-lfs.github.com/spec/v1"
          },
          {
           "name": "assets/pointer-only.bin",
           "size": 1048576,
           "checkout": false,
           "downloaded": false,
           "oid_type": "sha256",
           "oid": "abc123",
           "version": "https://git-lfs.github.com/spec/v1"
          }
         ]
        }
        """
        let files = try LFSParser.parseFiles(Data(json.utf8))
        XCTAssertEqual(files, [
            LFSFile(path: "assets/ロゴ 原画.psd", oid: oid, size: 6, isCheckedOut: true, isDownloaded: true),
            LFSFile(path: "assets/pointer-only.bin", oid: "abc123", size: 1_048_576, isCheckedOut: false, isDownloaded: false),
        ])
    }

    func testLFSFilesJSONWhenEmptyIsNull() throws {
        XCTAssertEqual(try LFSParser.parseFiles(Data("{\n \"files\": null\n}\n".utf8)), [])
        XCTAssertThrowsError(try LFSParser.parseFiles(Data("not json".utf8)))
    }

    func testLFSLocksJSON() throws {
        let json = """
        [
          {"id": "17", "path": "assets/logo.psd", "owner": {"name": "Test User"}, "locked_at": "2024-05-17T15:49:06Z"},
          {"id": "18", "path": "assets/space name.psd", "locked_at": "2024-05-18T01:02:03+09:00"}
        ]
        """
        XCTAssertEqual(try LFSParser.parseLocks(Data(json.utf8)), [
            LFSLock(id: "17", path: "assets/logo.psd", ownerName: "Test User", lockedAt: "2024-05-17T15:49:06Z"),
            LFSLock(id: "18", path: "assets/space name.psd", ownerName: nil, lockedAt: "2024-05-18T01:02:03+09:00"),
        ])
        XCTAssertEqual(try LFSParser.parseLocks(Data("[]".utf8)), [])
        XCTAssertEqual(try LFSParser.parseLocks(Data("null".utf8)), [])
        XCTAssertThrowsError(try LFSParser.parseLocks(Data("{\"oops\": 1}".utf8)))
    }

    func testTrackedPatterns() {
        let text = """
        Listing tracked patterns
            *.psd (.gitattributes)
            assets/big files/*.bin (assets/.gitattributes)
        Listing excluded patterns
            *.skip (.gitattributes)

        """
        XCTAssertEqual(LFSParser.parseTrackedPatterns(text), [
            LFSTrackedPattern(pattern: "*.psd", source: ".gitattributes", isExcluded: false),
            LFSTrackedPattern(pattern: "assets/big files/*.bin", source: "assets/.gitattributes", isExcluded: false),
            LFSTrackedPattern(pattern: "*.skip", source: ".gitattributes", isExcluded: true),
        ])
        // 見出しの文言に頼らず、見出しの並びだけで判断する。
        XCTAssertEqual(LFSParser.parseTrackedPatterns("追跡中\n    *.psd (.gitattributes)\n除外\n").map(\.isExcluded), [false])
        XCTAssertEqual(LFSParser.parseTrackedPatterns("Listing tracked patterns\nListing excluded patterns\n"), [])
        XCTAssertEqual(LFSParser.parseTrackedPatterns(""), [])
    }
}
