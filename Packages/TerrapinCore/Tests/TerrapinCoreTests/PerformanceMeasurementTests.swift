import XCTest
import TerrapinIPC
@testable import TerrapinCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// 大きなリポジトリで、状態の読み取りにかかる時間とメモリを測る。名前はすべて架空。
///
/// 環境変数 `TERRAPIN_PERF=1` のときだけ動く（無ければ飛ばすので、通常のテスト時間は延びない）。
/// ファイル数は `TERRAPIN_PERF_SIZES=10000,100000` のようにカンマ区切りで変えられる（既定は 10000 と 100000）。
/// 結果は `PERF <項目> files=<N> seconds=<秒> ...` の 1 行ずつを標準出力に出す。合否のしきい値は付けない。
/// 測定はそれぞれ 3 回の中央値。
final class PerformanceMeasurementTests: XCTestCase {
    private static let repeatCount = 3
    private static let lookupCount = 1_000
    private static let modifiedCount = 100
    private static let untrackedCount = 50

    func testMeasureStatusReading() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TERRAPIN_PERF"] == "1" else {
            throw XCTSkip("TERRAPIN_PERF=1 のときだけ計測する")
        }
        let sizes = try Self.sizes(from: environment["TERRAPIN_PERF_SIZES"])

        // テストの実行環境そのものが使うメモリ（計測前）。後の最大メモリと見比べるために覚えておく。
        let baselineBytes = Self.peakResidentBytes()
        let sandbox = try GitSandbox()
        defer { sandbox.remove() }
        let runner = sandbox.runner

        // 最大メモリは「プロセスが始まってからの最大」で減らない。小さいサイズから順に測る。
        for size in sizes.sorted() {
            try await measure(size: size, runner: runner, sandbox: sandbox, baselineBytes: baselineBytes)
        }
    }

    // MARK: - 1 サイズぶんの計測

    private func measure(size: Int, runner: GitRunner, sandbox: GitSandbox, baselineBytes: Int) async throws {
        let root = sandbox.path("perf-\(size)")
        let build = try await Self.makeRepository(root: root, fileCount: size, runner: runner)
        Self.emit("setup", size, seconds: build)

        // 1. 変更なし。1 回目＝キャッシュなし（毎回新しい TrackedFileCache）、2 回目＝あり（読み込み済みを使う）。
        let cold = try await medianAsync {
            let service = StatusService(runner: runner, trackedFileCache: TrackedFileCache())
            return try await service.snapshot(root: root)
        }
        Self.emit("status_clean_cold", size, seconds: cold.seconds, extra: "badges=\(cold.value.badges.count)")

        let warmService = StatusService(runner: runner, trackedFileCache: TrackedFileCache())
        _ = try await warmService.snapshot(root: root)   // 覚えさせる
        let warm = try await medianAsync { try await warmService.snapshot(root: root) }
        Self.emit("status_clean_warm", size, seconds: warm.seconds, extra: "badges=\(warm.value.badges.count)")

        // 2. 100 ファイルを変更し、50 ファイルを未追跡で足した後。
        try Self.applyChanges(root: root, fileCount: size)
        let changedService = StatusService(runner: runner, trackedFileCache: TrackedFileCache())
        _ = try await changedService.snapshot(root: root)   // git が索引を書き直すことがあるので、先に 1 回流す
        let changed = try await medianAsync { try await changedService.snapshot(root: root) }
        Self.emit(
            "status_changed_warm", size, seconds: changed.seconds,
            extra: "modified=\(Self.modifiedCount) untracked=\(Self.untrackedCount) badges=\(changed.value.badges.count)"
        )
        let changedCold = try await medianAsync {
            let service = StatusService(runner: runner, trackedFileCache: TrackedFileCache())
            return try await service.snapshot(root: root)
        }
        Self.emit("status_changed_cold", size, seconds: changedCold.seconds)

        // 3. 解析だけ。git の出力を先に取っておき、その後の計算だけを測る。
        let statusOutput = try await runner.run(StatusService.statusArguments, in: root, readOnly: true).stdout
        let trackedOutput = try await runner.run(StatusService.trackedArguments, in: root, readOnly: true).stdout
        let parse = try median { try StatusParser.parse(statusOutput) }
        let tracked = StatusService.parseTrackedFiles(trackedOutput)
        let parseTracked = median { StatusService.parseTrackedFiles(trackedOutput) }
        let entries = parse.value.entries
        let rollUp = median { RollUp.compute(tracked: tracked, entries: entries, propagateUntracked: true) }
        Self.emit("parse_status", size, seconds: parse.seconds, extra: "entries=\(entries.count) bytes=\(statusOutput.count)")
        Self.emit("parse_tracked", size, seconds: parseTracked.seconds, extra: "tracked=\(tracked.count) bytes=\(trackedOutput.count)")
        Self.emit("rollup", size, seconds: rollUp.seconds, extra: "badges=\(rollUp.value.badges.count)")
        Self.emit("parse_total", size, seconds: parse.seconds + parseTracked.seconds + rollUp.seconds)
        // 2 層の内訳: 土台を作る（索引が変わったときだけ）と、差分を重ねる（毎回）。
        let cleanBase = median { RollUp.CleanBase(tracked: tracked) }
        let overlay = median { RollUp.overlay(on: cleanBase.value, entries: entries, propagateUntracked: true) }
        Self.emit("rollup_base", size, seconds: cleanBase.seconds, extra: "paths=\(cleanBase.value.count)")
        Self.emit("rollup_overlay", size, seconds: overlay.seconds, extra: "overlay=\(overlay.value.overlay.count)")

        // 4. 状態 1 件の引き当て（スナップショットからパス 1,000 件）。
        let snapshot = changed.value
        let paths = Self.samplePaths(tracked: tracked, count: Self.lookupCount)
        XCTAssertEqual(paths.count, Self.lookupCount)
        let lookup = median { () -> Int in
            var found = 0
            for path in paths where snapshot.badge(forRelativePath: path) != .none { found += 1 }
            return found
        }
        XCTAssertEqual(lookup.value, paths.count, "追跡中のパスはすべてバッジを持つはず")
        Self.emit(
            "lookup_1000", size, seconds: lookup.seconds,
            extra: "lookups=\(paths.count) micros_per_lookup=\(Self.format(lookup.seconds / Double(paths.count) * 1_000_000))"
        )

        // 5. 読み取り後のプロセスの最大メモリ（ここまでの全計測を含む）。
        let maxRSS = Self.peakResidentBytes()
        XCTAssertGreaterThan(maxRSS, 0, "最大メモリが取れない")
        print("PERF memory files=\(size) seconds=0 maxrss_mb=\(Self.format(Double(maxRSS) / 1_048_576)) maxrss_bytes=\(maxRSS) baseline_mb=\(Self.format(Double(baselineBytes) / 1_048_576))")
        fflush(stdout)
    }

    // MARK: - 測定

    /// 3 回測って中央値を返す（値は最後の回のもの）。
    private func medianAsync<T>(_ work: () async throws -> T) async throws -> (seconds: Double, value: T) {
        var times: [Double] = []
        var last: T?
        for _ in 0..<Self.repeatCount {
            let clock = ContinuousClock()
            let start = clock.now
            last = try await work()
            times.append(Self.seconds(start.duration(to: clock.now)))
        }
        return (Self.checked(times.sorted()[times.count / 2]), try XCTUnwrap(last))
    }

    private func median<T>(_ work: () throws -> T) rethrows -> (seconds: Double, value: T) {
        var times: [Double] = []
        var last: T?
        for _ in 0..<Self.repeatCount {
            let clock = ContinuousClock()
            let start = clock.now
            last = try work()
            times.append(Self.seconds(start.duration(to: clock.now)))
        }
        return (Self.checked(times.sorted()[times.count / 2]), last!)
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// 0 秒や負の値は、計測のしかたがおかしいので失敗にする。
    private static func checked(_ seconds: Double) -> Double {
        XCTAssertGreaterThan(seconds, 0, "計測値が 0 以下")
        return seconds
    }

    /// プロセスの最大メモリ（バイト）。macOS はバイト、Linux は KB で返るので、バイトにそろえる。
    private static func peakResidentBytes() -> Int {
        var usage = rusage()
        #if canImport(Darwin)
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return Int(usage.ru_maxrss)
        #else
        // Linux では RUSAGE_SELF が列挙型で、getrusage は整数を受け取る。
        guard getrusage(__rusage_who_t(RUSAGE_SELF.rawValue), &usage) == 0 else { return 0 }
        return Int(usage.ru_maxrss) * 1024
        #endif
    }

    // MARK: - 出力

    private static func format(_ value: Double) -> String {
        String(format: "%.6f", value)
    }

    private static func emit(_ item: String, _ files: Int, seconds: Double, extra: String = "") {
        let tail = extra.isEmpty ? "" : " " + extra
        print("PERF \(item) files=\(files) seconds=\(format(seconds))\(tail)")
        fflush(stdout)
    }

    // MARK: - リポジトリの作成

    private static func sizes(from text: String?) throws -> [Int] {
        guard let text, !text.isEmpty else { return [10_000, 100_000] }
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let sizes = parts.compactMap { Int($0) }.filter { $0 > 0 }
        guard !sizes.isEmpty, sizes.count == parts.count else {
            throw NSError(domain: "PerformanceMeasurementTests", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "TERRAPIN_PERF_SIZES が読めない: \(text)",
            ])
        }
        return sizes
    }

    /// 3 階層（`src-NN/mod-NN/pkg-NN`）に分けた小さなファイルを作り、`git add -A` と 1 コミットだけする。
    /// - Returns: 作成にかかった秒数。
    private static func makeRepository(root: String, fileCount: Int, runner: GitRunner) async throws -> Double {
        let clock = ContinuousClock()
        let start = clock.now
        let fileManager = FileManager.default
        try fileManager.createDirectory(atPath: root, withIntermediateDirectories: true)
        try await runner.run(["init", "-b", "main"], in: root)
        var created = Set<String>()
        for index in 0..<fileCount {
            let directory = root + "/" + directoryPath(for: index)
            if created.insert(directory).inserted {
                try fileManager.createDirectory(atPath: directory, withIntermediateDirectories: true)
            }
            let path = directory + "/file-\(index).txt"
            guard fileManager.createFile(atPath: path, contents: Data("sample \(index)\n".utf8)) else {
                throw NSError(domain: "PerformanceMeasurementTests", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "ファイルを作れない: \(path)",
                ])
            }
        }
        try await runner.run(["add", "-A"], in: root)
        try await runner.run(["-c", "commit.gpgsign=false", "commit", "-q", "-m", "sample"], in: root)
        return seconds(start.duration(to: clock.now))
    }

    /// 10 × 10 × 20 = 2,000 個の末端フォルダに散らす。
    private static func directoryPath(for index: Int) -> String {
        let first = index % 10
        let second = (index / 10) % 10
        let third = (index / 100) % 20
        return "src-\(first)/mod-\(second)/pkg-\(third)"
    }

    /// 100 ファイルを書き換え、50 ファイルを未追跡で足す。位置は全体に散らす。
    private static func applyChanges(root: String, fileCount: Int) throws {
        let step = max(1, fileCount / modifiedCount)
        for number in 0..<modifiedCount {
            let index = min(number * step, fileCount - 1)
            let path = root + "/" + directoryPath(for: index) + "/file-\(index).txt"
            try Data("changed \(index)\n".utf8).write(to: URL(fileURLWithPath: path))
        }
        let addStep = max(1, fileCount / untrackedCount)
        for number in 0..<untrackedCount {
            let index = min(number * addStep + 1, fileCount - 1)
            let path = root + "/" + directoryPath(for: index) + "/new-\(number).txt"
            try Data("new \(number)\n".utf8).write(to: URL(fileURLWithPath: path))
        }
    }

    /// 追跡中のファイルから、全体に散らして `count` 件選ぶ。
    private static func samplePaths(tracked: [String], count: Int) -> [String] {
        guard !tracked.isEmpty else { return [] }
        return (0..<count).map { tracked[($0 * tracked.count / count) % tracked.count] }
    }
}
