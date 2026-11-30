import XCTest

// MARK: - 英語と日本語のほかの言語の画面（ライトだけ、代表の 5 画面）

/// 画面一覧で撮る言語 1 つ。
struct GalleryLanguage {
    /// 言語 ID（Apple の形。String Catalog の言語と同じ）。
    let identifier: String
    /// 画像の id の頭（英小文字・数字・ハイフン。`GalleryShot.id` の決まりに合わせる）。
    let slug: String
    /// 一覧のページの見出しに使う名前。
    let name: String
    /// 起動引数の地域（`-AppleLocale`）。
    let locale: String
    /// 設定の窓の題（`tr("Terrapin 設定")` のその言語の訳。窓は題で探す）。
    let settingsTitle: String
    /// 一覧のページでの並びの始まり（言語ごとに 100 ずつ）。
    let order: Int

    var launchArguments: [String] { ["-AppleLanguages", "(\(identifier))", "-AppleLocale", locale] }

    // 設定の窓の題は、表（Localizable.xcstrings の「Terrapin 設定」）の各言語の値と同じ。
    static let german = GalleryLanguage(
        identifier: "de", slug: "de", name: "ドイツ語", locale: "de_DE", settingsTitle: "Terrapin-Einstellungen", order: 6000
    )
    static let french = GalleryLanguage(
        identifier: "fr", slug: "fr", name: "フランス語", locale: "fr_FR", settingsTitle: "Réglages de Terrapin", order: 6100
    )
    static let spanish = GalleryLanguage(
        identifier: "es", slug: "es", name: "スペイン語", locale: "es_ES", settingsTitle: "Ajustes de Terrapin", order: 6200
    )
    static let simplifiedChinese = GalleryLanguage(
        identifier: "zh-Hans", slug: "zh-hans", name: "中国語（簡体）", locale: "zh_CN", settingsTitle: "Terrapin 设置", order: 6300
    )
    static let korean = GalleryLanguage(
        identifier: "ko", slug: "ko", name: "韓国語", locale: "ko_KR", settingsTitle: "Terrapin 설정", order: 6400
    )
    static let brazilianPortuguese = GalleryLanguage(
        identifier: "pt-BR", slug: "pt-br", name: "ポルトガル語（ブラジル）", locale: "pt_BR", settingsTitle: "Ajustes do Terrapin",
        order: 6500
    )
    static let italian = GalleryLanguage(
        identifier: "it", slug: "it", name: "イタリア語", locale: "it_IT", settingsTitle: "Impostazioni di Terrapin", order: 6600
    )
    static let traditionalChinese = GalleryLanguage(
        identifier: "zh-Hant", slug: "zh-hant", name: "中国語（繁体）", locale: "zh_TW", settingsTitle: "Terrapin 設定", order: 6700
    )
    static let russian = GalleryLanguage(
        identifier: "ru", slug: "ru", name: "ロシア語", locale: "ru_RU", settingsTitle: "Настройки Terrapin", order: 6800
    )
}

/// 英語と日本語のほかの言語で、代表の画面（Commit・履歴・Push・状態の一覧・設定の「一般」）を撮る（Issue #27 の次の段階）。
/// `ScreenshotGalleryEnglishUITests` と同じ手順を言語ごとに繰り返す。撮る数を抑えるため、ライトだけ、1 言語 5 枚。
/// はみ出し・重なりの指摘は日本語・英語の組と同じ仕組み（`galleryCapture`）で、言語ごとに残る。
/// 1 つのテストが 1 つの言語（起動 5 回）。時間が足りなくなったら、CI で `-only-testing:…/testGerman` のように言語ごとに分けて動かせる。
/// 窓の題: Commit・Log・Push・Check for Modifications はどの言語でも英語の題（操作名）。設定の窓だけ訳した題になる。
final class ScreenshotGalleryLanguagesUITests: GalleryUITestCase {
    private var language = GalleryLanguage.german

    override var launchLanguage: [String] { language.launchArguments }
    override var galleryAppearances: [GalleryAppearance] { [.light] }

    func testGerman() throws { try captureRepresentativeScreens(in: .german) }
    func testFrench() throws { try captureRepresentativeScreens(in: .french) }
    func testSpanish() throws { try captureRepresentativeScreens(in: .spanish) }
    func testSimplifiedChinese() throws { try captureRepresentativeScreens(in: .simplifiedChinese) }
    func testKorean() throws { try captureRepresentativeScreens(in: .korean) }
    func testBrazilianPortuguese() throws { try captureRepresentativeScreens(in: .brazilianPortuguese) }
    func testItalian() throws { try captureRepresentativeScreens(in: .italian) }
    func testTraditionalChinese() throws { try captureRepresentativeScreens(in: .traditionalChinese) }
    func testRussian() throws { try captureRepresentativeScreens(in: .russian) }

    /// 1 つの言語の 5 画面を撮る。履歴と Push は作業ツリーの変更の無い状態、Commit と状態の一覧は変更のある状態で撮る
    /// （`ScreenshotGalleryEnglishUITests` と同じ）。
    private func captureRepresentativeScreens(in language: GalleryLanguage) throws {
        self.language = language
        let history = try prepareGalleryHistory()
        func shot(_ screen: String, _ title: String, _ offset: Int) -> GalleryShot {
            GalleryShot(
                id: "\(language.slug)-\(screen)", title: "\(language.name): \(title)", order: language.order + offset,
                language: language.identifier
            )
        }

        galleryRun(launch: { galleryLaunch(action: "log", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Log — sample-shop")
            let mergeRow = anyElement("log-row-\(history.merge)", in: window)
            if galleryWait(mergeRow, "マージコミットの行") { mergeRow.click() }
            galleryWait(anyElement("log-detail-message", in: window), timeout: 15, "コミットの詳細")
            galleryCapture(shot("log", "履歴（コミットの詳細）", 10), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "push", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Push — sample-shop")
            galleryWait(anyElement("operation-plan-outgoing", in: window), "送るコミット")
            galleryCapture(shot("push", "Push", 20), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "settings", environment: $0) }) { app in
            let window = waitForWindow(app, title: language.settingsTitle)
            // 「一般」は最初のタブ。題は言語で変わるので、位置で選ぶ。
            let general = window.tabs.element(boundBy: 0)
            if galleryWait(general, "設定の最初のタブ") { general.click() }
            galleryWait(anyElement("settings-appearance", in: window), timeout: 15, "設定の「一般」タブ")
            galleryCapture(shot("settings-general", "設定（一般）", 40), of: window, app: app)
        }

        try makeGalleryWorkingChanges()
        galleryRun(launch: { galleryLaunch(action: "commit", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Commit — sample-shop")
            let row = anyElement("commit-path-Sources/Cart/CartView.swift", in: window)
            if galleryWait(row, "Commit の行") { row.click() }
            galleryWait(anyElement("diff-content", in: window), timeout: 15, "Commit の差分")
            galleryCapture(shot("commit", "Commit", 0), of: window, app: app)
        }
        galleryRun(launch: { galleryLaunch(action: "status", environment: $0) }) { app in
            let window = waitForWindow(app, title: "Check for Modifications — sample-shop")
            galleryWait(window.staticTexts["status-path-README.md"], "状態の一覧の行")
            galleryCapture(shot("status", "状態の一覧", 30), of: window, app: app)
        }
    }
}
