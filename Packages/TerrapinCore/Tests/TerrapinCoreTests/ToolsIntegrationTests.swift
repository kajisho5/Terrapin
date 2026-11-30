import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// Blame・Bisect・掃除・書き出し・パッチ・ファイル操作を、一時フォルダの本物のリポジトリで確かめるテスト。名前はすべて架空。
final class ToolsIntegrationTests: XCTestCase {
    private var root = ""
    private var base = ""
    private var gitPath = ""
    private var runner: GitRunner!

    override func setUp() async throws {
        guard let git = GitBinaryLocator().locate() ?? ["/usr/bin/git", "/bin/git"].first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("git が見つからない")
        }
        gitPath = git
        runner = makeRunner()
        base = PathKey.normalize(FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-tools-\(UUID().uuidString)"))
        let repo = (base as NSString).appendingPathComponent("サンプル 店舗")   // 空白と日本語を含む場所に作る
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        root = PathKey.normalize(URL(fileURLWithPath: repo))
        try await runner.run(["init", "-b", "main"], in: root)
    }

    override func tearDown() async throws {
        if !base.isEmpty { try? FileManager.default.removeItem(atPath: base) }
    }

    // MARK: 準備

    /// 利用者の設定に左右されないよう、設定ファイルを読ませない。作者は架空の人物。
    private func makeRunner(name: String = "Test User", email: String = "test@example.invalid", date: String? = nil) -> GitRunner {
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_AUTHOR_NAME"] = name
        environment["GIT_AUTHOR_EMAIL"] = email
        environment["GIT_COMMITTER_NAME"] = name
        environment["GIT_COMMITTER_EMAIL"] = email
        if let date {
            environment["GIT_AUTHOR_DATE"] = date
            environment["GIT_COMMITTER_DATE"] = date
        }
        return GitRunner(gitPath: gitPath, environment: environment)
    }

    private func write(_ relativePath: String, _ text: String) throws {
        let url = URL(fileURLWithPath: root).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ relativePath: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: root).appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: (root as NSString).appendingPathComponent(relativePath))
    }

    @discardableResult
    private func commitAll(_ message: String, with git: GitRunner? = nil) async throws -> String {
        let git = git ?? runner!
        try await git.run(["add", "-A"], in: root)
        try await git.run(["commit", "-m", message], in: root)
        return try await head()
    }

    private func head() async throws -> String {
        try await output(["rev-parse", "HEAD"])
    }

    private func output(_ arguments: [String]) async throws -> String {
        let result = try await runner.run(arguments, in: root)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func trackedFiles() async throws -> [String] {
        try await output(["ls-files"]).split(separator: "\n").map(String.init)
    }

    // MARK: blame

    func testBlameWithSeveralCommitsAuthorsAndUncommittedLine() async throws {
        let alice = makeRunner(name: "Alice Sample", email: "alice@example.invalid", date: "2024-03-01T10:00:00+0900")
        let bob = makeRunner(name: "Bob Sample", email: "bob@example.invalid", date: "2024-03-02T10:00:00+0900")
        try write("Sources/Cart/CartView.swift", "struct CartView {\n    var total = 0\n}\n")
        let first = try await commitAll("カートの表示を追加", with: alice)
        try write("Sources/Cart/CartView.swift", "struct CartView {\n    var total = 0\n    var count = 0\n}\n")
        let second = try await commitAll("Add item count", with: bob)
        try write("Sources/Cart/CartView.swift", "struct CartView {\n    var total = 0\n    var count = 0\n    var draft = true\n}\n")   // コミットしない

        let service = BlameService(runner: runner)
        let lines = try await service.blame(root: root, path: "Sources/Cart/CartView.swift")
        XCTAssertEqual(lines.map(\.lineNumber), [1, 2, 3, 4, 5])
        XCTAssertEqual(lines.map(\.text), ["struct CartView {", "    var total = 0", "    var count = 0", "    var draft = true", "}"])
        XCTAssertEqual(lines.map(\.isUncommitted), [false, false, false, true, false])
        XCTAssertEqual(lines[0].commit, first)
        XCTAssertEqual(lines[0].authorName, "Alice Sample")
        XCTAssertEqual(lines[0].authorEmail, "alice@example.invalid")
        XCTAssertEqual(lines[0].summary, "カートの表示を追加")
        XCTAssertEqual(lines[0].originalPath, "Sources/Cart/CartView.swift")
        XCTAssertEqual(lines[0].authorDate, ISO8601DateFormatter().date(from: "2024-03-01T10:00:00+09:00"))
        XCTAssertEqual(lines[2].commit, second)
        XCTAssertEqual(lines[2].authorName, "Bob Sample")
        XCTAssertEqual(lines[2].summary, "Add item count")
        XCTAssertEqual(lines[2].originalLineNumber, 3)
        XCTAssertEqual(lines[4].commit, first)           // 閉じ括弧は最初のコミットのまま
        XCTAssertEqual(lines[4].originalLineNumber, 3)
        XCTAssertEqual(lines[3].commit, String(repeating: "0", count: 40))

        // 任意のコミット時点: 最初のコミットの時点では 3 行だけで、全部 Alice。
        let atFirst = try await service.blame(root: root, path: "Sources/Cart/CartView.swift", options: BlameOptions(revision: first))
        XCTAssertEqual(atFirst.map(\.text), ["struct CartView {", "    var total = 0", "}"])
        XCTAssertTrue(atFirst.allSatisfy { $0.commit == first && $0.authorName == "Alice Sample" })
        // HEAD 指定では、コミットしていない行は出ない。
        let atHead = try await service.blame(root: root, path: "Sources/Cart/CartView.swift", options: BlameOptions(revision: "HEAD"))
        XCTAssertEqual(atHead.count, 4)
        XCTAssertTrue(atHead.allSatisfy { !$0.isUncommitted })
    }

    func testBlameWithJapaneseFileName() async throws {
        try write("ドキュメント/設計 メモ.md", "# 設計メモ\n日本語の本文\n")
        let commit = try await commitAll("設計メモを追加")
        let lines = try await BlameService(runner: runner).blame(root: root, path: "ドキュメント/設計 メモ.md")
        XCTAssertEqual(lines.map(\.text), ["# 設計メモ", "日本語の本文"])
        XCTAssertEqual(lines.map(\.commit), [commit, commit])
        XCTAssertEqual(lines[0].originalPath, "ドキュメント/設計 メモ.md")
        XCTAssertEqual(lines[0].authorName, "Test User")
    }

    func testBlameIgnoreWhitespaceOption() async throws {
        let alice = makeRunner(name: "Alice Sample", email: "alice@example.invalid")
        let bob = makeRunner(name: "Bob Sample", email: "bob@example.invalid")
        try write("Sources/Cart/Checkout.swift", "if ready {\n    run()\n}\n")
        let first = try await commitAll("Add checkout", with: alice)
        try write("Sources/Cart/Checkout.swift", "if ready {\n\t\trun()\n}\n")   // 字下げだけ変える
        let second = try await commitAll("Reindent", with: bob)

        let service = BlameService(runner: runner)
        let plain = try await service.blame(root: root, path: "Sources/Cart/Checkout.swift")
        XCTAssertEqual(plain[1].commit, second)
        let ignoring = try await service.blame(root: root, path: "Sources/Cart/Checkout.swift", options: BlameOptions(ignoreWhitespace: true))
        XCTAssertEqual(ignoring[1].commit, first)
        XCTAssertEqual(ignoring[1].authorName, "Alice Sample")
    }

    func testBlameFollowsMovedLines() async throws {
        let alice = makeRunner(name: "Alice Sample", email: "alice@example.invalid")
        let bob = makeRunner(name: "Bob Sample", email: "bob@example.invalid")
        let top = "alpha line describing the first block\nbeta line describing the second block\n"
        let bottom = "gamma line describing the third block\ndelta line describing the fourth block\n"
        try write("Sources/Cart/Order.txt", top + bottom)
        let first = try await commitAll("Add order text", with: alice)
        try write("Sources/Cart/Order.txt", bottom + top)   // 前半と後半を入れ替える
        let second = try await commitAll("Swap blocks", with: bob)

        let service = BlameService(runner: runner)
        let plain = try await service.blame(root: root, path: "Sources/Cart/Order.txt")
        XCTAssertEqual(plain.map(\.commit).filter { $0 == second }.count, 2)   // 入れ替えで動いた 2 行は Bob のものになる
        let moved = try await service.blame(root: root, path: "Sources/Cart/Order.txt", options: BlameOptions(detectMovedLines: true))
        XCTAssertEqual(moved.map(\.commit), [first, first, first, first])
        let copied = try await service.blame(root: root, path: "Sources/Cart/Order.txt", options: BlameOptions(detectCopiedLines: true))
        XCTAssertEqual(copied.count, 4)
    }

    func testBlameAtCommitOfFileMissingFromWorkingTree() async throws {
        try write("Sources/Legacy/OldCart.swift", "// 古い実装\nfinal class OldCart {}\n")
        let first = try await commitAll("古い実装を追加")
        try FileManager.default.removeItem(atPath: (root as NSString).appendingPathComponent("Sources/Legacy/OldCart.swift"))
        try await commitAll("古い実装を削除")
        XCTAssertFalse(exists("Sources/Legacy/OldCart.swift"))

        let lines = try await BlameService(runner: runner).blame(
            root: root, path: "Sources/Legacy/OldCart.swift", options: BlameOptions(revision: first)
        )
        XCTAssertEqual(lines.map(\.text), ["// 古い実装", "final class OldCart {}"])
        XCTAssertTrue(lines.allSatisfy { $0.commit == first && !$0.isUncommitted })
    }

    func testBlameRefusesOptionLikeRevision() async throws {
        try write("A.txt", "x\n")
        try await commitAll("first")
        do {
            _ = try await BlameService(runner: runner).blame(root: root, path: "A.txt", options: BlameOptions(revision: "--contents=/etc/passwd"))
            XCTFail("オプションに見える指定は断られるはず")
        } catch is ToolsInputError {}
    }

    // MARK: bisect

    /// c1〜c10 のうち、c7 で `status.txt` が壊れる履歴を作る。
    private func makeBisectHistory() async throws -> [String] {
        var commits: [String] = []
        for number in 1...10 {
            try write("status.txt", number >= 7 ? "broken\n" : "fine \(number)\n")
            try write("counter.txt", "\(number)\n")
            commits.append(try await commitAll("c\(number)"))
        }
        return commits
    }

    func testBisectRunsToTheCulpritAndResets() async throws {
        let commits = try await makeBisectHistory()
        let service = BisectService(runner: runner)

        var result = try await service.start(root: root, bad: commits[9], good: [commits[0]])
        var steps = 0
        guard case let .continuing(firstNext, left, estimated) = result else { return XCTFail("始めてすぐは確定しないはず: \(result)") }
        XCTAssertTrue(commits.contains(firstNext))
        XCTAssertGreaterThan(left, 0)
        XCTAssertGreaterThan(estimated, 0)

        while case let .continuing(next, _, _) = result {
            steps += 1
            XCTAssertLessThan(steps, 8, "10 件の履歴で 8 回以上かかるのはおかしい")
            let headNow = try await head()
            XCTAssertEqual(next, headNow)   // 次に調べるコミットは取り出し済み
            let verdict: BisectVerdict = try read("status.txt") == "broken\n" ? .bad : .good
            result = try await service.mark(root: root, verdict)
        }
        XCTAssertEqual(result, .found(commit: commits[6]))   // c7

        try await service.reset(root: root)
        let branch = try await output(["rev-parse", "--abbrev-ref", "HEAD"])
        XCTAssertEqual(branch, "main")
        let refs = try await output(["for-each-ref", "refs/bisect"])
        XCTAssertEqual(refs, "")
    }

    func testBisectSkipMovesToAnotherCommitAndMarkingByRevision() async throws {
        let commits = try await makeBisectHistory()
        let service = BisectService(runner: runner)
        let started = try await service.start(root: root, bad: commits[9], good: [commits[0]])
        guard case let .continuing(firstNext, _, _) = started else { return XCTFail("\(started)") }

        let skipped = try await service.mark(root: root, .skip)
        guard case let .continuing(secondNext, _, _) = skipped else { return XCTFail("\(skipped)") }
        XCTAssertNotEqual(firstNext, secondNext)

        // コミットを名前で指定して印を付ける: c2 は good。
        let marked = try await service.mark(root: root, .good, revision: commits[1])
        if case let .found(commit) = marked { XCTFail("まだ確定しないはず: \(commit)") }
        try await service.reset(root: root)
    }

    func testBisectNeedsAGoodCommitAndRefusesOptionLikeInput() async throws {
        let commits = try await makeBisectHistory()
        let service = BisectService(runner: runner)
        do {
            _ = try await service.start(root: root, bad: commits[9], good: [])
            XCTFail("good が無ければ断られるはず")
        } catch is ToolsInputError {}
        do {
            _ = try await service.start(root: root, bad: "--evil", good: [commits[0]])
            XCTFail("オプションに見える指定は断られるはず")
        } catch is ToolsInputError {}
    }

    func testBisectFinishesImmediatelyWhenBadIsRightAfterGood() async throws {
        let commits = try await makeBisectHistory()
        let service = BisectService(runner: runner)
        let result = try await service.start(root: root, bad: commits[1], good: [commits[0]])
        XCTAssertEqual(result, .found(commit: commits[1]))
        try await service.reset(root: root)
    }

    // MARK: 掃除

    private func makeCleanupRepository() async throws {
        try write(".gitignore", "*.log\nbuild/\n")
        try write("README.md", "# sample-shop\n")
        try await commitAll("first")
        try write("scratch notes.txt", "x\n")
        try write("メモ 一覧.txt", "x\n")
        try write("q\"uote.txt", "x\n")
        try write("tmp dir/a.txt", "x\n")
        try write("debug.log", "x\n")
        try write("build/out.bin", "x\n")
    }

    func testCleanupPreviewListsWithoutRemoving() async throws {
        try await makeCleanupRepository()
        let service = CleanupService(runner: runner)

        let untracked = try await service.preview(root: root)
        XCTAssertEqual(Set(untracked.map(\.path)), ["scratch notes.txt", "メモ 一覧.txt", "q\"uote.txt"])
        XCTAssertTrue(untracked.allSatisfy { !$0.isDirectory })

        let withDirectories = try await service.preview(root: root, options: CleanupOptions(includeDirectories: true))
        XCTAssertEqual(Set(withDirectories.map(\.path)), ["scratch notes.txt", "メモ 一覧.txt", "q\"uote.txt", "tmp dir"])
        XCTAssertEqual(withDirectories.first(where: { $0.path == "tmp dir" })?.isDirectory, true)

        let ignored = try await service.preview(root: root, options: CleanupOptions(target: .ignoredOnly, includeDirectories: true))
        XCTAssertEqual(Set(ignored.map(\.path)), ["debug.log", "build"])

        let both = try await service.preview(root: root, options: CleanupOptions(target: .untrackedAndIgnored, includeDirectories: true))
        XCTAssertEqual(Set(both.map(\.path)), ["scratch notes.txt", "メモ 一覧.txt", "q\"uote.txt", "tmp dir", "debug.log", "build"])

        // お試しでは何も消えない。
        for path in ["scratch notes.txt", "メモ 一覧.txt", "q\"uote.txt", "tmp dir/a.txt", "debug.log", "build/out.bin"] {
            XCTAssertTrue(exists(path), path)
        }
    }

    func testCleanupExecuteRemovesOnlyTheChosenKind() async throws {
        try await makeCleanupRepository()
        let service = CleanupService(runner: runner)

        let removed = try await service.execute(root: root, options: CleanupOptions(target: .untracked, includeDirectories: true))
        XCTAssertEqual(Set(removed.map(\.path)), ["scratch notes.txt", "メモ 一覧.txt", "q\"uote.txt", "tmp dir"])
        for path in ["scratch notes.txt", "メモ 一覧.txt", "q\"uote.txt", "tmp dir"] { XCTAssertFalse(exists(path), path) }
        XCTAssertTrue(exists("debug.log"))      // 無視されたものは残る
        XCTAssertTrue(exists("build/out.bin"))
        XCTAssertTrue(exists("README.md"))      // 追跡中のファイルは触らない

        let ignoredRemoved = try await service.execute(root: root, options: CleanupOptions(target: .ignoredOnly, includeDirectories: true))
        XCTAssertEqual(Set(ignoredRemoved.map(\.path)), ["debug.log", "build"])
        XCTAssertFalse(exists("debug.log"))
        XCTAssertFalse(exists("build"))
        XCTAssertTrue(exists("README.md"))
        let again = try await service.preview(root: root, options: CleanupOptions(target: .untrackedAndIgnored, includeDirectories: true))
        XCTAssertEqual(again, [])
    }

    /// 親のリポジトリに、取り出し済みのサブモジュール vendor/sample-lib を足し、親と中の両方に未追跡のファイルを置く。
    private func makeCleanupRepositoryWithSubmodule() async throws {
        let library = (base as NSString).appendingPathComponent("sample-lib")
        try FileManager.default.createDirectory(atPath: library, withIntermediateDirectories: true)
        try await runner.run(["init", "-b", "main"], in: library)
        try Data("struct Money {}\n".utf8).write(to: URL(fileURLWithPath: library).appendingPathComponent("Money.swift"))
        try await runner.run(["add", "-A"], in: library)
        try await runner.run(["commit", "-m", "Add money"], in: library)

        try write("README.md", "# sample-shop\n")
        try await commitAll("first")
        // ローカルパスのサブモジュールを足すための許可（テストの準備だけ。製品の掃除はこの設定を使わない）。
        try await runner.run(["-c", "protocol.file.allow=always", "submodule", "add", library, "vendor/sample-lib"], in: root)
        try await commitAll("Add submodule")

        try write("top-scratch.txt", "x\n")
        try write("vendor/sample-lib/inner-scratch.txt", "x\n")
        try write("vendor/sample-lib/inner dir/a.txt", "x\n")
    }

    func testCleanupLeavesSubmodulesUnlessIncluded() async throws {
        try await makeCleanupRepositoryWithSubmodule()
        let service = CleanupService(runner: runner)

        // 既定（含めない）では親のものだけ。
        XCTAssertFalse(CleanupOptions().includeSubmodules)
        let topOnly = try await service.preview(root: root, options: CleanupOptions(includeDirectories: true))
        XCTAssertEqual(Set(topOnly.map(\.path)), ["top-scratch.txt"])

        // 含めると、サブモジュールの中のものが最上位からの相対パスで並ぶ。
        let options = CleanupOptions(includeDirectories: true, includeSubmodules: true)
        let all = try await service.preview(root: root, options: options)
        XCTAssertEqual(Set(all.map(\.path)), ["top-scratch.txt", "vendor/sample-lib/inner-scratch.txt", "vendor/sample-lib/inner dir"])
        XCTAssertTrue(exists("vendor/sample-lib/inner-scratch.txt"), "お試しでは消えない")

        let removed = try await service.execute(root: root, options: options)
        XCTAssertEqual(Set(removed.map(\.path)), Set(all.map(\.path)))
        XCTAssertFalse(exists("top-scratch.txt"))
        XCTAssertFalse(exists("vendor/sample-lib/inner-scratch.txt"))
        XCTAssertFalse(exists("vendor/sample-lib/inner dir"))
        XCTAssertTrue(exists("vendor/sample-lib/Money.swift"), "サブモジュールの追跡中のファイルは残る")
    }

    func testCleanupSkipsSubmodulesThatAreNotCheckedOut() async throws {
        try await makeCleanupRepositoryWithSubmodule()
        // 取り出していない状態（deinit で中が空になる）にすると、中は対象にならない。
        try await runner.run(["submodule", "deinit", "-f", "--", "vendor/sample-lib"], in: root)
        let entries = try await CleanupService(runner: runner).preview(
            root: root, options: CleanupOptions(includeDirectories: true, includeSubmodules: true)
        )
        XCTAssertEqual(Set(entries.map(\.path)), ["top-scratch.txt"])
    }

    func testGitlinkPathsReadsOnlySubmoduleRecords() {
        let data = Data("100644 aaaa 0\tREADME.md\u{0}160000 bbbb 0\tvendor/sample lib\u{0}160000 cccc 0\tサブ/部品\u{0}".utf8)
        XCTAssertEqual(CleanupService.gitlinkPaths(data), ["vendor/sample lib", "サブ/部品"])
    }

    // MARK: 書き出し

    private func makeExportRepository() async throws -> String {
        try write("README.md", "# sample-shop\n")
        try write("docs/guide.md", "guide v1\n")
        try write("ドキュメント/設計 メモ.md", "メモ v1\n")
        let commit = try await commitAll("first")
        try write("README.md", "# changed after commit\n")   // 未コミットの変更は書き出しに入らない
        return commit
    }

    private func outputPath(_ name: String) -> String {
        (base as NSString).appendingPathComponent(name)
    }

    /// tar を読み、ファイル名と中身を返す（pax の見出しは除く）。
    private func tarEntries(_ data: Data) -> [String: Data] {
        var entries: [String: Data] = [:]
        var offset = 0
        func field(_ start: Int, _ length: Int) -> Data {
            let slice = data[(data.startIndex + offset + start)..<(data.startIndex + offset + start + length)]
            return Data(slice.prefix { $0 != 0 })
        }
        while offset + 512 <= data.count {
            let name = String(decoding: field(0, 100), as: UTF8.self)
            if name.isEmpty { break }   // 終端
            let size = Int(String(decoding: field(124, 12), as: UTF8.self).trimmingCharacters(in: .whitespaces), radix: 8) ?? 0
            let type = field(156, 1).first.map { Character(UnicodeScalar($0)) } ?? "0"
            let start = data.startIndex + offset + 512
            if type != "g" && type != "x" {
                entries[name] = Data(data[start..<(start + size)])
            }
            offset += 512 + ((size + 511) / 512) * 512
        }
        return entries
    }

    private func gunzip(_ path: String) throws -> Data {
        guard let gzip = ["/usr/bin/gzip", "/bin/gzip", "/usr/local/bin/gzip", "/opt/homebrew/bin/gzip"]
            .first(where: FileManager.default.isExecutableFile(atPath:)) else { throw XCTSkip("gzip が見つからない") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gzip)
        process.arguments = ["-dc", path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return data
    }

    func testExportTarGzWithPrefixAndCommittedContent() async throws {
        _ = try await makeExportRepository()
        let target = outputPath("sample-shop.tar.gz")
        try await ExportService(runner: runner).export(
            root: root, request: ExportRequest(revision: "HEAD", outputPath: target, format: .tarGz, prefix: "sample-shop-1.0")
        )
        let raw = try Data(contentsOf: URL(fileURLWithPath: target))
        XCTAssertEqual(Array(raw.prefix(2)), [0x1F, 0x8B])   // gzip の印
        let entries = tarEntries(try gunzip(target))
        XCTAssertEqual(entries["sample-shop-1.0/README.md"].map { String(decoding: $0, as: UTF8.self) }, "# sample-shop\n")
        XCTAssertEqual(entries["sample-shop-1.0/docs/guide.md"].map { String(decoding: $0, as: UTF8.self) }, "guide v1\n")
        XCTAssertEqual(entries["sample-shop-1.0/ドキュメント/設計 メモ.md"].map { String(decoding: $0, as: UTF8.self) }, "メモ v1\n")
    }

    func testExportZipLimitedToFolder() async throws {
        _ = try await makeExportRepository()
        let formats = try await output(["archive", "--list"]).split(separator: "\n").map(String.init)
        XCTAssertTrue(formats.contains(ExportFormat.zip.rawValue))
        XCTAssertTrue(formats.contains(ExportFormat.tarGz.rawValue))

        let target = outputPath("docs only.zip")
        try await ExportService(runner: runner).export(
            root: root, request: ExportRequest(revision: "HEAD", outputPath: target, format: .zip, paths: ["docs"], prefix: "pkg/")
        )
        let raw = try Data(contentsOf: URL(fileURLWithPath: target))
        XCTAssertEqual(Array(raw.prefix(4)), [0x50, 0x4B, 0x03, 0x04])   // zip の印（PK\3\4）
        // zip のファイル名は圧縮されずに入っている。
        func contains(_ text: String) -> Bool { raw.range(of: Data(text.utf8)) != nil }
        XCTAssertTrue(contains("pkg/docs/guide.md"))
        XCTAssertFalse(contains("README.md"))
        XCTAssertFalse(contains("設計"))
    }

    func testExportOfPastRevisionAndMissingRevision() async throws {
        let first = try await makeExportRepository()
        try write("docs/guide.md", "guide v2\n")
        try await commitAll("second")
        let target = outputPath("old.tar.gz")
        try await ExportService(runner: runner).export(
            root: root, request: ExportRequest(revision: first, outputPath: target, format: .tarGz, paths: ["docs/guide.md"])
        )
        XCTAssertEqual(tarEntries(try gunzip(target))["docs/guide.md"].map { String(decoding: $0, as: UTF8.self) }, "guide v1\n")

        do {
            try await ExportService(runner: runner).export(
                root: root, request: ExportRequest(revision: "no-such-ref", outputPath: outputPath("x.zip"), format: .zip)
            )
            XCTFail("無い参照は失敗するはず")
        } catch is GitError {}
    }

    // MARK: パッチ

    /// main に base、feature に 2 コミット（一方は日本語のファイル名）を作り、main に戻した状態にする。
    private func makePatchHistory() async throws -> (base: String, feature: String) {
        try write("a.txt", "line1\nline2\nline3\n")
        try write("b.txt", "b1\nb2\n")
        let baseCommit = try await commitAll("Add base files")
        try await runner.run(["switch", "-c", "feature"], in: root)
        try write("a.txt", "line1\nline2 edited on feature\nline3\n")
        try await commitAll("Edit a on feature")
        try write("b.txt", "b1\nb2\nb3 added\n")
        try write("メモ.txt", "新しいメモ\n")
        let featureCommit = try await commitAll("Add b3 and memo")
        try await runner.run(["switch", "main"], in: root)
        return (baseCommit, featureCommit)
    }


    private func subjects() async throws -> [String] {
        try await output(["log", "--format=%s"]).split(separator: "\n").map(String.init)
    }

    func testCreatePatchesAndApplyOnAnotherBranch() async throws {
        let (baseCommit, _) = try await makePatchHistory()
        let service = PatchService(runner: runner)
        let directory = outputPath("patches out")

        // コミット範囲で作る（空白を含む出力先）。
        let files = try await service.createPatches(root: root, range: .commits(from: baseCommit, to: "feature"), outputDirectory: directory)
        XCTAssertEqual(files.count, 2)
        XCTAssertTrue(files[0].hasPrefix(directory + "/0001-"), files[0])
        XCTAssertTrue(files[1].hasPrefix(directory + "/0002-"), files[1])
        XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath: $0) })

        // 直近 N 件で作る。
        try await runner.run(["switch", "feature"], in: root)
        let latest = try await service.createPatches(root: root, range: .latest(1), outputDirectory: outputPath("latest"))
        XCTAssertEqual(latest.count, 1)
        XCTAssertTrue(latest[0].contains("0001-Add-b3-and-memo"), latest[0])
        try await runner.run(["switch", "main"], in: root)
        do {
            _ = try await service.createPatches(root: root, range: .latest(0), outputDirectory: directory)
            XCTFail("0 件は断られるはず")
        } catch is ToolsInputError {}

        // 別のブランチへ: 事前確認 → 1 つ適用（コミットはされない）。
        try await runner.run(["switch", "-c", "target"], in: root)
        let check = try await service.check(root: root, patchFile: files[0])
        XCTAssertEqual(check, PatchCheckResult(canApply: true, message: ""))
        try await service.apply(root: root, patchFile: files[0])
        XCTAssertEqual(try read("a.txt"), "line1\nline2 edited on feature\nline3\n")
        let headAfterApply = try await head()
        XCTAssertEqual(headAfterApply, baseCommit)
        try await runner.run(["reset", "--hard"], in: root)

        // 連番を丸ごと取り込む。
        let result = try await service.applyMailbox(root: root, patchFiles: files)
        XCTAssertEqual(result, .completed)
        let applied = try await subjects()
        XCTAssertEqual(applied, ["Add b3 and memo", "Edit a on feature", "Add base files"])
        let difference = try await output(["diff", "feature", "target"])
        XCTAssertEqual(difference, "")
        XCTAssertEqual(try read("メモ.txt"), "新しいメモ\n")
    }

    // MARK: クリップボードのパッチ（Issue #83）

    /// 3 行のファイルをコミットし、2 行目を変えたときの差分（`git diff` の出力）を返す。作業ツリーは元に戻す。
    private func makeClipboardDiff() async throws -> String {
        try write("cart.txt", "line1\nline2\n\nline4\n")
        try await commitAll("Add cart")
        try write("cart.txt", "line1\nline2 edited\n\nline4\n")
        let diff = try await runner.run(["diff"], in: root, readOnly: true)
        try await runner.run(["checkout", "--", "cart.txt"], in: root)
        return String(decoding: diff.stdout, as: UTF8.self)
    }

    /// クリップボードの文字を整えてファイルに書き、既存の「確かめる → 当てる」の道で当てられる。
    /// コピーで起きる崩れ（最後の改行が落ちる、全部の行が CRLF になる、前後に説明や ``` が付く、空の文脈の行の空白が落ちる）を通す。
    func testClipboardPatchAppliesAfterCommonCopyDamage() async throws {
        let diff = try await makeClipboardDiff()
        let service = PatchService(runner: runner)
        let damaged: [(name: String, text: String)] = [
            ("そのまま", diff),
            ("最後の改行なし", String(diff.dropLast())),
            ("全部の行が CRLF", diff.replacingOccurrences(of: "\n", with: "\r\n")),
            ("説明と囲みつき", "この差分を当ててください:\n```diff\n" + diff + "```\nよろしくお願いします"),
            ("空の文脈の行の空白なし", diff.replacingOccurrences(of: "\n \n", with: "\n\n")),
            ("先頭に BOM", "\u{FEFF}" + diff),
        ]
        for item in damaged {
            let file = try ClipboardPatch.write(item.text, parentDirectory: base)
            XCTAssertEqual(PatchDisplay.fileName(file), "clipboard.patch")
            let check = try await service.check(root: root, patchFile: file)
            XCTAssertEqual(check, PatchCheckResult(canApply: true, message: ""), item.name)
            try await service.apply(root: root, patchFile: file)
            XCTAssertEqual(try read("cart.txt"), "line1\nline2 edited\n\nline4\n", item.name)
            try await runner.run(["checkout", "--", "cart.txt"], in: root)
            try ClipboardPatch.remove(file: file)
            XCTAssertFalse(FileManager.default.fileExists(atPath: (file as NSString).deletingLastPathComponent), item.name)
        }
    }

    /// CRLF のファイルの差分（見出しは LF、中身の行は CRLF）は、改行を変えずに渡す。
    func testClipboardPatchKeepsCRLFContentWhenHeadersUseLF() async throws {
        try write("windows.txt", "line1\r\nline2\r\n")
        try await runner.run(["config", "core.autocrlf", "false"], in: root)
        try await commitAll("Add CRLF file")
        try write("windows.txt", "line1\r\nline2 edited\r\n")
        let diff = String(decoding: try await runner.run(["diff"], in: root, readOnly: true).stdout, as: UTF8.self)
        try await runner.run(["checkout", "--", "windows.txt"], in: root)
        XCTAssertTrue(diff.contains("+line2 edited\r\n"), "準備: 中身の行は CRLF")
        XCTAssertEqual(ClipboardPatch.normalized(diff), diff)

        let file = try ClipboardPatch.write(diff, parentDirectory: base)
        try await PatchService(runner: runner).apply(root: root, patchFile: file)
        XCTAssertEqual(try read("windows.txt"), "line1\r\nline2 edited\r\n")
    }

    func testClipboardTextThatIsNotAPatchIsRefusedWithoutWriting() throws {
        for text in ["", "こんにちは", "https://example.com/sample-shop.git", "--- だけでは\nパッチではない\n"] {
            XCTAssertNil(ClipboardPatch.normalized(text), text)
            XCTAssertThrowsError(try ClipboardPatch.write(text, parentDirectory: base)) { error in
                XCTAssertTrue(error is ToolsInputError, String(describing: error))
            }
        }
        let left = try FileManager.default.contentsOfDirectory(atPath: base).filter { $0.hasPrefix("terrapin-clipboard-patch-") }
        XCTAssertEqual(left, [], "断ったときは何も書かない")
    }

    func testClipboardPatchRecognizesPlainUnifiedDiff() {
        // `diff -u` の出力（`diff --git` の見出しが無い）もパッチとして受け取る。
        let unified = "--- a/cart.txt\n+++ b/cart.txt\n@@ -1 +1 @@\n-old\n+new"
        XCTAssertEqual(ClipboardPatch.normalized(unified), unified + "\n")
        XCTAssertTrue(ClipboardPatch.looksLikePatch("From 0123 Mon Sep 17 00:00:00 2001\ndiff --git a/x b/x\n"))
        XCTAssertFalse(ClipboardPatch.looksLikePatch("+++ b/cart.txt\n@@ -1 +1 @@\n"))
    }

    /// `remove` は、`write` が作ったもの以外を消さない。
    func testClipboardPatchRemoveLeavesOtherFilesAlone() throws {
        let other = outputPath("keep.patch")
        try FileManager.default.createDirectory(atPath: (other as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: URL(fileURLWithPath: other))
        try ClipboardPatch.remove(file: other)
        XCTAssertTrue(FileManager.default.fileExists(atPath: other))
        try ClipboardPatch.remove(file: base + "/no-such/clipboard.patch")
    }

    func testCheckReportsInapplicablePatchWithoutThrowing() async throws {
        let (baseCommit, _) = try await makePatchHistory()
        let service = PatchService(runner: runner)
        let files = try await service.createPatches(root: root, range: .commits(from: baseCommit, to: "feature"), outputDirectory: outputPath("p"))
        try write("a.txt", "line1\nline2 edited on main\nline3\n")
        try await commitAll("Edit a on main")

        let check = try await service.check(root: root, patchFile: files[0])
        XCTAssertFalse(check.canApply)
        XCTAssertFalse(check.message.isEmpty)
        do {
            try await service.apply(root: root, patchFile: files[0])
            XCTFail("適用できないパッチは失敗するはず")
        } catch is GitError {}
        XCTAssertEqual(try read("a.txt"), "line1\nline2 edited on main\nline3\n")   // 失敗しても作業ツリーは変わらない

        let missing = try await service.check(root: root, patchFile: outputPath("no-such.patch"))
        XCTAssertFalse(missing.canApply)
    }

    func testApplyWithThreeWayMergesWhereContextDiffers() async throws {
        let original = (1...10).map { "row \($0)\n" }.joined()
        try write("table.txt", original)
        try await commitAll("Add table")
        try await runner.run(["switch", "-c", "patch-source"], in: root)
        try write("table.txt", original.replacingOccurrences(of: "row 5\n", with: "row 5 changed\n"))
        try await commitAll("Change row 5")
        let service = PatchService(runner: runner)
        let files = try await service.createPatches(root: root, range: .latest(1), outputDirectory: outputPath("p"))
        try await runner.run(["switch", "main"], in: root)
        try write("table.txt", original.replacingOccurrences(of: "row 7\n", with: "row 7 changed\n"))   // パッチの文脈に入る行を変える
        try await commitAll("Change row 7")

        let plain = try await service.check(root: root, patchFile: files[0])
        XCTAssertFalse(plain.canApply)
        let threeWay = try await service.check(root: root, patchFile: files[0], threeWay: true)
        XCTAssertTrue(threeWay.canApply, threeWay.message)
        try await service.apply(root: root, patchFile: files[0], threeWay: true)
        let text = try read("table.txt")
        XCTAssertTrue(text.contains("row 5 changed\n"))
        XCTAssertTrue(text.contains("row 7 changed\n"))
    }

    /// feature の 2 つのパッチのうち 1 つ目が必ず競合する `conflicting` ブランチに切り替えて、パッチのファイルを返す。
    private func prepareConflictingMailbox() async throws -> [String] {
        let (baseCommit, _) = try await makePatchHistory()
        let files = try await PatchService(runner: runner)
            .createPatches(root: root, range: .commits(from: baseCommit, to: "feature"), outputDirectory: outputPath("p"))
        try await runner.run(["switch", "-c", "conflicting"], in: root)
        try write("a.txt", "line1\nline2 edited on conflicting\nline3\n")
        try await commitAll("Edit a on conflicting")
        return files
    }

    func testMailboxStopsOnConflictAndCanBeSkipped() async throws {
        let files = try await prepareConflictingMailbox()
        let service = PatchService(runner: runner)

        let result = try await service.applyMailbox(root: root, patchFiles: files)
        guard case let .stopped(stop) = result else { return XCTFail("競合で止まるはず: \(result)") }
        XCTAssertEqual(stop.patchNumber, 1)
        XCTAssertEqual(stop.patchCount, 2)
        XCTAssertFalse(stop.message.isEmpty)

        let skipped = try await service.skipMailbox(root: root)
        XCTAssertEqual(skipped, .completed)   // 2 つ目は独立しているので取り込まれる
        let applied = try await subjects()
        XCTAssertEqual(applied.first, "Add b3 and memo")
        XCTAssertFalse(applied.contains("Edit a on feature"))
        XCTAssertEqual(try read("a.txt"), "line1\nline2 edited on conflicting\nline3\n")
    }

    func testMailboxContinuesAfterResolvingWithThreeWay() async throws {
        let files = try await prepareConflictingMailbox()
        let service = PatchService(runner: runner)

        let result = try await service.applyMailbox(root: root, patchFiles: files, threeWay: true)
        guard case .stopped = result else { return XCTFail("競合で止まるはず: \(result)") }
        XCTAssertTrue(try read("a.txt").contains("<<<<<<<"))   // 競合の印が作業ツリーに入る

        // まだ解決していないまま続けても止まったまま（例外ではない）。
        let unresolved = try await service.continueMailbox(root: root)
        guard case .stopped = unresolved else { return XCTFail("未解決なら止まったままのはず: \(unresolved)") }

        try write("a.txt", "line1\nline2 resolved\nline3\n")
        try await runner.run(["add", "a.txt"], in: root)
        let done = try await service.continueMailbox(root: root)
        XCTAssertEqual(done, .completed)
        let applied = try await subjects()
        XCTAssertEqual(Array(applied.prefix(3)), ["Add b3 and memo", "Edit a on feature", "Edit a on conflicting"])
        XCTAssertEqual(try read("a.txt"), "line1\nline2 resolved\nline3\n")
    }

    func testMailboxAbortRestoresTheStateBeforeAm() async throws {
        let files = try await prepareConflictingMailbox()
        let service = PatchService(runner: runner)
        let before = try await head()
        let result = try await service.applyMailbox(root: root, patchFiles: files, threeWay: true)
        guard case .stopped = result else { return XCTFail("競合で止まるはず: \(result)") }

        try await service.abortMailbox(root: root)
        let after = try await head()
        XCTAssertEqual(after, before)
        let status = try await output(["status", "--porcelain"])
        XCTAssertEqual(status, "")
        // 止まった状態が残っていないので、続行は本当の失敗として例外になる。
        do {
            _ = try await service.continueMailbox(root: root)
            XCTFail("取り込み中でなければ失敗するはず")
        } catch is GitError {}
    }

    func testMailboxWithMissingFileIsAnErrorNotAStop() async throws {
        try write("a.txt", "x\n")
        try await commitAll("first")
        do {
            _ = try await PatchService(runner: runner).applyMailbox(root: root, patchFiles: [outputPath("no-such.patch")])
            XCTFail("無いファイルは失敗するはず")
        } catch is GitError {}
        do {
            _ = try await PatchService(runner: runner).applyMailbox(root: root, patchFiles: [])
            XCTFail("空の指定は断られるはず")
        } catch is ToolsInputError {}
    }

    func testRequestPullAgainstLocalRemote() async throws {
        let (baseCommit, _) = try await makePatchHistory()
        let remote = outputPath("remote.git")
        try await runner.run(["init", "--bare", "-b", "main", remote], in: base)
        try await runner.run(["remote", "add", "origin", remote], in: root)
        try await runner.run(["push", "origin", "main", "feature"], in: root)

        let text = try await PatchService(runner: runner).requestPull(root: root, start: baseCommit, url: remote, end: "feature")
        XCTAssertTrue(text.contains(remote), text)
        XCTAssertTrue(text.contains("Edit a on feature"), text)
        XCTAssertTrue(text.contains("Add b3 and memo"), text)
        do {
            _ = try await PatchService(runner: runner).requestPull(root: root, start: "--bad", url: remote)
            XCTFail("オプションに見える指定は断られるはず")
        } catch is ToolsInputError {}
    }

    // MARK: ファイル操作

    func testRemoveAndStopTracking() async throws {
        try write("keep.txt", "k\n")
        try write("gone.txt", "g\n")
        try write("ドキュメント/設計 メモ.md", "m\n")
        try write("ドキュメント/second.md", "s\n")
        try await commitAll("first")
        let service = TrackedFileService(runner: runner)

        try await service.remove(root: root, paths: ["gone.txt"])
        XCTAssertFalse(exists("gone.txt"))
        let afterRemove = try await trackedFiles()
        XCTAssertFalse(afterRemove.contains("gone.txt"))

        try await service.remove(root: root, paths: ["keep.txt"], keepWorkingCopy: true)
        XCTAssertTrue(exists("keep.txt"))                       // ファイルは残る
        let afterCached = try await trackedFiles()
        XCTAssertFalse(afterCached.contains("keep.txt"))         // 追跡だけやめる

        do {
            try await service.remove(root: root, paths: ["ドキュメント"])
            XCTFail("フォルダは recursive 無しでは失敗するはず")
        } catch is GitError {}
        try await service.remove(root: root, paths: ["ドキュメント"], recursive: true)
        XCTAssertFalse(exists("ドキュメント"))

        do {
            try await service.remove(root: root, paths: [])
            XCTFail("空の指定は断られるはず")
        } catch is ToolsInputError {}
    }

    func testRemoveModifiedFileNeedsForce() async throws {
        try write("a.txt", "v1\n")
        try await commitAll("first")
        try write("a.txt", "v2 unsaved\n")
        let service = TrackedFileService(runner: runner)
        do {
            try await service.remove(root: root, paths: ["a.txt"])
            XCTFail("変更済みのファイルは force 無しでは失敗するはず")
        } catch is GitError {}
        XCTAssertTrue(exists("a.txt"))
        try await service.remove(root: root, paths: ["a.txt"], force: true)
        XCTAssertFalse(exists("a.txt"))
    }

    func testMoveWithJapaneseAndSpaces() async throws {
        try write("docs/old name.md", "m\n")
        try write("ドキュメント/設計 メモ.md", "j\n")
        try await commitAll("first")
        let service = TrackedFileService(runner: runner)
        try await service.move(root: root, from: "docs/old name.md", to: "docs/new name.md")
        try await service.move(root: root, from: "ドキュメント/設計 メモ.md", to: "ドキュメント/設計 ノート.md")
        let files = try await trackedFiles()
        XCTAssertEqual(Set(files), ["docs/new name.md", "ドキュメント/設計 ノート.md"])
        XCTAssertEqual(try read("ドキュメント/設計 ノート.md"), "j\n")
    }

    func testRenameChangingCaseOnly() async throws {
        try write("readme.md", "r\n")
        try write("ドキュメント/設計 memo.md", "j\n")
        try await commitAll("first")
        let service = TrackedFileService(runner: runner)

        try await service.renameChangingCaseOnly(root: root, from: "readme.md", to: "README.md")
        try await service.renameChangingCaseOnly(root: root, from: "ドキュメント/設計 memo.md", to: "ドキュメント/設計 MEMO.md")
        let files = try await trackedFiles()
        XCTAssertEqual(Set(files), ["README.md", "ドキュメント/設計 MEMO.md"])
        let names = try FileManager.default.contentsOfDirectory(atPath: root)
        XCTAssertTrue(names.contains("README.md"))
        XCTAssertFalse(names.contains("readme.md"))
        XCTAssertFalse(names.contains { $0.contains("terrapin-rename") })   // 一時的な名前は残らない
        XCTAssertEqual(try read("README.md"), "r\n")

        do {
            try await service.renameChangingCaseOnly(root: root, from: "README.md", to: "other.md")
            XCTFail("大文字小文字以外が違う名前は断られるはず")
        } catch is ToolsInputError {}
    }
}
