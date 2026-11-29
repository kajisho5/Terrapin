import XCTest
@testable import TerrapinCore

/// コミットメッセージの入力補助（後始末・書式チェック・最近のメッセージ・課題番号）のテスト。名前と URL はすべて架空。
final class CommitMessageAssistTests: XCTestCase {
    // MARK: 後始末

    func testWhitespaceMatchesGitStripspace() {
        XCTAssertEqual(CommitMessageCleanup.whitespace("\n\n件名  \n\n\n本文\t\n\n"), "件名\n\n本文\n")
        XCTAssertEqual(CommitMessageCleanup.whitespace("   \n\n"), "")
        // コメント行は whitespace では残る（git の -F の既定と同じ）。
        XCTAssertEqual(CommitMessageCleanup.whitespace("件名\n# メモ\n"), "件名\n# メモ\n")
    }

    func testStripRemovesOnlyLinesStartingWithPrefix() {
        let text = "件名\n\n# 本文を書く\n本文\n  # 字下げした行は残る\n#\n"
        XCTAssertEqual(CommitMessageCleanup.strip(text, commentPrefix: "#"), "件名\n\n本文\n  # 字下げした行は残る\n")
        XCTAssertEqual(CommitMessageCleanup.strip("; メモ\n件名\n", commentPrefix: ";"), "件名\n")
        XCTAssertEqual(CommitMessageCleanup.strip("# だけ\n", commentPrefix: "#"), "")
    }

    func testCommentPrefixAuto() {
        XCTAssertEqual(CommitMessageCleanup.commentPrefix(configured: nil, message: "x"), "#")
        XCTAssertEqual(CommitMessageCleanup.commentPrefix(configured: ";", message: "x"), ";")
        XCTAssertEqual(CommitMessageCleanup.commentPrefix(configured: "//", message: "x"), "//")
        // auto は、行の先頭に使われていない最初の候補。
        XCTAssertEqual(CommitMessageCleanup.commentPrefix(configured: "auto", message: "件名\n"), "#")
        XCTAssertEqual(CommitMessageCleanup.commentPrefix(configured: "auto", message: "#1 を直す\n;x\n"), "@")
        XCTAssertNil(CommitMessageCleanup.commentPrefix(configured: "auto", message: "#\n;\n@\n!\n$\n%\n^\n&\n|\n:\n"))
    }

    func testSettingsDecideWhetherAppStrips() {
        XCTAssertTrue(CommitMessageCleanup.Settings().appStripsComments)
        XCTAssertTrue(CommitMessageCleanup.Settings(cleanup: "default").appStripsComments)
        for mode in ["strip", "whitespace", "verbatim", "scissors", "Strip"] {
            XCTAssertFalse(CommitMessageCleanup.Settings(cleanup: mode).appStripsComments, mode)
        }
        let entries = [
            GitConfigEntry(key: "core.commentchar", value: ";", scope: .global, origin: .commandLine),
            GitConfigEntry(key: "commit.cleanup", value: "verbatim", scope: .global, origin: .commandLine),
            GitConfigEntry(key: "core.commentstring", value: "//", scope: .local, origin: .commandLine),
        ]
        XCTAssertEqual(CommitMessageCleanup.Settings(entries: entries), CommitMessageCleanup.Settings(cleanup: "verbatim", comment: "//"))
    }

    func testRemovedCommentPrefix() {
        XCTAssertEqual(CommitMessageCleanup.Settings().removedCommentPrefix(message: "x", fromTemplate: true), "#")
        XCTAssertNil(CommitMessageCleanup.Settings().removedCommentPrefix(message: "x", fromTemplate: false))
        XCTAssertEqual(CommitMessageCleanup.Settings(cleanup: "strip", comment: ";").removedCommentPrefix(message: "x", fromTemplate: false), ";")
        XCTAssertNil(CommitMessageCleanup.Settings(cleanup: "verbatim").removedCommentPrefix(message: "x", fromTemplate: true))
        XCTAssertNil(CommitMessageCleanup.Settings(cleanup: "whitespace").removedCommentPrefix(message: "x", fromTemplate: true))
    }

    func testPrepareForFileCommit() throws {
        let text = "件名\n\n# 本文を書く\n"
        XCTAssertEqual(try CommitMessageCleanup.prepareForFileCommit(text, fromTemplate: true, settings: .init()), "件名\n")
        // ひな形でなければ、そのまま（今までどおり git に任せる）。
        XCTAssertEqual(try CommitMessageCleanup.prepareForFileCommit(text, fromTemplate: false, settings: .init()), text)
        // 利用者が後始末を指定していれば、git に任せる。
        XCTAssertEqual(try CommitMessageCleanup.prepareForFileCommit(text, fromTemplate: true, settings: .init(cleanup: "strip")), text)
        XCTAssertEqual(
            try CommitMessageCleanup.prepareForFileCommit("件名\n; メモ\n", fromTemplate: true, settings: .init(comment: ";")), "件名\n"
        )
        XCTAssertThrowsError(try CommitMessageCleanup.prepareForFileCommit(
            "#\n;\n@\n!\n$\n%\n^\n&\n|\n:\n", fromTemplate: true, settings: .init(comment: "auto")
        )) { XCTAssertEqual($0 as? CommitMessageCleanupError, .noCommentCharacter) }
    }

    // MARK: 書式チェック

    func testLintSubjectLength() {
        let limit = CommitMessageLint.defaultSubjectLimit
        XCTAssertEqual(CommitMessageLint.check(String(repeating: "a", count: limit)), [])
        XCTAssertEqual(
            CommitMessageLint.check(String(repeating: "あ", count: limit + 1)),
            [.subjectTooLong(line: 1, length: limit + 1, limit: limit)]
        )
        // 行末の空白は数えない。
        XCTAssertEqual(CommitMessageLint.check(String(repeating: "a", count: limit) + "   \n"), [])
        XCTAssertEqual(CommitMessageLint.check("abcdef", subjectLimit: 5), [.subjectTooLong(line: 1, length: 6, limit: 5)])
        XCTAssertEqual(CommitMessageLint.check(""), [])
        XCTAssertEqual(CommitMessageLint.check("\n  \n"), [])
    }

    func testLintBlankSecondLine() {
        XCTAssertEqual(CommitMessageLint.check("件名\n\n本文"), [])
        XCTAssertEqual(CommitMessageLint.check("件名\n本文"), [.missingBlankLine(line: 2)])
        XCTAssertEqual(CommitMessageLint.check("件名\n   \n本文"), [])
        XCTAssertEqual(CommitMessageLint.check("件名\n"), [])
        // 先頭の空行は飛ばす（git の後始末で消える）。行番号は入力欄のまま。
        XCTAssertEqual(CommitMessageLint.check("\n\n件名\n本文"), [.missingBlankLine(line: 4)])
        XCTAssertEqual(CommitMessageLint.check("件名\r\n本文\r\n"), [.missingBlankLine(line: 2)])
    }

    func testLintSkipsCommentLinesOnlyWhenTheyWillBeRemoved() {
        let text = "# ひな形の説明\n件名\n# 説明\n\n本文"
        XCTAssertEqual(CommitMessageLint.check(text, commentPrefix: "#"), [])
        XCTAssertEqual(CommitMessageLint.check(text), [.missingBlankLine(line: 2)])
        XCTAssertEqual(
            CommitMessageLint.check("件名\n# 説明\n本文", commentPrefix: "#"), [.missingBlankLine(line: 3)]
        )
    }

    func testLintMessages() {
        XCTAssertEqual(CommitMessageLint.Finding.subjectTooLong(line: 1, length: 80, limit: 72).message,
                       "1 行目（件名）が 80 文字です。72 文字までが目安です。")
        XCTAssertEqual(CommitMessageLint.Finding.missingBlankLine(line: 2).message, "2 行目は空行にすると、件名と本文が分かれます。")
    }

    func testPosition() {
        XCTAssertTrue(CommitMessageLint.position(in: "", utf16Offset: 0) == (1, 1))
        XCTAssertTrue(CommitMessageLint.position(in: "abc", utf16Offset: 2) == (1, 3))
        XCTAssertTrue(CommitMessageLint.position(in: "ab\ncd", utf16Offset: 3) == (2, 1))
        XCTAssertTrue(CommitMessageLint.position(in: "ab\ncd", utf16Offset: 5) == (2, 3))
        // 絵文字（UTF-16 で 2 つ）は 1 桁。途中を指したらその文字の前。
        XCTAssertTrue(CommitMessageLint.position(in: "😀x", utf16Offset: 2) == (1, 2))
        XCTAssertTrue(CommitMessageLint.position(in: "😀x", utf16Offset: 1) == (1, 1))
        XCTAssertTrue(CommitMessageLint.position(in: "a\r\nb", utf16Offset: 3) == (2, 1))
        // 範囲外は末尾。
        XCTAssertTrue(CommitMessageLint.position(in: "ab", utf16Offset: 99) == (1, 3))
    }

    // MARK: 最近のメッセージ

    private func log(_ records: [(String, String)]) -> Data {
        var data = Data()
        for (index, record) in records.enumerated() {
            if index > 0 { data.append(0) }
            data.append(Data("\(record.0)\u{1F}\(record.1)\n".utf8))
        }
        return data
    }

    func testHistoryPutsOwnCommitsFirstAndRemovesDuplicates() throws {
        let output = log([
            ("other@example.com", "他の人の最新\n"),
            ("Me@Example.com", "自分の最新\n\n本文\n"),
            ("other@example.com", "自分の最新\n\n本文\n"),
            ("me@example.com", "自分の古い\n"),
            ("other@example.com", "他の人の古い\n"),
            ("me@example.com", "\n"),
        ])
        XCTAssertEqual(
            try CommitMessageHistory.parse(output, ownEmail: "me@example.com"),
            ["自分の最新\n\n本文", "自分の古い", "他の人の最新", "他の人の古い"]
        )
        // 自分が分からなければ新しい順のまま。
        XCTAssertEqual(
            try CommitMessageHistory.parse(output, ownEmail: nil),
            ["他の人の最新", "自分の最新\n\n本文", "自分の古い", "他の人の古い"]
        )
        XCTAssertEqual(try CommitMessageHistory.parse(Data(), ownEmail: nil), [])
        XCTAssertThrowsError(try CommitMessageHistory.parse(Data("区切りなし".utf8), ownEmail: nil))
    }

    func testOwnEmailOrder() {
        XCTAssertEqual(CommitMessageHistory.ownEmail(environment: ["GIT_AUTHOR_EMAIL": "env@example.com", "EMAIL": "e@example.com"],
                                                     authorEmail: "a@example.com", userEmail: "u@example.com"), "env@example.com")
        XCTAssertEqual(CommitMessageHistory.ownEmail(environment: ["EMAIL": "e@example.com"], authorEmail: "a@example.com", userEmail: "u@example.com"),
                       "a@example.com")
        XCTAssertEqual(CommitMessageHistory.ownEmail(environment: [:], authorEmail: nil, userEmail: "u@example.com"), "u@example.com")
        XCTAssertEqual(CommitMessageHistory.ownEmail(environment: ["EMAIL": "e@example.com"], authorEmail: "", userEmail: nil), "e@example.com")
        XCTAssertNil(CommitMessageHistory.ownEmail(environment: [:], authorEmail: nil, userEmail: nil))
    }

    func testHistoryArguments() {
        XCTAssertEqual(CommitMessageHistory.logArguments(limit: 25), ["log", "-z", "-n", "25", "--format=%ae%x1f%B"])
    }

    // MARK: 課題番号

    func testMessageForCommitAppendsOnce() throws {
        let config = BugtraqConfig(message: "Issue: %BUGID%")
        XCTAssertTrue(config.acceptsIssueInput)
        XCTAssertEqual(try config.messageForCommit(issue: "", message: "件名\n"), "件名\n")
        XCTAssertEqual(try config.messageForCommit(issue: "  ", message: "件名"), "件名")
        XCTAssertEqual(try config.messageForCommit(issue: "12", message: "件名\n"), "件名\nIssue: 12")
        // Amend で直前のメッセージに同じ行が既にあるときは足さない。
        XCTAssertEqual(try config.messageForCommit(issue: " 12 ", message: "件名\nIssue: 12\n"), "件名\nIssue: 12\n")
        XCTAssertEqual(try config.messageForCommit(issue: "13", message: "件名\nIssue: 12"), "件名\nIssue: 12\nIssue: 13")
        XCTAssertThrowsError(try config.messageForCommit(issue: "abc", message: "件名")) {
            XCTAssertEqual($0 as? GitConfigError, .invalidIssueNumber("abc"))
        }

        let prepend = BugtraqConfig(message: "[%BUGID%]", number: false, append: false)
        XCTAssertEqual(try prepend.messageForCommit(issue: "SHOP-7", message: "件名"), "[SHOP-7]\n件名")
        XCTAssertEqual(try prepend.messageForCommit(issue: "SHOP-7", message: "[SHOP-7]\n件名"), "[SHOP-7]\n件名")

        XCTAssertFalse(BugtraqConfig(logRegex: #"#(\d+)"#).acceptsIssueInput)
        XCTAssertFalse(BugtraqConfig(message: "no placeholder").acceptsIssueInput)
        XCTAssertFalse(BugtraqConfig().acceptsIssueInput)
    }

    func testShouldWarnMissingIssue() throws {
        let config = BugtraqConfig(message: "Issue: %BUGID%", logRegex: #"#(\d+)"#, warnIfNoIssue: true)
        XCTAssertTrue(try config.shouldWarnMissingIssue(issue: "", message: "件名"))
        XCTAssertFalse(try config.shouldWarnMissingIssue(issue: "3", message: "件名"))
        // メッセージの中に番号があれば警告しない。
        XCTAssertFalse(try config.shouldWarnMissingIssue(issue: "", message: "#3 を直す"))
        XCTAssertFalse(try config.shouldWarnMissingIssue(issue: "", message: "件名\nIssue: 4"))
        XCTAssertFalse(try BugtraqConfig(message: "Issue: %BUGID%").shouldWarnMissingIssue(issue: "", message: "件名"))
        XCTAssertThrowsError(try BugtraqConfig(logRegex: "[bad(", warnIfNoIssue: true).shouldWarnMissingIssue(issue: "", message: "x"))
    }

    func testIssuesFromInput() throws {
        let config = BugtraqConfig(url: "https://tracker.example.com/issues/%BUGID%", message: "Issue: %BUGID%")
        let found = try config.issuesFromInput("12, 34,,")
        XCTAssertEqual(found.map(\.id), ["12", "34"])
        XCTAssertEqual(found.map { $0.url?.absoluteString }, [
            "https://tracker.example.com/issues/12", "https://tracker.example.com/issues/34",
        ])
        XCTAssertEqual(found.map(\.range), [0..<2, 3..<6])
        XCTAssertEqual(try BugtraqConfig(message: "Issue: %BUGID%").issuesFromInput("5").first?.url, nil)
        XCTAssertThrowsError(try BugtraqConfig(url: "file:///tmp/%BUGID%").issuesFromInput("5"))
        XCTAssertEqual(try config.issuesFromInput(""), [])
    }
}
