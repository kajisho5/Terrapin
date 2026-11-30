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

    func testCountBecomesIntegerPlaceholder() {
        let files: [String] = ["a", "b", "c"]
        let text: LocalizedText = "\(count: files.count) 個をゴミ箱に入れますか？"
        XCTAssertEqual(text.key, "%lld 個をゴミ箱に入れますか？")
        XCTAssertEqual(text.arguments, ["3"])
        XCTAssertEqual(text.count, 3)
        XCTAssertNil(("「\(files[0])」" as LocalizedText).count)
        // パッケージのテスト（表が無い）では、今までどおりの日本語の文になる。
        XCTAssertEqual(Localization.string(text, table: "TerrapinIPC"), "3 個をゴミ箱に入れますか？")
        XCTAssertEqual(Localization.format("Move %lld items? (%1$lld)", ["3"]), "Move 3 items? (3)")
    }

    /// 数に区切り（1,023）を付けない（今までの文と同じ）。Mac では Foundation の書式で差し込み、区切りを外す。
    /// Linux では自前の差し込みで、はじめから区切りが付かない。どちらでも同じ文になる。
    func testCountIsShownWithoutGroupingSeparator() {
        let text: LocalizedText = "\(count: 1023456) バイト"
        XCTAssertEqual(Localization.string(text, table: "TerrapinIPC"), "1023456 バイト")
        XCTAssertEqual(Localization.string("\(count: 7) バイト" as LocalizedText, table: "TerrapinIPC"), "7 バイト")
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

    /// 語順の変わる言語の訳（番号つきの差し込み）。値が 3 つの文で、訳の中の順番が鍵と違っても、番号どおりに入る。
    func testNumberedPlaceholdersInOtherLanguagesKeepTheirValues() {
        let path = "Sources/Cart/CartView.swift"
        let line = "12"
        let total = "3"
        let text: LocalizedText = "\(path) の \(line) 行目 ほか、全部で \(total) 行に、競合の印（<<<<<<< や >>>>>>> など）が残っています。"
        let table = [
            text.key: "В файле %1$@ остались маркеры конфликта (например, <<<<<<< или >>>>>>>) в строке %2$@ и других (всего строк: %3$@).",
        ]
        XCTAssertEqual(
            Localization.string(text) { table[$0] },
            "В файле Sources/Cart/CartView.swift остались маркеры конфликта (например, <<<<<<< или >>>>>>>) в строке 12 и других (всего строк: 3)."
        )
        let rebase: LocalizedText = "\(total) 件のコミットを \("main") の上に載せ替えます。"
        XCTAssertEqual(Localization.string(rebase) { _ in "%2$@ 위로 Rebase합니다(커밋 %1$@개)." }, "main 위로 Rebase합니다(커밋 3개).")
    }

    func testMissingTranslationFallsBackToTheJapaneseText() {
        let count = 2
        let text: LocalizedText = "\(count) 件 (100%)"
        XCTAssertEqual(Localization.string(text) { $0 }, "2 件 (100%)")
    }

    /// 文脈つきの鍵（`鍵||文脈`）。表に無ければ文脈を含まない日本語の文になる。
    func testContextSeparatesKeysButKeepsJapaneseText() {
        let status = ("追加" as LocalizedText).with(context: "状態")
        XCTAssertEqual(status.lookupKey, "追加||状態")
        XCTAssertEqual(("追加" as LocalizedText).lookupKey, "追加")
        let table = ["追加": "Add", "追加||状態": "Added"]
        XCTAssertEqual(Localization.string(status) { table[$0] }, "Added")
        XCTAssertEqual(Localization.string("追加" as LocalizedText) { table[$0] }, "Add")
        XCTAssertEqual(Localization.string(status) { _ in nil }, "追加")
        XCTAssertEqual(Localization.string(status, table: "TerrapinIPC"), "追加")
    }

    func testMenuTextStaysJapaneseWithoutTables() {
        // パッケージのテストには表が無いので、今までどおりの日本語になる。
        XCTAssertEqual(MenuModel.upstreamText(ahead: 0, behind: 0), "最新")
    }
}
