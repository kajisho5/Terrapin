import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 一時フォルダに本物のリポジトリを作って `DiffService` を確かめるテスト。名前はすべて架空。
final class DiffServiceIntegrationTests: XCTestCase {
    private var root = ""
    private var runner: GitRunner!
    private var service: DiffService!

    override func setUp() async throws {
        guard let git = GitBinaryLocator().locate() ?? ["/usr/bin/git", "/bin/git"].first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("git が見つからない")
        }
        // 利用者の設定に左右されないよう、設定ファイルを読ませない。
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_AUTHOR_NAME"] = "Test User"
        environment["GIT_AUTHOR_EMAIL"] = "test@example.invalid"
        environment["GIT_COMMITTER_NAME"] = "Test User"
        environment["GIT_COMMITTER_EMAIL"] = "test@example.invalid"
        runner = GitRunner(gitPath: git, environment: environment)
        service = DiffService(runner: runner)

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-test-\(UUID().uuidString)")
        let repo = base.appendingPathComponent("サンプル 店舗")   // 空白と日本語を含む場所に作る
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        root = PathKey.normalize(repo)
        try await runner.run(["init", "-b", "main"], in: root)
    }

    override func tearDown() async throws {
        if !root.isEmpty {
            try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent)
        }
    }

    private func write(_ relativePath: String, _ text: String) throws {
        try write(relativePath, Data(text.utf8))
    }

    private func write(_ relativePath: String, _ data: Data) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func commitAll(_ message: String) async throws {
        try await runner.run(["add", "-A"], in: root)
        try await runner.run(["commit", "-m", message], in: root)
    }

    private func line(_ kind: DiffLine.Kind, _ old: Int?, _ new: Int?, _ text: String, noNewline: Bool = false) -> DiffLine {
        DiffLine(kind: kind, oldNumber: old, newNumber: new, text: text, noNewlineAtEnd: noNewline)
    }

    /// PNG の先頭に似せた、NUL を含むバイト列。
    private func binaryData(_ marker: UInt8) -> Data {
        Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, marker, 0xFF, 0x00])
    }

    private let tenLines = (1...10).map { "line \($0)\n" }.joined()

    // MARK: - 未ステージ

    func testUnstagedDiff() async throws {
        try write("Sources/Cart/CartView.swift", tenLines)
        try write("ドキュメント/設計 メモ.md", "概要\n合計は100円です\n")
        try write("stable/keep.txt", "v1\n")
        try await commitAll("first")

        // 2 行目を書き換え、9 行目のあとに 1 行足す（離れているのでハンクは 2 つに分かれる）。
        let edited = tenLines
            .replacingOccurrences(of: "line 2\n", with: "line two\n")
            .replacingOccurrences(of: "line 9\n", with: "line 9\nline 9.5\n")
        try write("Sources/Cart/CartView.swift", edited)
        try write("ドキュメント/設計 メモ.md", "概要\n合計は2500円です\n")
        try write("scratch notes.txt", "memo\n")   // 未追跡は含まれない

        let files = try await service.unstagedDiff(root: root)
        XCTAssertEqual(files.map(\.path), ["Sources/Cart/CartView.swift", "ドキュメント/設計 メモ.md"])
        XCTAssertEqual(files.map(\.kind), [.modified, .modified])

        XCTAssertEqual(files[0].hunks, [
            DiffHunk(oldStart: 1, oldCount: 5, newStart: 1, newCount: 5, lines: [
                line(.context, 1, 1, "line 1"),
                line(.deleted, 2, nil, "line 2"),
                line(.added, nil, 2, "line two"),
                line(.context, 3, 3, "line 3"),
                line(.context, 4, 4, "line 4"),
                line(.context, 5, 5, "line 5"),
            ]),
            // 2 つ目のハンクには、git が直前の行（字下げのない行）を見出しとして付ける。
            DiffHunk(oldStart: 7, oldCount: 4, newStart: 7, newCount: 5, heading: "line 6", lines: [
                line(.context, 7, 7, "line 7"),
                line(.context, 8, 8, "line 8"),
                line(.context, 9, 9, "line 9"),
                line(.added, nil, 10, "line 9.5"),
                line(.context, 10, 11, "line 10"),
            ]),
        ])
        XCTAssertEqual(files[1], FileDiff(oldPath: "ドキュメント/設計 メモ.md", newPath: "ドキュメント/設計 メモ.md", kind: .modified, hunks: [
            DiffHunk(oldStart: 1, oldCount: 2, newStart: 1, newCount: 2, lines: [
                line(.context, 1, 1, "概要"),
                line(.deleted, 2, nil, "合計は100円です"),
                line(.added, nil, 2, "合計は2500円です"),
            ]),
        ]))

        let staged = try await service.stagedDiff(root: root)
        XCTAssertEqual(staged, [])
    }

    func testCleanRepositoryHasNoDiff() async throws {
        try write("README.md", "hello\n")
        try await commitAll("first")
        let unstaged = try await service.unstagedDiff(root: root)
        let staged = try await service.stagedDiff(root: root)
        let againstHead = try await service.diffAgainstHead(root: root, path: "README.md")
        XCTAssertEqual(unstaged, [])
        XCTAssertEqual(staged, [])
        XCTAssertEqual(againstHead, [])
    }

    // MARK: - ステージ済み

    func testStagedDiffWithEveryKind() async throws {
        try write("README.md", "hello\n")
        try write("Sources/Legacy/OldCart.swift", "struct OldCart {}\n")
        try write("docs/old name.md", "この文書は名前を変える予定です。内容は変えません。\n")
        try write("docs/guide b/下書き.md", "一行目\n二行目\n三行目\n四行目\n")
        try write("Assets/logo.png", binaryData(1))
        try await commitAll("first")

        try write("README.md", "hello\nworld\n")                                           // 変更
        try write("Sources/Cart/BadgeLabel.swift", "struct BadgeLabel {}\n")              // 追加
        try write("Assets/logo.png", binaryData(2))                                       // バイナリの変更
        try write("画像/アイコン 1.png", binaryData(3))                                      // バイナリの追加
        try await runner.run(["add", "-A"], in: root)
        try await runner.run(["rm", "-q", "Sources/Legacy/OldCart.swift"], in: root)      // 削除
        try await runner.run(["mv", "docs/old name.md", "docs/new name.md"], in: root)    // 中身を変えないリネーム
        try await runner.run(["mv", "docs/guide b/下書き.md", "docs/guide b/清書.md"], in: root)
        try write("docs/guide b/清書.md", "一行目\n二行目\n三行目\n四行目（改）\n")          // 中身も変えるリネーム
        try await runner.run(["add", "-A"], in: root)

        let files = try await service.stagedDiff(root: root)
        let byPath = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
        XCTAssertEqual(files.count, 7)

        XCTAssertEqual(byPath["README.md"]?.kind, .modified)
        XCTAssertEqual(byPath["README.md"]?.hunks.first?.lines, [
            line(.context, 1, 1, "hello"),
            line(.added, nil, 2, "world"),
        ])

        XCTAssertEqual(byPath["Sources/Cart/BadgeLabel.swift"], FileDiff(
            oldPath: nil, newPath: "Sources/Cart/BadgeLabel.swift", kind: .added, hunks: [
                DiffHunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: 1, lines: [line(.added, nil, 1, "struct BadgeLabel {}")]),
            ], newMode: "100644"
        ))
        XCTAssertEqual(byPath["Sources/Legacy/OldCart.swift"], FileDiff(
            oldPath: "Sources/Legacy/OldCart.swift", newPath: nil, kind: .deleted, hunks: [
                DiffHunk(oldStart: 1, oldCount: 1, newStart: 0, newCount: 0, lines: [line(.deleted, 1, nil, "struct OldCart {}")]),
            ], oldMode: "100644"
        ))
        XCTAssertEqual(byPath["docs/new name.md"], FileDiff(oldPath: "docs/old name.md", newPath: "docs/new name.md", kind: .renamed))

        let renamedWithChange = try XCTUnwrap(byPath["docs/guide b/清書.md"])
        XCTAssertEqual(renamedWithChange.oldPath, "docs/guide b/下書き.md")
        XCTAssertEqual(renamedWithChange.kind, .renamed)
        XCTAssertEqual(renamedWithChange.hunks.first?.lines.suffix(2), [
            line(.deleted, 4, nil, "四行目"),
            line(.added, nil, 4, "四行目（改）"),
        ])

        XCTAssertEqual(byPath["Assets/logo.png"], FileDiff(oldPath: "Assets/logo.png", newPath: "Assets/logo.png", kind: .binary))
        XCTAssertEqual(byPath["画像/アイコン 1.png"], FileDiff(oldPath: nil, newPath: "画像/アイコン 1.png", kind: .binary, newMode: "100644"))

        let unstaged = try await service.unstagedDiff(root: root)
        XCTAssertEqual(unstaged, [])
    }

    func testNoNewlineAtEndOfFile() async throws {
        try write("notes.txt", "one\ntwo")
        try await commitAll("first")
        try write("notes.txt", "one\ntwo!")
        var files = try await service.unstagedDiff(root: root)
        XCTAssertEqual(files.first?.hunks, [
            DiffHunk(oldStart: 1, oldCount: 2, newStart: 1, newCount: 2, lines: [
                line(.context, 1, 1, "one"),
                line(.deleted, 2, nil, "two", noNewline: true),
                line(.added, nil, 2, "two!", noNewline: true),
            ]),
        ])

        // 末尾に改行を足しただけの変更。
        try write("notes.txt", "one\ntwo\n")
        files = try await service.unstagedDiff(root: root)
        XCTAssertEqual(files.first?.hunks.first?.lines, [
            line(.context, 1, 1, "one"),
            line(.deleted, 2, nil, "two", noNewline: true),
            line(.added, nil, 2, "two"),
        ])
    }

    // MARK: - HEAD との差分

    func testDiffAgainstHeadCombinesStagedAndUnstaged() async throws {
        try write("Sources/Cart/CartView.swift", "v1\nkeep\n")
        try write("other.txt", "v1\n")
        try await commitAll("first")

        try write("Sources/Cart/CartView.swift", "v2\nkeep\n")
        try await runner.run(["add", "-A"], in: root)
        try write("Sources/Cart/CartView.swift", "v2\nkeep\nv3\n")   // ステージのあとにさらに変更
        try write("other.txt", "v2\n")

        let files = try await service.diffAgainstHead(root: root, path: "Sources/Cart/CartView.swift")
        XCTAssertEqual(files, [
            FileDiff(oldPath: "Sources/Cart/CartView.swift", newPath: "Sources/Cart/CartView.swift", kind: .modified, hunks: [
                DiffHunk(oldStart: 1, oldCount: 2, newStart: 1, newCount: 3, lines: [
                    line(.deleted, 1, nil, "v1"),
                    line(.added, nil, 1, "v2"),
                    line(.context, 2, 2, "keep"),
                    line(.added, nil, 3, "v3"),
                ]),
            ]),
        ])
    }

    func testDiffAgainstHeadTreatsPathLiterally() async throws {
        // `*` や `[ ]` を含む名前でも、ほかのファイルを巻き込まない。
        try write("メモ [1].txt", "v1\n")
        try write("メモ 1.txt", "v1\n")
        try write("*.txt", "v1\n")
        try await commitAll("first")
        try write("メモ [1].txt", "v2\n")
        try write("メモ 1.txt", "v2\n")
        try write("*.txt", "v2\n")

        let bracket = try await service.diffAgainstHead(root: root, path: "メモ [1].txt")
        XCTAssertEqual(bracket.map(\.path), ["メモ [1].txt"])
        let star = try await service.diffAgainstHead(root: root, path: "*.txt")
        XCTAssertEqual(star.map(\.path), ["*.txt"])
    }

    func testDiffAgainstHeadBeforeFirstCommit() async throws {
        try write("README.md", "hello\n")
        try await runner.run(["add", "README.md"], in: root)
        let files = try await service.diffAgainstHead(root: root, path: "README.md")
        XCTAssertEqual(files, [
            FileDiff(oldPath: nil, newPath: "README.md", kind: .added, hunks: [
                DiffHunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: 1, lines: [line(.added, nil, 1, "hello")]),
            ], newMode: "100644"),
        ])
    }

    // MARK: - コミット

    func testCommitDiff() async throws {
        try write("README.md", "hello\n")
        try write("ドキュメント/設計 メモ.md", "v1\n")
        try await commitAll("first")
        try write("README.md", "hello\nworld\n")
        try await runner.run(["mv", "ドキュメント/設計 メモ.md", "ドキュメント/設計 メモ 改.md"], in: root)
        try await commitAll("second")

        // 最初のコミットは、全部が追加として出る。
        let first = try await service.commitDiff(root: root, commit: "HEAD~1")
        XCTAssertEqual(first.map(\.path), ["README.md", "ドキュメント/設計 メモ.md"])
        XCTAssertEqual(first.map(\.kind), [.added, .added])
        XCTAssertEqual(first.map(\.oldPath), [nil, nil])

        let second = try await service.commitDiff(root: root, commit: "HEAD")
        XCTAssertEqual(second, [
            FileDiff(oldPath: "README.md", newPath: "README.md", kind: .modified, hunks: [
                DiffHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 2, lines: [
                    line(.context, 1, 1, "hello"),
                    line(.added, nil, 2, "world"),
                ]),
            ]),
            FileDiff(oldPath: "ドキュメント/設計 メモ.md", newPath: "ドキュメント/設計 メモ 改.md", kind: .renamed),
        ])

        // ハッシュでも、ブランチ名でも同じ結果になる。
        let hash = String(decoding: try await runner.run(["rev-parse", "HEAD"], in: root).stdout, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let byHash = try await service.commitDiff(root: root, commit: hash)
        let byBranch = try await service.commitDiff(root: root, commit: "main")
        XCTAssertEqual(byHash, second)
        XCTAssertEqual(byBranch, second)
    }

    func testCommitDiffOfMergeUsesFirstParent() async throws {
        try write("base.txt", "base\n")
        try await commitAll("base")
        try await runner.run(["checkout", "-q", "-b", "feature/cart-badge"], in: root)
        try write("Sources/Cart/BadgeLabel.swift", "struct BadgeLabel {}\n")
        try await commitAll("feature")
        try await runner.run(["checkout", "-q", "main"], in: root)
        try write("main-only.txt", "main\n")
        try await commitAll("main")
        try await runner.run(["merge", "--no-ff", "-m", "merge", "feature/cart-badge"], in: root)

        // main から見て、マージで入ってきたのは BadgeLabel.swift だけ。
        let files = try await service.commitDiff(root: root, commit: "HEAD")
        XCTAssertEqual(files.map(\.path), ["Sources/Cart/BadgeLabel.swift"])
        XCTAssertEqual(files.map(\.kind), [.added])
    }

    func testCompareDiffBetweenTwoCommits() async throws {
        try write("README.md", "hello\n")
        try write("Sources/Legacy/OldCart.swift", "final class OldCart {}\n")
        try await commitAll("first")
        try await runner.run(["tag", "-a", "-m", "最初の公開", "v0.1.0"], in: root)
        try write("README.md", "hello\nworld\n")
        try await commitAll("second")
        try FileManager.default.removeItem(atPath: root + "/Sources/Legacy/OldCart.swift")
        try write("ドキュメント/設計 メモ.md", "概要\n")
        try await commitAll("third")

        // 注釈つきタグからブランチへ: 間の 2 件ぶんの変更がまとめて出る。
        let forward = try await service.compareDiff(root: root, base: "v0.1.0", target: "main")
        XCTAssertEqual(forward.map(\.path), ["README.md", "Sources/Legacy/OldCart.swift", "ドキュメント/設計 メモ.md"])
        XCTAssertEqual(forward.map(\.kind), [.modified, .deleted, .added])
        XCTAssertEqual(forward[0].hunks, [
            DiffHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 2, lines: [
                line(.context, 1, 1, "hello"),
                line(.added, nil, 2, "world"),
            ]),
        ])

        // 向きを入れ替えると、逆の変更になる。
        let backward = try await service.compareDiff(root: root, base: "HEAD", target: "HEAD~2")
        XCTAssertEqual(backward.map(\.kind), [.modified, .added, .deleted])

        // 同じコミット同士は差が無い。作業ツリーの変更は含まれない。
        try write("README.md", "編集中\n")
        let same = try await service.compareDiff(root: root, base: "HEAD", target: "main")
        XCTAssertEqual(same, [])
    }

    func testCompareDiffRefusesUnknownOrOptionLikeNames() async throws {
        try write("README.md", "hello\n")
        try await commitAll("first")
        for (base, target) in [("no-such-branch", "main"), ("main", "--output=leak.txt"), ("--output=leak.txt", "main")] {
            do {
                _ = try await service.compareDiff(root: root, base: base, target: target)
                XCTFail("比べられないはず: \(base) \(target)")
            } catch let error as GitError {
                XCTAssertNotEqual(error.exitCode, 0)
                XCTAssertFalse(error.stderr.isEmpty)
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/leak.txt"))
    }

    func testCommitDiffOfUnknownCommitThrowsGitError() async throws {
        try write("README.md", "hello\n")
        try await commitAll("first")
        for name in ["no-such-branch", "--output=leak.txt"] {
            do {
                _ = try await service.commitDiff(root: root, commit: name)
                XCTFail("存在しないコミットでは失敗するはず: \(name)")
            } catch let error as GitError {
                XCTAssertNotEqual(error.exitCode, 0)
                XCTAssertFalse(error.stderr.isEmpty)
            }
        }
        // オプションに見える名前を渡しても、オプションとして解釈されない。
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/leak.txt"))
    }

    // MARK: - 未追跡

    func testUntrackedDiffMatchesWhatGitReportsAfterAdd() async throws {
        try write("README.md", "hello\n")
        try await commitAll("first")

        let samples: [(path: String, data: Data)] = [
            ("ドキュメント/設計 メモ.md", Data("# 設計メモ\n\n合計は100円です 👍🏽\n".utf8)),
            ("no newline.txt", Data("one\ntwo".utf8)),
            ("windows.txt", Data("one\r\ntwo\r\n".utf8)),
            ("blank lines.txt", Data("\n\n".utf8)),
            ("empty.txt", Data()),
            ("画像/アイコン 1.png", binaryData(7)),
        ]
        for sample in samples {
            try write(sample.path, sample.data)
        }
        var untracked: [String: FileDiff] = [:]
        for sample in samples {
            untracked[sample.path] = try await service.untrackedDiff(root: root, path: sample.path)
        }

        XCTAssertEqual(untracked["no newline.txt"], FileDiff(oldPath: nil, newPath: "no newline.txt", kind: .added, hunks: [
            DiffHunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: 2, lines: [
                line(.added, nil, 1, "one"),
                line(.added, nil, 2, "two", noNewline: true),
            ]),
        ], newMode: "100644"))
        XCTAssertEqual(untracked["windows.txt"]?.hunks.first?.lines.map(\.text), ["one\r", "two\r"])
        XCTAssertEqual(untracked["empty.txt"], FileDiff(oldPath: nil, newPath: "empty.txt", kind: .added, newMode: "100644"))
        XCTAssertEqual(
            untracked["画像/アイコン 1.png"], FileDiff(oldPath: nil, newPath: "画像/アイコン 1.png", kind: .binary, newMode: "100644")
        )

        // ステージしたあとに git が出す差分と、1 件ずつ完全に一致すること。
        try await runner.run(["add", "-A"], in: root)
        let staged = try await service.stagedDiff(root: root)
        XCTAssertEqual(staged.count, samples.count)
        for file in staged {
            XCTAssertEqual(untracked[file.path], file, file.path)
        }
    }

    func testUntrackedDiffOfMissingFileThrows() async throws {
        do {
            _ = try await service.untrackedDiff(root: root, path: "no such file.txt")
            XCTFail("無いファイルでは失敗するはず")
        } catch {
            XCTAssertFalse(error is GitError)
        }
    }

    func testUntrackedSymbolicLinkShowsItsTarget() async throws {
        try write("README.md", "hello\n")
        try FileManager.default.createSymbolicLink(atPath: root + "/リンク.md", withDestinationPath: "README.md")
        let untracked = try await service.untrackedDiff(root: root, path: "リンク.md")
        XCTAssertEqual(untracked.hunks.first?.lines, [line(.added, nil, 1, "README.md", noNewline: true)])

        try await runner.run(["add", "リンク.md"], in: root)
        let staged = try await service.stagedDiff(root: root)
        XCTAssertEqual(staged, [untracked])
    }

    // MARK: - 利用者の設定

    func testOutputDoesNotDependOnUserDiffSettings() async throws {
        try write("README.md", "hello\n")
        try write("docs/old name.md", "この文書は名前を変える予定です。内容は変えません。\n")
        try await commitAll("first")
        try write("README.md", "hello\nworld\n")
        try await runner.run(["mv", "docs/old name.md", "docs/new name.md"], in: root)
        try await runner.run(["add", "-A"], in: root)
        let expected = try await service.stagedDiff(root: root)
        XCTAssertEqual(expected.map(\.kind), [.modified, .renamed])

        // 出力の形を変える設定を入れても、結果は変わらない。
        for setting in ["diff.noprefix=true", "diff.mnemonicPrefix=true", "diff.renames=false", "color.ui=always", "color.diff=always"] {
            let parts = setting.split(separator: "=").map(String.init)
            try await runner.run(["config", parts[0], parts[1]], in: root)
        }
        let staged = try await service.stagedDiff(root: root)
        let againstHead = try await service.diffAgainstHead(root: root, path: "README.md")
        XCTAssertEqual(staged, expected)
        XCTAssertEqual(againstHead, [expected[0]])

        try await runner.run(["commit", "-m", "second"], in: root)
        let commit = try await service.commitDiff(root: root, commit: "HEAD")
        XCTAssertEqual(commit, expected)
    }

    func testReadingDiffDoesNotRewriteIndex() async throws {
        try write("README.md", "hello\n")
        try await commitAll("first")
        // 更新時刻だけ変えると、通常の git diff は索引を書き直す。読み取り専用の実行では書き直さないこと。
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 120)], ofItemAtPath: root + "/README.md")
        let index = root + "/.git/index"
        let before = try Data(contentsOf: URL(fileURLWithPath: index))
        _ = try await service.unstagedDiff(root: root)
        _ = try await service.diffAgainstHead(root: root, path: "README.md")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: index)), before)
    }

    func testErrorOutsideRepositoryIsNotSwallowed() async throws {
        let outside = (root as NSString).deletingLastPathComponent
        do {
            _ = try await service.diffAgainstHead(root: outside, path: "README.md")
            XCTFail("リポジトリの外では失敗するはず")
        } catch let error as GitError {
            XCTAssertEqual(error.kind, .notARepository)
        }
    }
}
