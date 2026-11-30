import XCTest
@testable import TerrapinIPC

/// 訳を引く仕組み（LocalizedText と Localization）の試験。鍵の作り方は Scripts/check-localization.py と同じであること。
final class LocalizationTests: XCTestCase {
    func testLiteralKeyEscapesPercent() {
        let text: LocalizedText = "進み具合 100%"
        XCTAssertEqual(text.key, "進み具合 100%%")
        XCTAssertEqual(text.arguments, [])
    }

    func testInterpolationBecomesPlaceholder() {
        let name = "feature/payment"
        let count = 3
        let text: LocalizedText = "「\(name)」に \(count) 件（50%）"
        XCTAssertEqual(text.key, "「%@」に %@ 件（50%%）")
        XCTAssertEqual(text.arguments, ["feature/payment", "3"])
    }

    func testArgumentsMatchPlainInterpolation() {
        let value: Int? = nil
        let path = "/tmp/sample-shop"
        let text: LocalizedText = "\(value as Any) \(path)"
        XCTAssertEqual(text.arguments, ["\(value as Any)", path])
    }

    func testFormatPlaceholdersInOrderAndByNumber() {
        XCTAssertEqual(Localization.format("%@ of %@", ["2", "5"]), "2 of 5")
        XCTAssertEqual(Localization.format("%2$@ of %1$@", ["5", "2"]), "2 of 5")
        XCTAssertEqual(Localization.format("100%% done", []), "100% done")
        XCTAssertEqual(Localization.format("%d stays", []), "%d stays")
        XCTAssertEqual(Localization.format("end %", []), "end %")
    }

    func testLookUpUsesTranslationAndArguments() {
        let remote = "origin"
        let branch = "feature/payment"
        let text: LocalizedText = "リモート「\(remote)」のブランチ「\(branch)」を削除しますか？"
        let table = ["リモート「%@」のブランチ「%@」を削除しますか？": "Delete the branch “%2$@” on the remote “%1$@”?"]
        let english = Localization.string(text) { table[$0] ?? $0 }
        XCTAssertEqual(english, "Delete the branch “feature/payment” on the remote “origin”?")
    }

    func testMissingTranslationFallsBackToTheJapaneseText() {
        let count = 2
        let text: LocalizedText = "\(count) 件 (100%)"
        XCTAssertEqual(Localization.string(text) { $0 }, "2 件 (100%)")
    }

    func testMenuTextStaysJapaneseWithoutTables() {
        // パッケージのテストには表が無いので、今までどおりの日本語になる。
        XCTAssertEqual(MenuModel.upstreamText(ahead: 0, behind: 0), "最新")
    }
}
