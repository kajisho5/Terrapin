import XCTest

/// Rebase 画面が、始める前に pre-rebase フック（設定の「フック」タブで登録したもの）を実行することを確かめるテスト。名前はすべて架空。
///
/// フックの登録は、`TERRAPIN_UITEST_HOOKS_PATH`（`HooksModel.uiTestStorePathKey`）で一時ファイルに保存させる
/// （SettingsUITests のフックのテストと同じ）。
final class RebaseHookUITests: TerrapinUITestCase {
    private var rebaseHookStore: URL { siblingURL("hooks/hooks.json") }

    /// 一時フォルダにシェルスクリプトを書く。
    private func writeRebaseHookScript(_ name: String, body: String) throws -> URL {
        let folder = siblingURL("hooks")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    /// pre-rebase のフックを 1 件だけ登録する。
    ///
    /// 実行役はサンドボックスの中にいるので、実行役が書いたスクリプトには隔離の印（com.apple.quarantine）が付き、
    /// アプリがそのファイルを直接実行することはできない。そこで実行ファイルは `/bin/sh` にし、スクリプトは最初の引数として
    /// 読ませる。スクリプトの中の `$@` には、自動で付く 3 つ（対象ファイルの一覧・メッセージ・作業フォルダ）が入る。
    private func storeRebaseHook(script: URL, abortsOnFailure: Bool) throws {
        let hook: [String: Any] = [
            "id": UUID().uuidString, "kind": "pre-rebase", "repositoryPath": repo.path, "executable": "/bin/sh",
            "arguments": [script.path], "waitsForCompletion": true, "abortsOnFailure": abortsOnFailure,
            "isEnabled": true,
        ]
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "hooks": [hook]])
        try data.write(to: rebaseHookStore)
    }

    /// 失敗して止める pre-rebase フックがあると、Rebase は始まらず、画面に理由（フックの出力）が出る。
    /// フックには、載せ替え先と載せ替えるブランチがメッセージのファイルに 1 行ずつ渡る。
    func testFailingPreRebaseHookStopsRebaseAndShowsReason() throws {
        try git(["checkout", "-b", "feature/payment"])
        let paymentHead = try commitFile("struct Payment {}\n", to: "Payment.swift", message: "Add payment model")
        try git(["checkout", "main"])
        try commitFile("v2\n", to: "README.md", message: "Update readme on main")
        try git(["checkout", "feature/payment"])

        let received = siblingURL("hooks/received.txt")
        let message = siblingURL("hooks/message.txt")
        let script = try writeRebaseHookScript("block-rebase.sh", body: """
        printf '%s\\n' "$@" > '\(received.path)'
        cat "$2" > '\(message.path)'
        echo 'rebase blocked by payment policy' >&2
        exit 3
        """)
        try storeRebaseHook(script: script, abortsOnFailure: true)

        let app = launch(action: "rebase", extraEnvironment: ["TERRAPIN_UITEST_HOOKS_PATH": rebaseHookStore.path])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Rebase — sample-shop")
        typeText("main", into: window.textFields["rebase-upstream"])
        let load = window.buttons["rebase-load"]
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        waitUntilEnabled(load)
        load.click()
        XCTAssertTrue(anyElement("rebase-row-\(paymentHead)", in: window).waitForExistence(timeout: 30), "対象のコミットの行が出ない")

        let run = window.buttons["rebase-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        run.click()
        pressAlertButton(app, title: "Rebase", excluding: "rebase-run")

        waitUntil("止めた理由が出る") {
            self.combinedText(identifier: "rebase-error", in: window).contains("rebase blocked by payment policy")
        }
        XCTAssertTrue(combinedText(identifier: "rebase-error", in: window).contains("フックが失敗したため"), "止めた理由が出ない")
        XCTAssertEqual(try gitLine(["rev-parse", "HEAD"]), paymentHead, "Rebase されてはいけない")
        XCTAssertEqual(try currentBranch(), "feature/payment")
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent(".git/rebase-merge").path), "Rebase の途中になってはいけない")
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent(".git/rebase-apply").path), "Rebase の途中になってはいけない")
        XCTAssertTrue(window.exists, "画面は閉じないこと")

        let arguments = try String(contentsOf: received, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(arguments.count, 3, "自動で付く 3 つ（対象ファイルの一覧・メッセージ・作業フォルダ）: \(arguments)")
        XCTAssertEqual(arguments.last, repo.standardizedFileURL.resolvingSymlinksInPath().path, "最後は作業フォルダ")
        XCTAssertEqual(try String(contentsOf: message, encoding: .utf8), "main\nfeature/payment\n", "載せ替え先と載せ替えるブランチ")
    }
}
