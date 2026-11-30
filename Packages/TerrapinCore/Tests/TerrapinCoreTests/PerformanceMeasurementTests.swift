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
/// 使えない機能（この git に組み込まれていない fsmonitor など）は `seconds=NA unsupported=1` と出す。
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

        // 1b. git のプロセスだけ（アプリと同じ引数・同じ実行役。起動から出力を読み終えるまで）。
        let statusProcess = try await medianAsync {
            try await runner.run(StatusService.statusArguments, in: root, readOnly: true)
        }
        Self.emit("git_status_process", size, seconds: statusProcess.seconds, extra: "bytes=\(statusProcess.value.stdout.count)")
        let lsFilesProcess = try await medianAsync {
            try await runner.run(StatusService.trackedArguments, in: root, readOnly: true)
        }
        Self.emit("git_ls_files_process", size, seconds: lsFilesProcess.seconds, extra: "bytes=\(lsFilesProcess.value.stdout.count)")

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
        try measureTrackedParsingBreakdown(size: size, trackedOutput: trackedOutput, tracked: tracked)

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

        // 6. git の設定・引数を変えたときの `git status` のプロセスの時間（このリポジトリの設定にだけ書き、最後に戻す）。
        //    索引や設定を書き換えるので、ほかの計測が終わった後に行う。
        try await measureStatusOptions(size: size, root: root, sandbox: sandbox)

        // 7. fsmonitor をオンにして索引に書き戻したあと、ファイルを変えてから `--no-optional-locks` で読む
        //    （索引の記録が古くなると遅くなるか）。ファイルの中身を書き換えるので、最後に行う。
        try await measureFSMonitorAfterChanges(size: size, root: root, sandbox: sandbox)
    }

    // MARK: - 追跡一覧の解析の内訳

    /// 区切りで切る／文字列を作る／正規化、のどこに時間がかかるかを分けて測る。以前の書き方（1 バイトずつ）とも比べる。
    private func measureTrackedParsingBreakdown(size: Int, trackedOutput: Data, tracked: [String]) throws {
        let legacy = median { LegacyTrackedParsing.parseTrackedFiles(trackedOutput) }
        XCTAssertEqual(legacy.value, tracked, "以前の書き方と結果が違う")
        Self.emit("parse_tracked_legacy", size, seconds: legacy.seconds, extra: "tracked=\(legacy.value.count)")

        // 区切りを探すだけ（文字列は作らない）。
        let split = median { () -> Int in
            var count = 0
            NULSeparatedRecords.forEach(in: trackedOutput) { _, _ in count += 1 }
            return count
        }
        XCTAssertEqual(split.value, tracked.count)
        Self.emit("parse_tracked_split", size, seconds: split.seconds, extra: "records=\(split.value)")
        let splitBytewise = median { LegacyTrackedParsing.scanOnly(trackedOutput) }
        XCTAssertEqual(splitBytewise.value.records, tracked.count)
        Self.emit("parse_tracked_split_bytewise", size, seconds: splitBytewise.seconds, extra: "records=\(splitBytewise.value.records)")

        // 文字列を作るだけ（位置は先に求めておく）。
        var ranges: [Range<Int>] = []
        ranges.reserveCapacity(tracked.count)
        trackedOutput.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            NULSeparatedRecords.forEach(in: trackedOutput) { bytes, _ in
                let start = base.distance(to: UnsafeRawPointer(bytes.baseAddress!))
                ranges.append(start..<(start + bytes.count))
            }
        }
        let strings = median { () -> [String] in
            trackedOutput.withUnsafeBytes { buffer in
                let bytes = buffer.bindMemory(to: UInt8.self)
                var result: [String] = []
                for range in ranges {
                    result.append(String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self))
                }
                return result
            }
        }
        XCTAssertEqual(strings.value, tracked)
        Self.emit("parse_tracked_strings", size, seconds: strings.seconds, extra: "strings=\(strings.value.count)")

        // 正規化（Foundation）を全件に通した場合（今は ASCII だけのパスでは飛ばしている）。
        let normalizeAll = median { tracked.map { $0.precomposedStringWithCanonicalMapping } }
        Self.emit("parse_tracked_normalize_all", size, seconds: normalizeAll.seconds, extra: "strings=\(normalizeAll.value.count)")

        // すべてのパスが ASCII でない場合（先頭に日本語のフォルダ名を付ける）。正規化が全件で走る。
        var nonASCIIOutput = Data()
        nonASCIIOutput.reserveCapacity(trackedOutput.count + tracked.count * 8)
        let prefix = Array("資料/".utf8)
        for path in tracked {
            nonASCIIOutput.append(contentsOf: prefix)
            nonASCIIOutput.append(contentsOf: Array(path.utf8))
            nonASCIIOutput.append(0)
        }
        let nonASCII = median { StatusService.parseTrackedFiles(nonASCIIOutput) }
        XCTAssertEqual(nonASCII.value.count, tracked.count)
        Self.emit("parse_tracked_nonascii", size, seconds: nonASCII.seconds, extra: "bytes=\(nonASCIIOutput.count)")
        let nonASCIILegacy = median { LegacyTrackedParsing.parseTrackedFiles(nonASCIIOutput) }
        XCTAssertEqual(nonASCIILegacy.value, nonASCII.value)
        Self.emit("parse_tracked_nonascii_legacy", size, seconds: nonASCIILegacy.seconds)
    }

    // MARK: - git の設定ごとの `git status`

    /// 試す設定の組み合わせ。
    private struct StatusOption {
        let name: String
        /// このリポジトリの設定に書く項目（終わったら消す）。
        var config: [(key: String, value: String)] = []
        /// `git status` の引数（既定はアプリと同じ）。
        var arguments = StatusService.statusArguments
        /// 組み込みのファイル監視（fsmonitor--daemon）を使うか。
        var usesFSMonitor = false
        /// 索引の形式を変えるか（`git update-index --index-version`）。
        var indexVersion: Int?
    }

    private func statusOptions() throws -> [StatusOption] {
        let arguments = StatusService.statusArguments
        // アプリの未追跡の列挙の指定（-unormal か -uall）と、もう一方。
        let current = try XCTUnwrap(arguments.firstIndex { $0 == "-unormal" || $0 == "-uall" }, "未追跡の指定が見つからない")
        var other = arguments
        let otherName: String
        if arguments[current] == "-unormal" {
            other[current] = "-uall"
            otherName = "untracked_all"
        } else {
            other[current] = "-unormal"
            otherName = "untracked_normal"
        }
        return [
            StatusOption(name: "default"),
            StatusOption(name: "untracked_cache", config: [("core.untrackedCache", "true")]),
            StatusOption(name: "fsmonitor", config: [("core.fsmonitor", "true")], usesFSMonitor: true),
            StatusOption(
                name: "untracked_cache_fsmonitor", config: [("core.untrackedCache", "true"), ("core.fsmonitor", "true")],
                usesFSMonitor: true
            ),
            // feature.manyFiles は新しく書く索引にしか効かないので、索引の形式も 4 に書き直す。
            StatusOption(name: "many_files", config: [("feature.manyFiles", "true")], indexVersion: 4),
            StatusOption(name: otherName, arguments: other),
            // アプリは -c core.precomposeunicode=true を付けている（macOS でだけ意味がある）。後ろの -c が勝つ。
            StatusOption(name: "precompose_off", arguments: ["-c", "core.precomposeunicode=false"] + arguments),
            // 無視されたファイルを集めない（無視のバッジを出さない設定のとき）。git は `--ignored` のときは
            // untracked cache を使わないので、外せば untracked cache が効くかも合わせて見る。
            StatusOption(name: "no_ignored", arguments: StatusService.statusArgumentsWithoutIgnored),
            StatusOption(
                name: "no_ignored_untracked_cache", config: [("core.untrackedCache", "true")],
                arguments: StatusService.statusArgumentsWithoutIgnored
            ),
            // 変更のあったフォルダだけを読む（`git status -- <フォルダ>`）。フォルダ 1 つと 10 個。
            StatusOption(name: "pathspec_1dir", arguments: arguments + ["--"] + Self.sampleDirectories(count: 1)),
            StatusOption(name: "pathspec_10dirs", arguments: arguments + ["--"] + Self.sampleDirectories(count: 10)),
        ]
    }

    /// 末端のフォルダ（`directoryPath(for:)` の 2,000 個）から、散らして `count` 個選ぶ。
    private static func sampleDirectories(count: Int) -> [String] {
        (0..<count).map { directoryPath(for: $0 * 137) + "/" }
    }

    // MARK: - fsmonitor の索引が古くなったとき

    /// fsmonitor をオンにし、ロックありの `git status` で索引に書き戻した後、ファイルを 100 個・1,000 個（累計）書き換えて、
    /// アプリと同じ `--no-optional-locks` 付きで読む時間を測る。使えない git では `seconds=NA unsupported=1` を出す。
    private func measureFSMonitorAfterChanges(size: Int, root: String, sandbox: GitSandbox) async throws {
        let runner = sandbox.runner
        let controlRunner = sandbox.runner(adding: ["LC_ALL": "C"])
        let arguments = StatusService.statusArguments
        try await runner.run(["config", "core.fsmonitor", "true"], in: root)
        do {
            try await controlRunner.run(["fsmonitor--daemon", "start"], in: root)
        } catch let error as GitError where error.stderr.lowercased().contains("not supported") {
            let reason = error.stderr.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "_")
            for count in [100, 1_000] {
                print("PERF git_status_fsmonitor_after_\(count)_changes_nolock files=\(size) seconds=NA unsupported=1 reason=\(reason)")
            }
            fflush(stdout)
            try await runner.run(["config", "--unset", "core.fsmonitor"], in: root)
            return
        }
        do {
            _ = try await runner.run(arguments, in: root, readOnly: false)   // 索引に監視の情報を書き戻す
            let primed = try await medianAsync { try await runner.run(arguments, in: root, readOnly: true) }
            let indexPath = root + "/.git/index"
            Self.emit(
                "git_status_fsmonitor_after_0_changes_nolock", size, seconds: primed.seconds,
                extra: "fsmn=\(try Self.indexFacts(atPath: indexPath).hasFSMonitor ? 1 : 0)"
            )
            var changed = 0
            for target in [100, 1_000] {
                try Self.touchFiles(root: root, fileCount: size, from: changed, to: min(target, size))
                changed = min(target, size)
                let timing = try await medianAsync { try await runner.run(arguments, in: root, readOnly: true) }
                Self.emit(
                    "git_status_fsmonitor_after_\(target)_changes_nolock", size, seconds: timing.seconds,
                    extra: "changed=\(changed) bytes=\(timing.value.stdout.count) fsmn=\(try Self.indexFacts(atPath: indexPath).hasFSMonitor ? 1 : 0)"
                )
            }
            try await controlRunner.run(["fsmonitor--daemon", "stop"], in: root)
            try await runner.run(["config", "--unset", "core.fsmonitor"], in: root)
            try await runner.run(["update-index", "--no-fsmonitor"], in: root)
        } catch {
            // 失敗しても常駐プロセスは残さない。止められなかったことも伝えたうえで、元の失敗を投げる。
            do {
                try await controlRunner.run(["fsmonitor--daemon", "stop"], in: root)
            } catch let stopError {
                print("fsmonitor--daemon を止められなかった: \(stopError)")
            }
            throw error
        }
    }

    /// 追跡中のファイルのうち、全体に散らした `from..<to` 番目を書き換える（`applyChanges` とは別の中身）。
    private static func touchFiles(root: String, fileCount: Int, from: Int, to: Int) throws {
        guard to > from else { return }
        let step = max(1, fileCount / 1_000)
        for number in from..<to {
            let index = (number * step + 7) % fileCount
            let path = root + "/" + directoryPath(for: index) + "/file-\(index).txt"
            try Data("touched \(index)\n".utf8).write(to: URL(fileURLWithPath: path))
        }
    }

    /// それぞれの設定で、次の 3 とおりを測る。
    /// - `nolock`: アプリと同じ `--no-optional-locks` 付き（git は索引を書き戻さない）。
    /// - `locked`: `--no-optional-locks` なし（git が索引に untracked cache や fsmonitor の情報を書き戻せる）。
    /// - `nolock_primed`: `locked` の後に、書き戻された索引のまま `--no-optional-locks` 付きで読む。
    private func measureStatusOptions(size: Int, root: String, sandbox: GitSandbox) async throws {
        let runner = sandbox.runner
        // git の文面で「対応していない」を見分けるため、制御の命令は英語で出させる。
        let controlRunner = sandbox.runner(adding: ["LC_ALL": "C"])
        let indexPath = root + "/.git/index"
        let savedIndex = root + "-index-copy"
        let fileManager = FileManager.default
        try fileManager.copyItem(atPath: indexPath, toPath: savedIndex)

        for option in try statusOptions() {
            // 毎回、計測前の索引に戻してから設定を書く（前の設定で付いた拡張を持ち越さない）。
            try fileManager.removeItem(atPath: indexPath)
            try fileManager.copyItem(atPath: savedIndex, toPath: indexPath)
            for entry in option.config {
                try await runner.run(["config", entry.key, entry.value], in: root)
            }
            var daemonStarted = false
            do {
                if option.usesFSMonitor {
                    do {
                        try await controlRunner.run(["fsmonitor--daemon", "start"], in: root)
                        daemonStarted = true
                    } catch let error as GitError where error.stderr.lowercased().contains("not supported") {
                        let reason = error.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                        print("PERF git_status_\(option.name) files=\(size) seconds=NA unsupported=1 reason=\(reason.replacingOccurrences(of: " ", with: "_"))")
                        fflush(stdout)
                        try await removeConfig(option, root: root, runner: runner)
                        continue
                    }
                }
                if let version = option.indexVersion {
                    try await runner.run(["update-index", "--index-version", String(version)], in: root)
                }
                for (mode, readOnly, warmUp) in [("nolock", true, true), ("locked", false, true), ("nolock_primed", true, false)] {
                    if warmUp { _ = try await runner.run(option.arguments, in: root, readOnly: readOnly) }
                    let timing = try await medianAsync { try await runner.run(option.arguments, in: root, readOnly: readOnly) }
                    let index = try Self.indexFacts(atPath: indexPath)
                    Self.emit(
                        "git_status_\(option.name)_\(mode)", size, seconds: timing.seconds,
                        extra: "bytes=\(timing.value.stdout.count) index_version=\(index.version) untr=\(index.hasUntrackedCache ? 1 : 0) fsmn=\(index.hasFSMonitor ? 1 : 0)"
                    )
                }
                if daemonStarted {
                    daemonStarted = false
                    try await controlRunner.run(["fsmonitor--daemon", "stop"], in: root)
                }
                try await removeConfig(option, root: root, runner: runner)
            } catch {
                // 失敗しても常駐プロセスは残さない。止められなかったことも伝えたうえで、元の失敗を投げる。
                if daemonStarted {
                    do {
                        try await controlRunner.run(["fsmonitor--daemon", "stop"], in: root)
                    } catch let stopError {
                        print("fsmonitor--daemon を止められなかった: \(stopError)")
                    }
                }
                throw error
            }
        }
        // 最後の設定のあとも、計測前の索引に戻しておく。
        try fileManager.removeItem(atPath: indexPath)
        try fileManager.copyItem(atPath: savedIndex, toPath: indexPath)
        try fileManager.removeItem(atPath: savedIndex)
    }

    private func removeConfig(_ option: StatusOption, root: String, runner: GitRunner) async throws {
        for entry in option.config {
            try await runner.run(["config", "--unset", entry.key], in: root)
        }
    }

    /// 索引ファイルの形式（ヘッダーの 4〜8 バイト目）と、untracked cache（`UNTR`）・fsmonitor（`FSMN`）の拡張の有無。
    /// 拡張の有無は署名のバイト列を探すだけの目安（このテストのパスにはこれらの文字列が無い）。
    private static func indexFacts(atPath path: String) throws -> (version: Int, hasUntrackedCache: Bool, hasFSMonitor: Bool) {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard data.count >= 12, data.prefix(4) == Data("DIRC".utf8) else {
            throw NSError(domain: "PerformanceMeasurementTests", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "索引ファイルの形が読めない: \(path)",
            ])
        }
        let header = [UInt8](data[data.startIndex + 4..<data.startIndex + 8])
        let version = header.reduce(0) { $0 << 8 | Int($1) }
        return (version, data.range(of: Data("UNTR".utf8)) != nil, data.range(of: Data("FSMN".utf8)) != nil)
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
