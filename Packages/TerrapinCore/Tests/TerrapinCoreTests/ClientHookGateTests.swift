import XCTest
import TerrapinIPC
@testable import TerrapinCore

/// `ClientHookGate` を、一時フォルダに置いたシェルスクリプトと登録ファイルで確かめる。名前はすべて架空。
final class ClientHookGateTests: XCTestCase {
    private var base = ""
    private var root = ""
    private var storePath = ""

    override func setUp() async throws {
        let baseURL = FileManager.default.temporaryDirectory.appendingPathComponent("terrapin-gate-test-\(UUID().uuidString)")
        let repo = baseURL.appendingPathComponent("work/サンプル 店舗")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        base = PathKey.normalize(baseURL)
        root = PathKey.normalize(repo)
        storePath = (base as NSString).appendingPathComponent("settings/hooks.json")
    }

    override func tearDown() async throws {
        if !base.isEmpty { try? FileManager.default.removeItem(atPath: base) }
    }

    /// 実行できるシェルスクリプトを置いて、そのパスを返す。
    private func script(_ name: String, _ body: String) throws -> String {
        let path = (base as NSString).appendingPathComponent("scripts/\(name)")
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    private func hook(
        _ executable: String, kind: ClientHookKind = .prePush, scope: String? = nil,
        waits: Bool = true, aborts: Bool = false, enabled: Bool = true
    ) -> ClientHook {
        ClientHook(
            kind: kind, repositoryPath: scope ?? (base as NSString).appendingPathComponent("work"), executable: executable,
            waitsForCompletion: waits, abortsOnFailure: aborts, isEnabled: enabled
        )
    }

    private func gate(_ hooks: [ClientHook], environment: [String: String] = ["PATH": "/usr/bin:/bin"]) throws -> ClientHookGate {
        try ClientHookStore.save(hooks, to: storePath)
        return ClientHookGate(storePath: storePath, environment: environment)
    }

    func testNoStoreFileRunsNothing() async throws {
        let gate = ClientHookGate(storePath: storePath, environment: [:])
        let report = try await gate.run(.preCommit, repositoryRoot: root)
        XCTAssertTrue(report.isEmpty)
        XCTAssertEqual(report.outputLines, [])
        XCTAssertNil(report.failureSummary)
    }

    func testSuccessfulHookGetsArgumentsWorkingDirectoryAndEnvironment() async throws {
        let path = try script("check.sh", #"""
        echo "pwd=$(pwd)"
        echo "files:"; cat "$1"
        echo "message:"; cat "$2"; echo
        echo "cwd=$3"
        echo "env=$TERRAPIN_TEST_VALUE"
        """#)
        let gate = try gate([hook(path, kind: .preCommit)], environment: ["PATH": "/usr/bin:/bin", "TERRAPIN_TEST_VALUE": "架空の値"])
        let report = try await gate.run(.preCommit, repositoryRoot: root, files: ["カート.swift", "docs/a b.md"], message: "件名\n本文")
        XCTAssertEqual(report.result.outcomes.count, 1)
        XCTAssertEqual(report.result.outcomes[0].result, .finished(exitCode: 0))
        let lines = report.result.outcomes[0].stdout.components(separatedBy: "\n")
        XCTAssertEqual(PathKey.normalize(path: String(lines[0].dropFirst("pwd=".count))), root)
        XCTAssertEqual(Array(lines[1...7]), ["files:", "カート.swift", "docs/a b.md", "message:", "件名", "本文", "cwd=\(root)"])
        XCTAssertEqual(lines[8], "env=架空の値")
        XCTAssertFalse(report.hasFailure)
        XCTAssertNil(report.failureSummary)
        XCTAssertEqual(report.outputLines.first, "[pre-commit] check.sh: 終了コード 0")
    }

    func testAbortingFailureThrowsWithNameExitCodeAndTail() async throws {
        let failing = try script("guard.sh", #"""
        i=1
        while [ $i -le 30 ]; do echo "line $i"; i=$((i + 1)); done
        echo "送れません" >&2
        exit 4
        """#)
        let marker = (base as NSString).appendingPathComponent("after-ran")
        let after = try script("after.sh", "touch \"\(marker)\"")
        let gate = try gate([hook(failing, aborts: true), hook(after)])
        do {
            _ = try await gate.run(.prePush, repositoryRoot: root)
            XCTFail("止めるはず")
        } catch let error as ClientHookGateError {
            guard case .aborted(let report) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(report.result.outcomes.count, 1)
            XCTAssertEqual(report.result.abortingOutcome?.result, .finished(exitCode: 4))
            let message = error.message
            XCTAssertTrue(message.hasPrefix("フックが失敗したため、操作を実行しませんでした。"), message)
            XCTAssertTrue(message.contains("フック「guard.sh」（pre-push）: 終了コード 4"), message)
            XCTAssertTrue(message.hasSuffix("line 30\n送れません"), message)
            // 末尾だけを見せる（30 行 + 1 行のうち最後の 20 行）。
            XCTAssertFalse(message.contains("line 11\n"), message)
            XCTAssertTrue(message.contains("line 12\n"), message)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker), "止めたあとのフックは動かない")
    }

    func testFailureAfterOperationSaysOperationIsDone() async throws {
        let failing = try script("notify.sh", "exit 2")
        let gate = try gate([hook(failing, kind: .postPush, aborts: true)])
        do {
            _ = try await gate.run(.postPush, repositoryRoot: root)
            XCTFail("失敗を返すはず")
        } catch let error as ClientHookGateError {
            XCTAssertTrue(error.message.hasPrefix("操作は済んでいますが、そのあとのフックが失敗しました。"), error.message)
        }
    }

    func testNonAbortingFailureIsReportedButDoesNotThrow() async throws {
        let failing = try script("lint.sh", "echo 警告 >&2; exit 1")
        let ok = try script("ok.sh", "echo done")
        let gate = try gate([hook(failing), hook(ok)])
        let report = try await gate.run(.prePush, repositoryRoot: root)
        XCTAssertEqual(report.result.outcomes.count, 2)
        XCTAssertTrue(report.hasFailure)
        XCTAssertEqual(report.failureSummary, "フック「lint.sh」（pre-push）: 終了コード 1\n警告")
        XCTAssertEqual(report.outputLines, [
            "[pre-push] lint.sh: 終了コード 1", "警告",
            "[pre-push] ok.sh: 終了コード 0", "done",
        ])
    }

    func testNonWaitingHookReturnsAtOnceAndNeverStops() async throws {
        let marker = (base as NSString).appendingPathComponent("background-done")
        let slow = try script("slow.sh", "sleep 0.5; touch \"\(marker)\"; exit 9")
        // 待たない設定では「止める」は意味を持たない（保存ファイルを手で書いた場合も含めて）。
        let gate = try gate([hook(slow, waits: false, aborts: true)])
        let started = Date()
        let report = try await gate.run(.prePush, repositoryRoot: root)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.4, "待たないはずが待っている")
        XCTAssertEqual(report.result.outcomes.map(\.result), [.launched])
        XCTAssertFalse(report.hasFailure)
        XCTAssertEqual(report.outputLines, ["[pre-push] slow.sh: 起動しました（終わるのを待ちません）"])
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: marker) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker))
    }

    func testOutOfScopeFolderDisabledAndOtherKindDoNotRun() async throws {
        let marker = (base as NSString).appendingPathComponent("ran")
        let path = try script("mark.sh", "echo x >> \"\(marker)\"")
        let gate = try gate([
            // 名前の先頭だけが同じ別フォルダ（work-old）は対象外。
            hook(path, scope: (base as NSString).appendingPathComponent("work-old"), aborts: true),
            hook(path, aborts: true, enabled: false),
            hook(path, kind: .postPush, aborts: true),
        ])
        let report = try await gate.run(.prePush, repositoryRoot: root)
        XCTAssertTrue(report.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
    }

    func testBrokenStoreStopsWithReason() async throws {
        try FileManager.default.createDirectory(
            atPath: (storePath as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
        try Data("{ broken".utf8).write(to: URL(fileURLWithPath: storePath))
        let gate = ClientHookGate(storePath: storePath, environment: [:])
        do {
            _ = try await gate.run(.preCommit, repositoryRoot: root)
            XCTFail("読めない登録は投げる")
        } catch let error as ClientHookGateError {
            guard case .storeUnreadable(let kind, let path, _) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(kind, .preCommit)
            XCTAssertEqual(path, storePath)
            XCTAssertTrue(error.message.contains("読めないため、操作を止めました"), error.message)
        }
        do {
            _ = try await gate.run(.postCommit, repositoryRoot: root)
            XCTFail("後のフックでも読めない登録は投げる")
        } catch let error as ClientHookGateError {
            XCTAssertTrue(error.message.contains("操作は済んでいますが、そのあとのフック（post-commit）を実行できませんでした"), error.message)
        }

        try Data(#"{"version":7,"hooks":[]}"#.utf8).write(to: URL(fileURLWithPath: storePath))
        do {
            _ = try await gate.run(.preCommit, repositoryRoot: root)
            XCTFail("未対応の形式は投げる")
        } catch let error as ClientHookGateError {
            XCTAssertTrue(error.message.contains("バージョン 7"), error.message)
            XCTAssertFalse(error.message.contains("版"), error.message)
        }
    }

    func testLaunchFailureOfAbortingHookStops() async throws {
        let gate = try gate([hook((base as NSString).appendingPathComponent("scripts/none.sh"), aborts: true)])
        do {
            _ = try await gate.run(.prePush, repositoryRoot: root)
            XCTFail("起動できないフックは止める")
        } catch let error as ClientHookGateError {
            XCTAssertTrue(error.message.contains("フック「none.sh」（pre-push）: 起動できませんでした"), error.message)
        }
    }

    func testKindsBeforeAndAfter() {
        XCTAssertEqual(ClientHookKind.allCases.filter(\.runsBeforeOperation), [.startCommit, .preCommit, .prePush, .preRebase])
    }

    // MARK: - pre-rebase

    func testRebaseMessageHasUpstreamThenBranch() {
        XCTAssertEqual(ClientHookRebase.message(upstream: "main", branch: "feature/payment"), "main\nfeature/payment\n")
        XCTAssertEqual(ClientHookRebase.message(upstream: "origin/main", branch: nil), "origin/main\nHEAD\n", "detached HEAD")
        XCTAssertEqual(ClientHookRebase.message(upstream: "main", branch: ""), "main\nHEAD\n")
    }

    /// pre-rebase フックには、空の対象ファイル一覧と、載せ替え先・ブランチを書いたメッセージのファイルが渡る。
    func testPreRebaseHookReceivesUpstreamAndBranch() async throws {
        let path = try script("rebase-check.sh", #"""
        echo "files=$(wc -l < "$1" | tr -d ' ')"
        cat "$2"
        """#)
        let gate = try gate([hook(path, kind: .preRebase)])
        let report = try await gate.run(
            .preRebase, repositoryRoot: root, files: [],
            message: ClientHookRebase.message(upstream: "main", branch: "feature/payment")
        )
        XCTAssertEqual(report.result.outcomes.count, 1)
        XCTAssertEqual(report.result.outcomes[0].stdout, "files=0\nmain\nfeature/payment\n")
    }
}
