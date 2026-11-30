import XCTest

/// 単体の差分画面（ショートカットメニューの「Diff」）の、空白の扱いの切り替えを実際に操作して確かめるテスト。名前はすべて架空。
final class DiffOptionsUITests: TerrapinUITestCase {
    /// `--ui-test --action <名前> --target <リポジトリ> --selected <パス>...` で起動する。
    private func launch(action: String, selected: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["--ui-test", "--action", action, "--target", repo.path]
        for path in selected { arguments += ["--selected", repo.appendingPathComponent(path).path] }
        app.launchArguments = arguments + launchLanguage
        app.launchEnvironment = gitEnvironment
        app.launch()
        return app
    }

    /// 空白の扱いの切り替え（メニュー型の Picker）で項目を選ぶ。
    private func chooseWhitespace(_ title: String, in window: XCUIElement, app: XCUIApplication) {
        var picker = window.popUpButtons["diff-whitespace-picker"].firstMatch
        if !picker.waitForExistence(timeout: 10) {
            picker = anyElement("diff-whitespace-picker", in: window)
        }
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "空白の扱いの切り替えが見つからない")
        picker.click()
        let item = app.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "空白の扱いのメニューに「\(title)」が出ない")
        item.click()
    }

    /// 空白だけを変えたファイルと中身を変えたファイルを開き、「空白の違いを無視（-w）」にすると、
    /// 空白だけのファイルは「表示する変更はありません（空白の違いは無視しています）。」になり、中身を変えたファイルの差分は残る。
    ///
    /// 作業ツリーの差分では、差分が空になったファイルも一覧には残す作り（`DiffWindowModel.load`）なので、
    /// 一覧から消えることではなく、選んだときの文言で確かめる。
    func testIgnoreAllWhitespaceHidesWhitespaceOnlyChanges() throws {
        try write("let total = price + tax\n", to: "Spacing.swift")
        try write("struct PaymentView {}\n", to: "PaymentView.swift")
        try git(["add", "-A"])
        try git(["commit", "-m", "Add payment files"])
        // Spacing.swift は空白の量と行末の空白だけ、PaymentView.swift は中身を変える。
        try write("let  total =   price + tax  \n", to: "Spacing.swift")
        try write("struct PaymentView { let amount: Int }\n", to: "PaymentView.swift")
        XCTAssertEqual(try statusLines(), [" M PaymentView.swift", " M Spacing.swift"], "事前準備")
        XCTAssertEqual(try git(["diff", "-w", "--", "Spacing.swift"]), "", "事前準備: -w では Spacing.swift の差分は空")
        XCTAssertNotEqual(try git(["diff", "-w", "--", "PaymentView.swift"]), "", "事前準備: -w でも PaymentView.swift の差分は残る")

        let app = launch(action: "diff", selected: ["Spacing.swift", "PaymentView.swift"])
        defer { app.terminate() }
        let window = waitForWindow(app, title: "Diff — sample-shop")

        // 2 ファイルなので左に一覧が出る。最初は 1 つ目（Spacing.swift）が選ばれ、空白の違いも差分として出る。
        let spacingRow = window.staticTexts["diff-file-Spacing.swift"]
        let paymentRow = window.staticTexts["diff-file-PaymentView.swift"]
        XCTAssertTrue(spacingRow.waitForExistence(timeout: 30), "Spacing.swift が一覧に出ない")
        XCTAssertTrue(paymentRow.waitForExistence(timeout: 10), "PaymentView.swift が一覧に出ない")
        spacingRow.click()
        XCTAssertTrue(anyElement("diff-content", in: window).waitForExistence(timeout: 15), "空白も比べるときは差分が出るはず")
        XCTAssertFalse(anyElement("diff-placeholder", in: window).exists, "空白も比べるときに「変更なし」になってはいけない")

        chooseWhitespace("空白の違いを無視（-w）", in: window, app: app)

        // 読み直したあとも Spacing.swift を選んだまま。差分は無く、空白を無視している旨が出る。
        waitForText(identifier: "diff-placeholder", containing: "表示する変更はありません（空白の違いは無視しています）。", in: window)
        XCTAssertFalse(anyElement("diff-content", in: window).exists, "空白だけの変更が差分として残っている")

        // 中身を変えたファイルは、空白を無視しても差分が出る。
        paymentRow.click()
        XCTAssertTrue(anyElement("diff-content", in: window).waitForExistence(timeout: 15), "中身の変更まで消えてはいけない")
        waitUntilGone(anyElement("diff-placeholder", in: window))

        // 表示を切り替えただけなので、git の状態もファイルも変わらない。
        XCTAssertEqual(try statusLines(), [" M PaymentView.swift", " M Spacing.swift"])
        XCTAssertEqual(try read("Spacing.swift"), "let  total =   price + tax  \n")
    }
}
