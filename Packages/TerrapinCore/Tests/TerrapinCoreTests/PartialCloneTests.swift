import XCTest
@testable import TerrapinCore

/// 部分クローン（`--filter=blob:none`）と浅い複製（`--depth`）。Issue #82。
/// 一時フォルダのリポジトリを `file://` のリモートに見立てる。ネットワークには出ない。名前はすべて架空。
final class PartialCloneTests: XCTestCase {
    private var sandbox: GitSandbox!

    override func setUp() async throws {
        sandbox = try GitSandbox()
    }

    override func tearDown() async throws {
        sandbox?.remove()
    }

    // MARK: - 引数の組み立て

    func testDefaultOptionsAddNothing() throws {
        XCTAssertEqual(try CloneOptions().arguments(), [])
        XCTAssertEqual(
            try RepositoryOperations.cloneArguments(url: "https://example.invalid/sample-shop.git", destination: "/tmp/sample-shop"),
            ["clone", "--progress", "--", "https://example.invalid/sample-shop.git", "/tmp/sample-shop"]
        )
    }

    func testFilterAndDepthComeBeforeTheSeparator() throws {
        XCTAssertEqual(try CloneOptions(omitsBlobs: true).arguments(), ["--filter=blob:none"])
        XCTAssertEqual(try CloneOptions(depth: 20).arguments(), ["--depth=20"])
        XCTAssertEqual(
            try RepositoryOperations.cloneArguments(
                url: "file:///srv/sample-shop.git", destination: "/tmp/sample-shop", options: CloneOptions(omitsBlobs: true, depth: 1)
            ),
            ["clone", "--progress", "--filter=blob:none", "--depth=1", "--", "file:///srv/sample-shop.git", "/tmp/sample-shop"]
        )
    }

    func testDepthBelowOneIsRejectedBeforeRunningGit() {
        for depth in [0, -1] {
            XCTAssertThrowsError(try CloneOptions(depth: depth).arguments()) { error in
                XCTAssertEqual(error as? RepositoryOperationError, .invalidArgument(String(depth)))
            }
        }
    }

    func testDepthTextAcceptsOnlyPositiveIntegers() {
        XCTAssertEqual(CloneOptions.depth(fromText: "1"), 1)
        XCTAssertEqual(CloneOptions.depth(fromText: " 50 "), 50)
        for text in ["", "0", "-3", "1.5", "ten", "１０", "1 0", "99999999999999999999999"] {
            XCTAssertNil(CloneOptions.depth(fromText: text), "「\(text)」は受け付けない")
        }
    }

    // MARK: - 設定の読み方

    func testStateReadsPromisorRemotesAndFilter() {
        let entries: [(key: String, value: String)] = [
            ("remote.origin.promisor", "true"),
            ("remote.origin.partialclonefilter", "blob:none"),
            ("remote.backup.example.promisor", "false"),
        ]
        let state = PartialCloneService.state(entries: entries, isShallow: false)
        XCTAssertEqual(state, PartialCloneState(promisorRemotes: ["origin"], filter: "blob:none", isShallow: false))
        XCTAssertTrue(state.isPartial)
        XCTAssertNotNil(state.readingNotice)
    }

    func testStateReadsTheOlderExtensionAndTheLastValue() {
        let state = PartialCloneService.state(
            entries: [("extensions.partialclone", "origin"), ("remote.origin.promisor", "true"), ("remote.origin.promisor", "false")],
            isShallow: true
        )
        XCTAssertEqual(state.promisorRemotes, ["origin"], "古い書き方（extensions.partialclone）だけでも部分クローンと読む")
        XCTAssertTrue(state.isShallow)

        let none = PartialCloneService.state(entries: [("remote.origin.promisor", "false")], isShallow: false)
        XCTAssertFalse(none.isPartial)
        XCTAssertNil(none.readingNotice)
    }

    func testParsesConfigOutputAndMissingObjectLines() {
        let data = Data("remote.origin.promisor\ntrue\0remote.origin.partialclonefilter\nblob:none\0".utf8)
        let entries = PartialCloneService.parseEntries(data)
        XCTAssertEqual(entries.map(\.key), ["remote.origin.promisor", "remote.origin.partialclonefilter"])
        XCTAssertEqual(entries.map(\.value), ["true", "blob:none"])

        XCTAssertTrue(PartialCloneService.containsMissingObject(Data("abc123\n?def456\n".utf8)))
        XCTAssertFalse(PartialCloneService.containsMissingObject(Data("abc123\ndef456 README?.md\n".utf8)))
        XCTAssertFalse(PartialCloneService.containsMissingObject(Data()))
    }

    func testOutcomeNotesOnlyWhatDidNotTakeEffect() {
        let both = CloneOptions(omitsBlobs: true, depth: 5)
        XCTAssertEqual(CloneOutcome(isShallow: true, hasOmittedObjects: true).notes(for: both), [])
        XCTAssertEqual(CloneOutcome(isShallow: false, hasOmittedObjects: false).notes(for: both).count, 2)
        XCTAssertEqual(CloneOutcome(isShallow: false, hasOmittedObjects: false).notes(for: CloneOptions()), [])
        // コミット 1 つだけの浅い複製には、省けるものがもともと無い。
        XCTAssertEqual(
            CloneOutcome(isShallow: true, hasOmittedObjects: false).notes(for: CloneOptions(omitsBlobs: true, depth: 1)), []
        )
    }

    // MARK: - 本物の git で

    /// コミット 3 つ（README.md を 3 回書き換える）の送り元を作る。
    private func makeOrigin(allowFilter: Bool) async throws -> RepositoryOperations {
        let origin = try await sandbox.makeRepository("origin-shop")
        for number in 1...3 {
            try origin.write("README.md", "v\(number)\n")
            try await origin.commit(message: "コミット \(number)", paths: ["README.md"])
        }
        if allowFilter {
            try await sandbox.runner.run(["config", "uploadpack.allowFilter", "true"], in: origin.root)
        }
        return origin
    }

    private func outcome(of repo: RepositoryOperations) async throws -> CloneOutcome {
        let service = PartialCloneService(runner: sandbox.runner)
        return CloneOutcome(
            isShallow: try await service.state(root: repo.root).isShallow,
            hasOmittedObjects: try await service.hasOmittedObjects(root: repo.root)
        )
    }

    /// `file://` のリモートが `uploadpack.allowFilter` を有効にしていれば、過去のファイルの中身が省かれる。
    /// Blame をすると、足りない中身を git が自分で取りに行く。
    func testPartialCloneOverFileURLOmitsOldBlobsAndBlameFetchesThem() async throws {
        let origin = try await makeOrigin(allowFilter: true)
        let options = CloneOptions(omitsBlobs: true)
        let clone = try await RepositoryOperations.clone(
            url: "file://" + origin.root, into: sandbox.path("部分 クローン"), options: options, runner: sandbox.runner
        )
        XCTAssertEqual(try clone.read("README.md"), "v3\n", "いまのファイルは Clone のときに取る")
        let value1 = try await clone.commitCount()
        XCTAssertEqual(value1, 3, "履歴は全部ある")

        let service = PartialCloneService(runner: sandbox.runner)
        let state = try await service.state(root: clone.root)
        XCTAssertEqual(state, PartialCloneState(promisorRemotes: ["origin"], filter: "blob:none", isShallow: false))
        let value2 = try await service.hasOmittedObjects(root: clone.root)
        XCTAssertTrue(value2, "過去の README.md の中身が省かれている")
        let value3 = try await outcome(of: clone).notes(for: options)
        XCTAssertEqual(value3, [])

        // README.md は 1 行で、毎回書き換えている。Blame は最新とその 1 つ前の中身だけを要るので、省かれた 2 つのうち 1 つを取りに行く。
        let missingBefore = try await missingObjectCount(clone)
        XCTAssertEqual(missingBefore, 2)
        let lines = try await BlameService(runner: sandbox.runner).blame(root: clone.root, path: "README.md")
        XCTAssertEqual(lines.count, 1)
        let missingAfter = try await missingObjectCount(clone)
        XCTAssertEqual(missingAfter, 1, "Blame が足りない中身をリモートから取った")
    }

    /// 手元に無いものの数（`git rev-list --missing=print` の `?` で始まる行。この読み方は取りに行かない）。
    private func missingObjectCount(_ repo: RepositoryOperations) async throws -> Int {
        let result = try await sandbox.runner.run(
            ["rev-list", "--objects", "--missing=print", "HEAD"], in: repo.root, readOnly: true
        )
        return result.stdout.split(separator: UInt8(ascii: "\n")).filter { $0.first == UInt8(ascii: "?") }.count
    }

    /// 送り元が `uploadpack.allowFilter` を有効にしていないと、git は警告を出して全部を取る。設定には部分クローンと書かれる。
    func testFilterIsIgnoredWhenTheRemoteDoesNotAllowIt() async throws {
        let origin = try await makeOrigin(allowFilter: false)
        let options = CloneOptions(omitsBlobs: true)
        let clone = try await RepositoryOperations.clone(
            url: "file://" + origin.root, into: sandbox.path("sample-shop"), options: options, runner: sandbox.runner
        )
        let service = PartialCloneService(runner: sandbox.runner)
        let value5 = try await service.state(root: clone.root).isPartial
        XCTAssertTrue(value5, "設定には部分クローンと書かれる")
        let value6 = try await service.hasOmittedObjects(root: clone.root)
        XCTAssertFalse(value6, "実際には何も省かれていない")
        let value7 = try await outcome(of: clone).notes(for: options).count
        XCTAssertEqual(value7, 1, "効かなかったことを知らせる")
    }

    func testShallowCloneOverFileURLKeepsOnlyTheRequestedCommits() async throws {
        let origin = try await makeOrigin(allowFilter: false)
        let options = CloneOptions(depth: 1)
        let clone = try await RepositoryOperations.clone(
            url: "file://" + origin.root, into: sandbox.path("浅い 複製"), options: options, runner: sandbox.runner
        )
        let value8 = try await clone.commitCount()
        XCTAssertEqual(value8, 1)
        let state = try await PartialCloneService(runner: sandbox.runner).state(root: clone.root)
        XCTAssertTrue(state.isShallow)
        XCTAssertFalse(state.isPartial)
        XCTAssertNil(state.readingNotice)
        let value9 = try await outcome(of: clone).notes(for: options)
        XCTAssertEqual(value9, [])
    }

    func testBothOptionsTogether() async throws {
        let origin = try await makeOrigin(allowFilter: true)
        let options = CloneOptions(omitsBlobs: true, depth: 2)
        let clone = try await RepositoryOperations.clone(
            url: "file://" + origin.root, into: sandbox.path("sample-shop"), options: options, runner: sandbox.runner
        )
        let value10 = try await clone.commitCount()
        XCTAssertEqual(value10, 2)
        let result = try await outcome(of: clone)
        XCTAssertEqual(result, CloneOutcome(isShallow: true, hasOmittedObjects: true))
        XCTAssertEqual(result.notes(for: options), [])
    }

    /// 指定した数より履歴が短いと、浅い複製にはならない。
    func testDepthLongerThanHistoryIsNotShallow() async throws {
        let origin = try await makeOrigin(allowFilter: false)
        let options = CloneOptions(depth: 10)
        let clone = try await RepositoryOperations.clone(
            url: "file://" + origin.root, into: sandbox.path("sample-shop"), options: options, runner: sandbox.runner
        )
        let value11 = try await clone.commitCount()
        XCTAssertEqual(value11, 3)
        let value12 = try await outcome(of: clone).notes(for: options).count
        XCTAssertEqual(value12, 1)
    }

    /// `file://` でない手元のパスからの Clone では、git は 2 つの指定を無視する（警告を出して全部を取る）。
    func testLocalPathIgnoresBothOptions() async throws {
        let origin = try await makeOrigin(allowFilter: true)
        let options = CloneOptions(omitsBlobs: true, depth: 1)
        let clone = try await RepositoryOperations.clone(
            url: origin.root, into: sandbox.path("sample-shop"), options: options, runner: sandbox.runner
        )
        let value13 = try await clone.commitCount()
        XCTAssertEqual(value13, 3)
        let result = try await outcome(of: clone)
        XCTAssertEqual(result, CloneOutcome(isShallow: false, hasOmittedObjects: false))
        XCTAssertEqual(result.notes(for: options).count, 2)
    }

    func testInvalidDepthDoesNotCreateTheFolder() async throws {
        let origin = try await makeOrigin(allowFilter: false)
        let destination = sandbox.path("sample-shop")
        let error = await expectError {
            try await RepositoryOperations.clone(
                url: "file://" + origin.root, into: destination, options: CloneOptions(depth: 0), runner: sandbox.runner
            )
        }
        XCTAssertEqual(error as? RepositoryOperationError, .invalidArgument("0"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination))
    }

    func testOrdinaryRepositoryIsNeitherPartialNorShallow() async throws {
        let origin = try await makeOrigin(allowFilter: false)
        let service = PartialCloneService(runner: sandbox.runner)
        let state = try await service.state(root: origin.root)
        XCTAssertEqual(state, PartialCloneState(promisorRemotes: [], filter: nil, isShallow: false))
        let value14 = try await service.hasOmittedObjects(root: origin.root)
        XCTAssertFalse(value14)
    }

    func testEmptyRepositoryHasNoOmittedObjects() async throws {
        let empty = try await sandbox.makeRepository("空の 店舗")
        let value15 = try await PartialCloneService(runner: sandbox.runner).hasOmittedObjects(root: empty.root)
        XCTAssertFalse(value15)
    }
}
