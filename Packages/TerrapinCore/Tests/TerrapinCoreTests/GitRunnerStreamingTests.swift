import XCTest
@testable import TerrapinCore

final class GitOutputLineSplitterTests: XCTestCase {
    private func line(_ text: String, replaces: Bool = false) -> GitOutputLine {
        GitOutputLine(source: .standardError, text: text, replacesPrevious: replaces)
    }

    private func split(_ chunks: [String]) -> [GitOutputLine] {
        var splitter = GitOutputLineSplitter(source: .standardError)
        var lines: [GitOutputLine] = []
        for chunk in chunks { lines += splitter.append(Data(chunk.utf8)) }
        return lines + splitter.finish()
    }

    func testNewlines() {
        XCTAssertEqual(split(["one\ntwo\n"]), [line("one"), line("two")])
        XCTAssertEqual(split(["one\n\ntwo"]), [line("one"), line(""), line("two")], "空行と、改行なしの最後の行")
        XCTAssertEqual(split([""]), [])
    }

    func testCarriageReturnMarksOverwrite() {
        XCTAssertEqual(
            split(["Receiving objects:  50% (1/2)\rReceiving objects: 100% (2/2), done.\nResolving deltas\n"]),
            [
                line("Receiving objects:  50% (1/2)"),
                line("Receiving objects: 100% (2/2), done.", replaces: true),
                line("Resolving deltas"),
            ]
        )
        XCTAssertEqual(split(["10%\r20%\r30%"]), [line("10%"), line("20%", replaces: true), line("30%", replaces: true)])
    }

    func testProgressIsDeliveredBeforeNextChunk() {
        var splitter = GitOutputLineSplitter(source: .standardError)
        XCTAssertEqual(splitter.append(Data("10%\r".utf8)), [line("10%")], "次の出力を待たずに出す")
        XCTAssertEqual(splitter.append(Data("20%\r".utf8)), [line("20%", replaces: true)])
    }

    func testCarriageReturnLineFeedIsOneBreak() {
        XCTAssertEqual(split(["one\r\ntwo\r\n"]), [line("one"), line("two")])
        XCTAssertEqual(split(["one\r", "\ntwo\n"]), [line("one"), line("two")], "区切りが 2 回に分かれて届いても同じ")
        XCTAssertEqual(split(["one\n\r\ntwo\n"]), [line("one"), line(""), line("two")])
    }

    func testMultibyteCharacterSplitAcrossChunks() {
        let bytes = Array("進捗 50%\n".utf8)
        var splitter = GitOutputLineSplitter(source: .standardOutput)
        var lines: [GitOutputLine] = []
        for byte in bytes { lines += splitter.append(Data([byte])) }   // 1 バイトずつ届く
        XCTAssertEqual(lines, [GitOutputLine(source: .standardOutput, text: "進捗 50%")])
    }
}

/// 出力を逐次受け取る実行・標準入力・中止を、本物の git で確かめる。ネットワークには出ない。
final class GitRunnerStreamingTests: XCTestCase {
    private var sandbox: GitSandbox!
    private var ops: RepositoryOperations!

    override func setUp() async throws {
        sandbox = try GitSandbox()
        ops = try await sandbox.makeRepository()
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    /// シェルの命令を git の別名（alias）として実行させる引数。git を通して、好きな出力と待ち時間を作るため。
    private func shell(_ script: String) -> [String] {
        ["-c", "alias.terrapin-test=!" + script, "terrapin-test"]
    }

    func testLinesArriveWhileCommandIsStillRunning() async throws {
        // 1 行目を受け取ったらこちらが合図のファイルを作る。命令はそれを待ってから続きを出す。
        // 終わってからまとめて届く実装だと合図が作られず、命令は待ちきれずに終了コード 3 で失敗する。
        let flag = sandbox.path("合図")
        let runner = sandbox.runner(adding: ["TERRAPIN_TEST_FLAG": flag])
        let script = """
            echo first; echo problem >&2; \
            n=0; while [ ! -e "$TERRAPIN_TEST_FLAG" ]; do n=$((n+1)); [ $n -gt 300 ] && exit 3; sleep 0.05; done; \
            printf '10%%\\r100%%\\nlast'
            """
        let collector = LineCollector()
        let result = try await runner.runStreaming(shell(script), in: ops.root) { line in
            collector.add(line)
            if line.text == "first" { _ = FileManager.default.createFile(atPath: flag, contents: nil) }
        }

        XCTAssertEqual(collector.lines.filter { $0.source == .standardOutput }, [
            GitOutputLine(source: .standardOutput, text: "first"),
            GitOutputLine(source: .standardOutput, text: "10%"),
            GitOutputLine(source: .standardOutput, text: "100%", replacesPrevious: true),
            GitOutputLine(source: .standardOutput, text: "last"),
        ])
        XCTAssertEqual(collector.lines.filter { $0.source == .standardError }, [
            GitOutputLine(source: .standardError, text: "problem"),
        ])
        XCTAssertEqual(String(decoding: result.stdout, as: UTF8.self), "first\n10%\r100%\nlast")
        XCTAssertEqual(result.stderr, "problem\n")
    }

    func testStreamYieldsLinesThenFinishes() async throws {
        var texts: [String] = []
        for try await line in sandbox.runner.stream(shell("echo 一; echo 二 >&2; echo 三"), in: ops.root) {
            texts.append(line.text)
        }
        XCTAssertEqual(texts.sorted(), ["一", "三", "二"])
        XCTAssertEqual(texts.filter { $0 != "二" }, ["一", "三"], "同じ出力元の中では順序が保たれる")
    }

    func testFailureThrowsGitErrorWithStderrSoFar() async throws {
        let collector = LineCollector()
        let error = await expectError {
            try await sandbox.runner.runStreaming(shell("echo 途中まで; echo 原因 >&2; exit 7"), in: ops.root) {
                collector.add($0)
            }
        }
        let gitError = try XCTUnwrap(error as? GitError)
        XCTAssertEqual(gitError.exitCode, 7)
        XCTAssertEqual(gitError.stderr, "原因\n")
        XCTAssertTrue(gitError.arguments.contains("terrapin-test"))
        XCTAssertEqual(collector.lines.map(\.text).sorted(), ["原因", "途中まで"], "失敗する前の出力も届いている")

        var received: [String] = []
        do {
            for try await line in sandbox.runner.stream(shell("echo 原因 >&2; exit 7"), in: ops.root) {
                received.append(line.text)
            }
            XCTFail("失敗するはず")
        } catch let streamError as GitError {
            XCTAssertEqual(streamError.exitCode, 7)
            XCTAssertEqual(received, ["原因"])
        }
    }

    /// 実行のたびにパイプの読み口や標準入力のファイルが開いたまま残らない。
    /// 残ると、常駐するアプリでは開ける数の上限に達し、Linux のテストでは Foundation の Process.run() が
    /// 開いているファイルの一覧（/proc/self/fd）を読むところで落ちる。
    func testRepeatedRunsDoNotLeakFileDescriptors() async throws {
        let runner = sandbox.runner
        let root = ops.root
        // 1 回目で一度きりの準備（Foundation の裏方のスレッドなど）を済ませてから数える。
        _ = try await runner.runStreaming(shell("echo out; echo err >&2"), in: root) { _ in }
        _ = try await runner.run(["hash-object", "--stdin"], in: root, standardInput: Data("x".utf8))
        let before = try openFileDescriptorCount()

        for _ in 0..<30 {
            _ = try await runner.runStreaming(shell("echo out; echo err >&2"), in: root) { _ in }
            _ = try await runner.run(["hash-object", "--stdin"], in: root, standardInput: Data("x".utf8))
            _ = await expectError { try await runner.runStreaming(shell("exit 7"), in: root) { _ in } }
        }

        // 読み取り用のスレッドが後片付けを終えるまで少し待つ。
        var after = try openFileDescriptorCount()
        for _ in 0..<40 where after > before + 3 {
            try await Task.sleep(nanoseconds: 50_000_000)
            after = try openFileDescriptorCount()
        }
        XCTAssertLessThanOrEqual(after, before + 3, "90 回の実行で開いたままのファイルが \(after - before) 個増えた")
    }

    /// このプロセスが開いているファイルの数（macOS・Linux とも /dev/fd に並ぶ）。
    private func openFileDescriptorCount() throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
    }

    func testLaunchFailure() async throws {
        let broken = GitRunner(gitPath: sandbox.path("git は無い"), environment: [:])
        let error = await expectError { try await broken.runStreaming(["status"], in: ops.root) { _ in } }
        XCTAssertEqual((error as? GitError)?.kind, .launchFailed)
    }

    func testStandardInputIsPassedThrough() async throws {
        let text = "標準入力から渡す内容\n2 行目 \"引用\" と -dash\n"
        let hash = try await sandbox.runner.run(["hash-object", "-w", "--stdin"], in: ops.root, standardInput: Data(text.utf8))
        let name = String(decoding: hash.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = try await sandbox.runner.run(["cat-file", "-p", name], in: ops.root)
        XCTAssertEqual(String(decoding: stored.stdout, as: UTF8.self), text)

        // 読まれずに終わる場合も、こちらが止まったり落ちたりしない。
        try await sandbox.runner.run(["rev-parse", "--git-dir"], in: ops.root, standardInput: Data(count: 4_000_000))
    }

    func testLargeOutputOnBothPipes() async throws {
        // パイプの容量（数十 KB）を大きく超える量を、標準出力と標準エラーの両方に出す。
        let script = "i=0; while [ $i -lt 20000 ]; do echo \"out $i 0123456789012345678901234567890123456789\"; "
            + "echo \"err $i 0123456789012345678901234567890123456789\" >&2; i=$((i+1)); done"
        let collector = LineCollector()
        let result = try await sandbox.runner.runStreaming(shell(script), in: ops.root) { collector.add($0) }

        let lines = collector.lines
        XCTAssertEqual(lines.count, 40000)
        let out = lines.filter { $0.source == .standardOutput }.map(\.text)
        XCTAssertEqual(out.count, 20000)
        XCTAssertEqual(out.first, "out 0 0123456789012345678901234567890123456789")
        XCTAssertEqual(out.last, "out 19999 0123456789012345678901234567890123456789")
        XCTAssertEqual(result.stdout.count, out.reduce(0) { $0 + $1.utf8.count + 1 })
        XCTAssertEqual(result.stderr.split(separator: "\n").count, 20000)
    }

    func testTaskCancellationTerminatesCommand() async throws {
        let (task, processID) = try await startLongRunningCommand { runner, arguments, root, onOutput in
            try await runner.runStreaming(arguments, in: root, onOutput: onOutput)
        }
        let started = Date()
        task.cancel()
        let error = await expectError("中止されるはず") { try await task.value }
        XCTAssertTrue(error is CancellationError, "\(String(describing: error))")
        XCTAssertLessThan(Date().timeIntervalSince(started), 15, "60 秒の待ちを最後まで待たない")
        try await assertProcessEnds(processID)
    }

    func testCancellingStreamConsumerTerminatesCommand() async throws {
        let (task, processID) = try await startLongRunningCommand { runner, arguments, root, onOutput in
            for try await line in runner.stream(arguments, in: root) { onOutput(line) }
        }
        task.cancel()
        _ = await task.result   // 受け取りの終わり方（正常終了か中止か）は問わない。子プロセスが止まることを見る。
        try await assertProcessEnds(processID)
    }

    func testCancellationReturnsEvenIfLeftoverProcessKeepsOutputOpen() async throws {
        // 裏で動かした sleep は git の中止では止まらず、出力先を握ったまま残る。それでも戻ってくること。
        let arguments = shell("sleep 60 & echo $!; wait")
        let runner = sandbox.runner
        let root = ops.root
        let collector = LineCollector()
        let started = expectation(description: "命令が動き出した")
        let task = Task {
            try await runner.runStreaming(arguments, in: root) { line in
                collector.add(line)
                started.fulfill()
            }
        }
        await fulfillment(of: [started], timeout: 30)
        let leftover = try XCTUnwrap(collector.lines.first.flatMap { Int32($0.text) })
        defer { kill(leftover, SIGKILL) }   // 後片付け

        let begun = Date()
        task.cancel()
        let error = await expectError("中止されるはず") { try await task.value }
        XCTAssertTrue(error is CancellationError, "\(String(describing: error))")
        XCTAssertLessThan(Date().timeIntervalSince(begun), 30)
    }

    func testCancelledBeforeStartDoesNotRun() async throws {
        let marker = sandbox.path("実行された印")
        let runner = sandbox.runner(adding: ["TERRAPIN_TEST_FLAG": marker])
        let arguments = shell("touch \"$TERRAPIN_TEST_FLAG\"")
        let root = ops.root
        let task = Task {
            // キャンセル済みになってから実行に入る。
            while !Task.isCancelled { await Task.yield() }
            try await runner.runStreaming(arguments, in: root) { _ in }
        }
        task.cancel()
        let error = await expectError("中止されるはず") { try await task.value }
        XCTAssertTrue(error is CancellationError, "\(String(describing: error))")
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
    }

    /// 60 秒かかる命令を始め、動き出したことを確かめてから、その Task と子プロセスの番号を返す。
    private func startLongRunningCommand(
        _ body: @escaping @Sendable (GitRunner, [String], String, @escaping @Sendable (GitOutputLine) -> Void) async throws -> Void
    ) async throws -> (Task<Void, Error>, Int32) {
        // exec で sleep そのものに置き換わるので、出力した番号がそのまま sleep のプロセス番号になる。
        let arguments = shell("echo $$; exec sleep 60")
        let runner = sandbox.runner
        let root = ops.root
        let collector = LineCollector()
        let started = expectation(description: "命令が動き出した")
        let task = Task {
            try await body(runner, arguments, root) { line in
                collector.add(line)
                if line.source == .standardOutput { started.fulfill() }
            }
        }
        await fulfillment(of: [started], timeout: 30)
        let processID = try XCTUnwrap(collector.lines.first { $0.source == .standardOutput }.flatMap { Int32($0.text) })
        XCTAssertEqual(kill(processID, 0), 0, "この時点では動いている")
        return (task, processID)
    }

    /// 子プロセスがいなくなるまで待つ。
    private func assertProcessEnds(_ processID: Int32, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 {
            if kill(processID, 0) != 0 { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("子プロセス \(processID) が残っている", file: file, line: line)
    }
}
