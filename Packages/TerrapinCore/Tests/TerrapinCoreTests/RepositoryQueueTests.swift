import XCTest
@testable import TerrapinCore

final class RepositoryQueueTests: XCTestCase {
    /// 鍵つきの記録帳。
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var active = 0
        private(set) var maxActive = 0
        private var storedEvents: [String] = []

        var events: [String] {
            lock.lock()
            defer { lock.unlock() }
            return storedEvents
        }

        var peak: Int {
            lock.lock()
            defer { lock.unlock() }
            return maxActive
        }

        func note(_ event: String) {
            lock.lock()
            storedEvents.append(event)
            lock.unlock()
        }

        func enter() {
            lock.lock()
            active += 1
            maxActive = max(maxActive, active)
            lock.unlock()
        }

        func leave() {
            lock.lock()
            active -= 1
            lock.unlock()
        }
    }

    func testConcurrentCommitsToSameRepositoryAllSucceed() async throws {
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let ops = try await sandbox.makeRepository()
        let queue = RepositoryQueue()
        let recorder = Recorder()
        await queue.addWriteObserver { recorder.note($0) }

        let count = 24
        for number in 0..<count { try ops.write("file-\(number).txt", "\(number)\n") }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for number in 0..<count {
                group.addTask {
                    try await queue.write(root: ops.root) {
                        _ = try await ops.commit(message: "コミット \(number)", paths: ["file-\(number).txt"])
                    }
                }
            }
            try await group.waitForAll()   // index.lock の取り合いで 1 つでも失敗すれば、ここで投げられる
        }

        let commits = try await ops.commitCount()
        XCTAssertEqual(commits, count)
        let codes = try await ops.statusCodes()
        XCTAssertEqual(codes, [:])
        XCTAssertEqual(recorder.events, Array(repeating: ops.root, count: count), "書き込みのたびに通知が呼ばれる")
    }

    func testWritesToSameRootNeverOverlap() async throws {
        let queue = RepositoryQueue()
        let recorder = Recorder()
        try await withThrowingTaskGroup(of: Int.self) { group in
            for number in 0..<50 {
                group.addTask {
                    try await queue.write(root: "/repo/a") {
                        recorder.enter()
                        try await Task.sleep(nanoseconds: 1_000_000)
                        recorder.leave()
                        return number
                    }
                }
            }
            var total = 0
            for try await value in group { total += value }
            XCTAssertEqual(total, (0..<50).reduce(0, +), "操作の戻り値がそのまま返る")
        }
        XCTAssertEqual(recorder.peak, 1)
    }

    func testReadsRunTogether() async throws {
        let queue = RepositoryQueue()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let firstStarted = expectation(description: "1 つ目の読み取りが始まった")
        let secondStarted = expectation(description: "1 つ目が終わる前に 2 つ目が始まった")
        let first = Task {
            try await queue.read(root: "/repo/a") {
                firstStarted.fulfill()
                for await _ in gate { break }   // 2 つ目が始まるまで終わらない
            }
        }
        await fulfillment(of: [firstStarted], timeout: 10)
        let second = Task {
            try await queue.read(root: "/repo/a") { secondStarted.fulfill() }
        }
        await fulfillment(of: [secondStarted], timeout: 10)
        open.yield()
        open.finish()
        try await first.value
        try await second.value
    }

    func testReadWaitsForWriteAndWriteWaitsForRead() async throws {
        let queue = RepositoryQueue()
        let recorder = Recorder()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let writeStarted = expectation(description: "書き込みが始まった")
        let write = Task {
            try await queue.write(root: "/repo/a") {
                recorder.note("書き込み開始")
                writeStarted.fulfill()
                for await _ in gate { break }
                recorder.note("書き込み終了")
            }
        }
        await fulfillment(of: [writeStarted], timeout: 10)
        // 書き込み中に頼んだ読み取り → その後ろに頼んだ書き込み、の順に実行される。
        let read = Task {
            try await queue.read(root: "/repo/a") { recorder.note("読み取り") }
        }
        try await waitUntilQueued(queue, root: "/repo/a", count: 1)
        let secondWrite = Task {
            try await queue.write(root: "/repo/a") { recorder.note("2 つ目の書き込み") }
        }
        try await waitUntilQueued(queue, root: "/repo/a", count: 2)
        // 別のリポジトリは待たされない。
        try await queue.write(root: "/repo/b") { recorder.note("別のリポジトリ") }

        open.yield()
        open.finish()
        try await write.value
        try await read.value
        try await secondWrite.value
        XCTAssertEqual(recorder.events, ["書き込み開始", "別のリポジトリ", "書き込み終了", "読み取り", "2 つ目の書き込み"])
        let waiting = await queue.waitingCount(root: "/repo/a")
        XCTAssertEqual(waiting, 0)
    }

    func testObserverIsCalledAfterFailedWriteAndCanBeRemoved() async throws {
        struct SampleError: Error {}
        let queue = RepositoryQueue()
        let recorder = Recorder()
        let token = await queue.addWriteObserver { recorder.note("通知 " + $0) }

        let error = await expectError {
            try await queue.write(root: "/repo/a") { throw SampleError() }
        }
        XCTAssertTrue(error is SampleError)
        try await queue.read(root: "/repo/a") {}
        XCTAssertEqual(recorder.events, ["通知 /repo/a"], "失敗した書き込みでも呼ぶ。読み取りでは呼ばない")

        // 失敗のあとも、次の書き込みは実行できる。
        try await queue.write(root: "/repo/b") {}
        XCTAssertEqual(recorder.events, ["通知 /repo/a", "通知 /repo/b"])

        await queue.removeWriteObserver(token)
        try await queue.write(root: "/repo/a") {}
        XCTAssertEqual(recorder.events.count, 2)
    }

    func testCancelledWhileWaitingDoesNotRun() async throws {
        let queue = RepositoryQueue()
        let recorder = Recorder()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let writeStarted = expectation(description: "書き込みが始まった")
        let holder = Task {
            try await queue.write(root: "/repo/a") {
                writeStarted.fulfill()
                for await _ in gate { break }
            }
        }
        await fulfillment(of: [writeStarted], timeout: 10)
        let waiting = Task {
            try await queue.write(root: "/repo/a") { recorder.note("実行された") }
        }
        try await waitUntilQueued(queue, root: "/repo/a", count: 1)
        waiting.cancel()
        open.yield()
        open.finish()
        try await holder.value
        let error = await expectError("中止されるはず") { try await waiting.value }
        XCTAssertTrue(error is CancellationError)
        XCTAssertEqual(recorder.events, [])

        // 中止のあとも詰まらない。
        try await queue.write(root: "/repo/a") { recorder.note("次の書き込み") }
        XCTAssertEqual(recorder.events, ["次の書き込み"])
    }

    /// 指定した数だけ順番待ちに並ぶまで待つ。
    private func waitUntilQueued(_ queue: RepositoryQueue, root: String, count: Int) async throws {
        for _ in 0..<2000 {
            if await queue.waitingCount(root: root) >= count { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("順番待ちに並ばない")
    }
}
