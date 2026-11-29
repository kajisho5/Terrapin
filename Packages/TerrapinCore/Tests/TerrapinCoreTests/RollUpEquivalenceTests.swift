import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// 速くした実装（土台＋差分の 2 層、親を 1 つずつたどる、ASCII の正規化を飛ばす）が、
/// 元の素直な実装と同じ結果になることを、乱数で作った多数のケースで確かめる。名前はすべて架空。
final class RollUpEquivalenceTests: XCTestCase {
    // MARK: - 参照用: 元の素直な実装（変えないこと）

    private enum Reference {
        static func compute(tracked: [String], entries: [StatusEntry], propagateUntracked: Bool)
            -> (badges: [String: BadgeState], inherited: [String: BadgeState]) {
            var badges: [String: BadgeState] = ["": .clean]
            var inherited: [String: BadgeState] = [:]
            for file in tracked {
                badges[file] = .clean
                for ancestor in ancestors(of: file) {
                    if badges[ancestor] != nil { break }
                    badges[ancestor] = .clean
                }
            }
            for entry in entries {
                if let current = badges[entry.path], current != .clean, current < entry.state {
                } else {
                    badges[entry.path] = entry.state
                }
                if entry.isDirectory { inherited[entry.path] = entry.state }
                let propagates: Bool
                switch entry.state {
                case .conflict, .modified, .added: propagates = true
                case .untracked: propagates = propagateUntracked
                case .clean, .ignored, .none: propagates = false
                }
                guard propagates else { continue }
                for ancestor in ancestors(of: entry.path) {
                    if let current = badges[ancestor], current <= entry.state { break }
                    badges[ancestor] = entry.state
                }
            }
            return (badges, inherited)
        }

        static func badge(_ path: String, badges: [String: BadgeState], inherited: [String: BadgeState]) -> BadgeState {
            if let badge = badges[path] { return badge }
            for ancestor in ancestors(of: path) {
                if let value = inherited[ancestor] { return value }
            }
            return .none
        }

        static func ancestors(of path: String) -> [String] {
            guard !path.isEmpty else { return [] }
            var result: [String] = []
            var current = Substring(path)
            while let slash = current.lastIndex(of: "/") {
                current = current[..<slash]
                result.append(String(current))
            }
            result.append("")
            return result
        }

        static func parseTrackedFiles(_ data: Data) -> [String] {
            data.split(separator: 0, omittingEmptySubsequences: true)
                .map { String(decoding: $0, as: UTF8.self).precomposedStringWithCanonicalMapping }
        }
    }

    // MARK: - 乱数（種を固定して毎回同じケースを作る）

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            // SplitMix64
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// フォルダ名・ファイル名の材料。日本語、濁点つき（合成済みと分離した形の両方）、空白、記号を混ぜる。
    private static let names = [
        "src", "docs", "app", "lib", "tests", "README.md", "main.swift", "notes.txt", ".env", "build",
        "作業 フォルダ", "設計メモ.md", "がぎぐ", "か\u{3099}き\u{3099}", "ハ\u{309A}ン.txt", "パン.txt", "日本語",
        "sample shop", "cart-badge", "x", "y.txt", "z",
    ]

    private struct Case {
        var tracked: [String]
        var entries: [StatusEntry]
        var propagateUntracked: Bool
        /// 突き合わせに使う、引き当てるパス（存在しない子や未知のパスも含む）。
        var probes: [String]
    }

    private static func randomPath<G: RandomNumberGenerator>(depth: Int, using rng: inout G) -> String {
        (0..<depth).map { _ in names.randomElement(using: &rng)! }.joined(separator: "/")
    }

    private static func makeCase<G: RandomNumberGenerator>(using rng: inout G) -> Case {
        let trackedCount = Int.random(in: 0...40, using: &rng)
        var trackedSet = Set<String>()
        var tracked: [String] = []
        for _ in 0..<trackedCount {
            let path = randomPath(depth: Int.random(in: 1...5, using: &rng), using: &rng)
            if trackedSet.insert(path).inserted { tracked.append(path) }
        }
        // `git ls-files` は並んで出るが、並んでいなくても同じ結果になることも確かめる。
        if Bool.random(using: &rng) { tracked.sort() } else { tracked.shuffle(using: &rng) }

        var entries: [StatusEntry] = []
        let entryCount = Int.random(in: 0...15, using: &rng)
        for _ in 0..<entryCount {
            let kind = Int.random(in: 0..<10, using: &rng)
            let existing = tracked.randomElement(using: &rng)
            let fresh = randomPath(depth: Int.random(in: 1...4, using: &rng), using: &rng)
            switch kind {
            case 0:   // 変更
                entries.append(StatusEntry(path: existing ?? fresh, state: .modified, xy: ".M"))
            case 1:   // 追加（索引に入った新しいファイル。追跡一覧にも入っていることが多い）
                entries.append(StatusEntry(path: existing ?? fresh, state: .added, xy: "A."))
            case 2:   // 削除（「変更」として出る）
                entries.append(StatusEntry(path: existing ?? fresh, state: .modified, xy: "D."))
            case 3:   // 競合
                entries.append(StatusEntry(path: existing ?? fresh, state: .conflict, xy: "UU"))
            case 4:   // 未追跡のファイル
                entries.append(StatusEntry(path: fresh, state: .untracked, xy: "??"))
            case 5:   // 未追跡のフォルダ（配下は引き継ぐ）
                entries.append(StatusEntry(path: fresh, state: .untracked, isDirectory: true, xy: "??"))
            case 6:   // 無視（ファイルまたはフォルダ）
                entries.append(StatusEntry(path: fresh, state: .ignored, isDirectory: Bool.random(using: &rng), xy: "!!"))
            case 7:   // サブモジュール（追跡中のパスに、中の状態つきで出る）
                let state: BadgeState = [.modified, .untracked, .added].randomElement(using: &rng)!
                entries.append(StatusEntry(
                    path: existing ?? fresh, state: state, xy: ".M",
                    submodule: SubmoduleWorkState(commitChanged: state == .modified, trackedModified: false, hasUntracked: state == .untracked)
                ))
            case 8:   // 同じパスに複数の行（索引の削除と未追跡など）
                let path = existing ?? fresh
                entries.append(StatusEntry(path: path, state: .modified, xy: "D."))
                entries.append(StatusEntry(path: path, state: .untracked, xy: "??"))
            default:  // 入れ子: 追跡中のフォルダそのものに状態が付く行
                let folder = (existing.map { RollUp.ancestors(of: $0).first ?? "" }) ?? fresh
                let state: BadgeState = [.untracked, .ignored, .clean].randomElement(using: &rng)!
                entries.append(StatusEntry(path: folder, state: state, isDirectory: state != .clean, xy: "??"))
            }
        }
        entries.shuffle(using: &rng)

        var probes = Set<String>(tracked)
        for path in tracked { probes.formUnion(RollUp.ancestors(of: path)) }
        for entry in entries {
            probes.insert(entry.path)
            probes.formUnion(RollUp.ancestors(of: entry.path))
            // 未追跡・無視のフォルダの配下（引き継ぎ）。
            probes.insert(entry.path + "/" + randomPath(depth: Int.random(in: 1...3, using: &rng), using: &rng))
        }
        for _ in 0..<10 { probes.insert(randomPath(depth: Int.random(in: 1...4, using: &rng), using: &rng)) }
        probes.insert("")
        return Case(tracked: tracked, entries: entries, propagateUntracked: Bool.random(using: &rng), probes: probes.sorted())
    }

    // MARK: - 突き合わせ

    func testFastImplementationMatchesReferenceOnRandomCases() {
        var rng = SeededGenerator(state: 0x7E22_A914)
        for number in 0..<2_000 {
            let sample = Self.makeCase(using: &rng)
            let expected = Reference.compute(tracked: sample.tracked, entries: sample.entries, propagateUntracked: sample.propagateUntracked)

            // 2 層のスナップショット。
            let base = RollUp.CleanBase(tracked: sample.tracked)
            let layered = RollUp.overlay(on: base, entries: sample.entries, propagateUntracked: sample.propagateUntracked)
            let sut = RepoSnapshot(root: "/repo", branch: "main", layered: layered)
            // 外から辞書で作ったスナップショット（元の持ち方）。
            let flat = RepoSnapshot(root: "/repo", branch: "main", badges: expected.badges, inheritedDirectories: expected.inherited)

            XCTAssertEqual(sut.badges, expected.badges, "ケース \(number): まとめた辞書が違う")
            XCTAssertEqual(sut.inheritedDirectories, expected.inherited, "ケース \(number): 引き継ぐフォルダが違う")
            XCTAssertEqual(sut.hasChanges, flat.hasChanges, "ケース \(number): hasChanges が違う")
            for path in sample.probes {
                let want = Reference.badge(path, badges: expected.badges, inherited: expected.inherited)
                XCTAssertEqual(sut.badge(forRelativePath: path), want, "ケース \(number): \(path)")
                XCTAssertEqual(flat.badge(forRelativePath: path), want, "ケース \(number): 辞書から作ったもの \(path)")
                XCTAssertEqual(sut.badge(forAbsolutePath: path.isEmpty ? "/repo" : "/repo/" + path), want, "ケース \(number): 絶対パス \(path)")
            }

            // 比べ方: 持ち方が違っても中身が同じなら等しい。
            XCTAssertEqual(sut, flat, "ケース \(number): 土台つきと辞書だけのものが等しくない")
            let rebuilt = RepoSnapshot(
                root: "/repo", branch: "main",
                layered: RollUp.overlay(on: RollUp.CleanBase(tracked: sample.tracked.reversed()), entries: sample.entries, propagateUntracked: sample.propagateUntracked)
            )
            XCTAssertEqual(sut, rebuilt, "ケース \(number): 同じ中身の別の土台で等しくない")

            // compute（まとめた結果を返す公開 API）も同じ。
            let computed = RollUp.compute(tracked: sample.tracked, entries: sample.entries, propagateUntracked: sample.propagateUntracked)
            XCTAssertEqual(computed.badges, expected.badges, "ケース \(number): compute が違う")
            XCTAssertEqual(computed.inheritedDirectories, expected.inherited)
        }
    }

    func testSnapshotsDifferWhenContentDiffers() {
        var rng = SeededGenerator(state: 0x51A7_0C0D)
        for number in 0..<500 {
            let sample = Self.makeCase(using: &rng)
            guard let target = sample.tracked.first else { continue }
            let base = RollUp.CleanBase(tracked: sample.tracked)
            let a = RepoSnapshot(root: "/repo", branch: "main", layered: RollUp.overlay(on: base, entries: sample.entries, propagateUntracked: true))
            let extra = sample.entries + [StatusEntry(path: target, state: .conflict, xy: "UU")]
            let b = RepoSnapshot(root: "/repo", branch: "main", layered: RollUp.overlay(on: base, entries: extra, propagateUntracked: true))
            let expectedEqual = Reference.compute(tracked: sample.tracked, entries: sample.entries, propagateUntracked: true).badges
                == Reference.compute(tracked: sample.tracked, entries: extra, propagateUntracked: true).badges
            XCTAssertEqual(a == b, expectedEqual, "ケース \(number)")

            // 土台の中身が違う（索引が変わった）場合も、中身で比べる。
            let grown = RollUp.CleanBase(tracked: sample.tracked + ["追加分/新しい.txt"])
            let c = RepoSnapshot(root: "/repo", branch: "main", layered: RollUp.overlay(on: grown, entries: sample.entries, propagateUntracked: true))
            XCTAssertNotEqual(a, c, "ケース \(number)")
        }
    }

    func testOverlayDoesNotChangeSharedBase() {
        let tracked = ["src/main.swift", "src/作業 フォルダ/設計メモ.md", "README.md"]
        let base = RollUp.CleanBase(tracked: tracked)
        let before = base.paths
        let modified = RepoSnapshot(
            root: "/repo", branch: "main",
            layered: RollUp.overlay(on: base, entries: [StatusEntry(path: "src/main.swift", state: .modified, xy: ".M")], propagateUntracked: true)
        )
        let clean = RepoSnapshot(root: "/repo", branch: "main", layered: RollUp.overlay(on: base, entries: [], propagateUntracked: true))
        XCTAssertEqual(base.paths, before)
        XCTAssertEqual(modified.badge(forRelativePath: "src"), .modified)
        XCTAssertEqual(clean.badge(forRelativePath: "src"), .clean)
        XCTAssertEqual(clean.badge(forRelativePath: "src/main.swift"), .clean)
        XCTAssertTrue(clean.overlay.isEmpty, "変更が無ければ差分は空")
        XCTAssertLessThanOrEqual(modified.overlay.count, 3, "差分は変更されたファイルとその親だけ")
    }

    func testUntrackedDirectoryInheritanceAndIgnoredStayTheSame() {
        let base = RollUp.CleanBase(tracked: ["README.md", "app/main.swift"])
        let entries = [
            StatusEntry(path: "Tests/CartTests", state: .untracked, isDirectory: true, xy: "??"),
            StatusEntry(path: "app/build", state: .ignored, isDirectory: true, xy: "!!"),
            StatusEntry(path: ".env", state: .ignored, xy: "!!"),
        ]
        for propagate in [true, false] {
            let sut = RepoSnapshot(root: "/repo", branch: nil, layered: RollUp.overlay(on: base, entries: entries, propagateUntracked: propagate))
            XCTAssertEqual(sut.badge(forRelativePath: "Tests/CartTests/deep/more/x.swift"), .untracked)
            XCTAssertEqual(sut.badge(forRelativePath: "Tests"), propagate ? .untracked : .none)
            XCTAssertEqual(sut.badge(forRelativePath: "app/build/out.o"), .ignored)
            XCTAssertEqual(sut.badge(forRelativePath: "app"), .clean)
            XCTAssertEqual(sut.badge(forRelativePath: ".env"), .ignored)
            XCTAssertEqual(sut.badge(forRelativePath: ""), propagate ? .untracked : .clean)
            XCTAssertEqual(sut.badge(forRelativePath: "unknown/child"), .none)
        }
    }

    // MARK: - 追跡一覧の解析

    func testParseTrackedFilesMatchesReference() {
        var rng = SeededGenerator(state: 0x0A5C_11FA)
        let pieces: [[UInt8]] = [
            Array("src/main.swift".utf8), Array("README.md".utf8), Array("sample shop/notes.txt".utf8),
            Array("作業 フォルダ/設計メモ.md".utf8),
            Array("か\u{3099}き\u{3099}/ハ\u{309A}ン.txt".utf8),   // 分離した形（NFD）。正規化で合成済みになる
            Array("がぎ/パン.txt".utf8),
            Array("e\u{301}cole.txt".utf8),
            [0x61, 0xFF, 0x62],          // UTF-8 として不正なバイト
            [0xE3, 0x81],                // 途中で切れた文字
            Array("x".utf8),
        ]
        for number in 0..<1_000 {
            var data = Data()
            if Bool.random(using: &rng) { data.append(0) }   // 先頭の区切り
            for _ in 0..<Int.random(in: 0...20, using: &rng) {
                data.append(contentsOf: pieces.randomElement(using: &rng)!)
                data.append(contentsOf: [UInt8](repeating: 0, count: Int.random(in: 1...2, using: &rng)))
            }
            if Bool.random(using: &rng), !data.isEmpty { data.removeLast() }   // 末尾の区切りなし
            XCTAssertEqual(StatusService.parseTrackedFiles(data), Reference.parseTrackedFiles(data), "ケース \(number)")
        }
        XCTAssertEqual(StatusService.parseTrackedFiles(Data()), [])
        XCTAssertEqual(StatusService.parseTrackedFiles(Data([0, 0])), [])
        XCTAssertEqual(StatusService.parseTrackedFiles(Data("か\u{3099}".utf8)), ["が"])
        // Data の一部分（先頭がずれたもの）でも正しく読む。
        let whole = Data([0x7A, 0]) + Data("a/b.txt".utf8) + Data([0]) + Data("か\u{3099}".utf8)
        let slice = whole.dropFirst(2)
        XCTAssertEqual(StatusService.parseTrackedFiles(slice), ["a/b.txt", "が"])
    }
}

// MARK: - 実際のリポジトリでの土台の作り直し

final class CleanBaseCacheIntegrationTests: StructureIntegrationTestCase {
    private var shop = ""
    private var cache = TrackedFileCache()

    override func setUp() async throws {
        try await super.setUp()
        shop = try await makeRepository("sample-shop", files: ["README.md": "sample\n", "src/main.txt": "main\n", "作業 フォルダ/設計メモ.md": "memo\n"])
        cache = TrackedFileCache()
    }

    private func snapshot(propagateUntracked: Bool = true) async throws -> RepoSnapshot {
        try await StatusService(runner: runner, propagateUntracked: propagateUntracked, trackedFileCache: cache).snapshot(root: shop)
    }

    /// 同じリポジトリを、元の素直な実装（毎回 ls-files を読んで全部埋める）で読んだ結果。
    private func referenceBadges(propagateUntracked: Bool = true) async throws -> (badges: [String: BadgeState], inherited: [String: BadgeState]) {
        let status = try StatusParser.parse(try await runner.run(StatusService.statusArguments, in: shop, readOnly: true).stdout)
        let trackedOutput = try await runner.run(StatusService.trackedArguments, in: shop, readOnly: true).stdout
        let tracked = trackedOutput.split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self).precomposedStringWithCanonicalMapping }
        let result = RollUp.compute(tracked: tracked, entries: status.entries, propagateUntracked: propagateUntracked)
        return (result.badges, result.inheritedDirectories)
    }

    func testBaseIsSharedWhileIndexIsUnchangedAndRebuiltWhenItChanges() async throws {
        let first = try await snapshot()
        try write("src/main.txt", "edited\n", in: shop)
        try write("scratch/memo.txt", "memo\n", in: shop)
        let edited = try await snapshot()
        XCTAssertTrue(first.base === edited.base, "作業ツリーだけの変更では土台を作り直さない")
        XCTAssertEqual(edited.badge(forRelativePath: "src/main.txt"), .modified)
        XCTAssertEqual(edited.badge(forRelativePath: "scratch/memo.txt"), .untracked)
        XCTAssertEqual(edited.badge(forRelativePath: "scratch/deeper/x.txt"), .untracked, "未追跡フォルダの配下は引き継ぐ")
        XCTAssertNotEqual(first, edited)

        let reference = try await referenceBadges()
        XCTAssertEqual(edited.badges, reference.badges)
        XCTAssertEqual(edited.inheritedDirectories, reference.inherited)

        try await runner.run(["add", "scratch/memo.txt"], in: shop)
        let staged = try await snapshot()
        XCTAssertFalse(edited.base === staged.base, "索引が変わったら土台を作り直す")
        XCTAssertTrue(staged.base.contains("scratch/memo.txt"))
        XCTAssertTrue(staged.base.contains("scratch"))
        XCTAssertEqual(staged.badge(forRelativePath: "scratch/memo.txt"), .added)
        let stagedReference = try await referenceBadges()
        XCTAssertEqual(staged.badges, stagedReference.badges)

        try await runner.run(["commit", "-q", "-m", "second"], in: shop)
        try await runner.run(["checkout", "-q", "--", "src/main.txt"], in: shop)
        let committed = try await snapshot()
        XCTAssertFalse(staged.base === committed.base)
        XCTAssertEqual(committed.badge(forRelativePath: "scratch/memo.txt"), .clean)
        XCTAssertEqual(committed.badge(forRelativePath: ""), .clean)
        XCTAssertTrue(committed.overlay.isEmpty, "変更が無ければ差分は空")
        let committedReference = try await referenceBadges()
        XCTAssertEqual(committed.badges, committedReference.badges)

        let again = try await snapshot()
        XCTAssertTrue(committed.base === again.base)
        XCTAssertEqual(committed, again)
    }

    func testIgnoredAndUntrackedPropagationMatchReference() async throws {
        try write(".gitignore", "build/\n*.log\n", in: shop)
        try await commitAll("ignore", in: shop)
        try write("build/out.o", "o\n", in: shop)
        try write("src/debug.log", "log\n", in: shop)
        try write("作業 フォルダ/下書き.txt", "draft\n", in: shop)
        for propagate in [true, false] {
            let sut = try await snapshot(propagateUntracked: propagate)
            let reference = try await referenceBadges(propagateUntracked: propagate)
            XCTAssertEqual(sut.badges, reference.badges)
            XCTAssertEqual(sut.inheritedDirectories, reference.inherited)
            XCTAssertEqual(sut.badge(forRelativePath: "build/out.o"), .ignored)
            XCTAssertEqual(sut.badge(forRelativePath: "src"), .clean)
            XCTAssertEqual(sut.badge(forRelativePath: "作業 フォルダ"), propagate ? .untracked : .clean)
        }
    }
}
