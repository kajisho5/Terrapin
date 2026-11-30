import AppKit
import XCTest

// MARK: - 画面の見た目を撮るテスト（ScreenshotGalleryUITests）の土台

/// 撮る明るさ。アプリへは環境変数 `TERRAPIN_UITEST_APPEARANCE` と通知で伝える（`App/Sources/UI/AppAppearance.swift`）。
enum GalleryAppearance: String, CaseIterable {
    case light
    case dark
}

/// 撮る 1 枚（ライトとダークの 2 つを撮る）。
struct GalleryShot {
    /// ファイル名に使う名前（英小文字・数字・ハイフン 1 つずつ）。
    let id: String
    /// 一覧のページの見出し。
    let title: String
    /// 一覧のページでの並び順（小さい順）。
    let order: Int
    /// 画面の言語（言語 ID。一覧のページで言語ごとに並べる）。nil なら id から決める（`en-` で始まれば英語、ほかは日本語）。
    var language: String? = nil
}

/// はみ出し・重なりの指摘 1 件。
struct GalleryFinding: Codable {
    /// 「不具合」（窓の外に完全に出ている・ボタンが重なっている）か「要確認」。
    let severity: String
    let element: String
    let reason: String
}

/// 画面の見た目を撮るテストの土台。
///
/// - 1 つのテストで 1 回起動し、`galleryCapture` を呼ぶたびに、ライトで撮り、通知でダークに切り替えて撮り、ライトへ戻す。
///   切り替わったかは撮った画像の明るさで確かめる。切り替わらなかった明るさは、その明るさで起動し直して撮り直す
///   （そのため、`galleryRun` に渡す手順は、リポジトリを変えない操作だけにして、何度でもやり直せるようにする）。
/// - 画像は `XCTAttachment`（結果バンドルに残る）と、実行役のコンテナの中のフォルダ（`galleryOutputDirectory`）の両方に保存する。
///   CI は結果バンドルから `xcresulttool export attachments` で取り出す（`Scripts/ui-test.sh`）。
/// - はみ出し・重なりは、識別子の付いた部品の位置（`frame`）を見て、指摘として画像と一緒に保存する。
class GalleryUITestCase: TerrapinUITestCase {
    /// 確実に不具合と言えるもの（窓の外に完全に出ている・ボタンが重なっている）をテストの失敗にするか。
    /// 初回は結果を集めるため false（判定が実機で妥当か確かめてから true にする）。
    static let failsOnDefiniteProblems = false

    /// 撮った画像と指摘を置く場所。実行役はサンドボックスの中で動くので、ホームは実行役のコンテナを指す
    /// （`~/Library/Containers/<実行役>/Data/Library/Caches/terrapin-gallery`）。
    static var galleryOutputDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("terrapin-gallery", isDirectory: true)
    }

    /// 今の起動で、明るさをどう扱うか。
    private enum Pass {
        /// ライトで起動し、撮るたびにダークへ切り替える。
        case live
        /// 決まった明るさで起動し直した（切り替わらなかった分の撮り直し）。
        case fixed(GalleryAppearance)
    }

    private var pass: Pass = .live
    /// 通知での切り替えが効かなかったので、この起動では切り替えを試さない。
    private var liveSwitchFailed = false
    /// 撮り直しが要る（id → 明るさ）。
    private var pending: [String: Set<GalleryAppearance>] = [:]
    /// この起動ではもう撮った id（同じ id を 2 度撮らない）。
    private var capturedInThisPass: Set<String> = []
    /// 今のアプリの明るさ（live のとき、戻せなかった場合はダークのまま）。
    private var currentAppearance: GalleryAppearance = .light
    /// はみ出し・重なりを確かめ終えた id。位置は明るさで変わらないので、最初に撮った 1 枚でだけ確かめる。
    private var layoutChecked: Set<String> = []
    /// 撮る明るさ。英語の画面の組（ScreenshotGalleryEnglishUITests）はライトだけにする（Issue #27）。
    /// 英語の README とサイトに載せる組（ScreenshotGalleryEnglishReadmeUITests）は、既定のまま両方を撮る。
    var galleryAppearances: [GalleryAppearance] { GalleryAppearance.allCases }

    // MARK: - 起動と撮影の流れ

    /// 起動して `steps` を行う。切り替わらなかった明るさがあれば、その明るさで起動し直して `steps` をもう一度行う。
    /// - Parameters:
    ///   - launch: アプリを起動する（引数は起動時の明るさを入れる環境変数）。
    ///   - steps: 画面を開いて `galleryCapture` を呼ぶ手順。リポジトリを変える操作はしない。
    func galleryRun(
        launch: ([String: String]) -> XCUIApplication,
        _ steps: (XCUIApplication) throws -> Void
    ) rethrows {
        pass = .live
        liveSwitchFailed = false
        currentAppearance = .light
        capturedInThisPass = []
        pending = [:]
        layoutChecked = []
        let app = launch(["TERRAPIN_UITEST_APPEARANCE": GalleryAppearance.light.rawValue])
        try steps(app)
        app.terminate()

        for appearance in GalleryAppearance.allCases where pending.values.contains(where: { $0.contains(appearance) }) {
            pass = .fixed(appearance)
            currentAppearance = appearance
            capturedInThisPass = []
            let again = launch(["TERRAPIN_UITEST_APPEARANCE": appearance.rawValue])
            try steps(again)
            again.terminate()
        }
        let missing = pending.filter { !$0.value.isEmpty }.map { "\($0.key)（\($0.value.map(\.rawValue).sorted().joined(separator: "・"))）" }
        if !missing.isEmpty {
            XCTFail("撮れなかった画面がある: \(missing.sorted().joined(separator: "、"))")
        }
    }

    /// `element`（窓、または窓とシート）を撮る。live のときはライトとダークの両方、撮り直しのときはその明るさだけ。
    /// - Parameters:
    ///   - element: 撮る範囲（窓）。
    ///   - layoutRoots: はみ出し・重なりを確かめる範囲。省略すると `element`。シートを含めるときに足す。
    func galleryCapture(_ shot: GalleryShot, of element: XCUIElement, app: XCUIApplication, layoutRoots: [XCUIElement] = []) {
        guard !capturedInThisPass.contains(shot.id) else { return }
        capturedInThisPass.insert(shot.id)
        if case .fixed(let appearance) = pass, pending[shot.id]?.contains(appearance) != true { return }
        XCTAssertTrue(element.waitForExistence(timeout: 15), "撮る範囲が見つからない: \(shot.title)")
        // 読み込み直後の描き替えが落ち着くのを待つ。
        Thread.sleep(forTimeInterval: 0.8)
        let roots = layoutRoots.isEmpty ? [element] : layoutRoots

        switch pass {
        case .fixed(let appearance):
            save(shot, appearance: appearance, screenshot: element.screenshot(), roots: roots)
            pending[shot.id]?.remove(appearance)
        case .live:
            captureLive(shot, of: element, app: app, roots: roots)
        }
    }

    private func captureLive(_ shot: GalleryShot, of element: XCUIElement, app: XCUIApplication, roots: [XCUIElement]) {
        if liveSwitchFailed {
            // 切り替えが効かない起動。今の明るさだけ撮り、もう一方は撮り直しに回す。
            save(shot, appearance: currentAppearance, screenshot: element.screenshot(), roots: roots)
            let other: GalleryAppearance = currentAppearance == .light ? .dark : .light
            if galleryAppearances.contains(other) { pending[shot.id, default: []].insert(other) }
            return
        }
        let light = element.screenshot()
        let lightLevel = Self.averageLuminance(light)
        save(shot, appearance: .light, screenshot: light, roots: roots)
        guard galleryAppearances.contains(.dark) else { return }

        postAppearance(.dark)
        guard waitForLuminance(of: element, { $0 < lightLevel - 0.15 }) != nil else {
            // 通知が届かない（実行役のサンドボックス・モーダルの対話など）。ダークは起動し直して撮る。
            liveSwitchFailed = true
            pending[shot.id, default: []].insert(.dark)
            postAppearance(.light)
            return
        }
        Thread.sleep(forTimeInterval: 0.3)
        let settledDark = element.screenshot()
        save(shot, appearance: .dark, screenshot: settledDark, roots: roots)
        let darkLevel = Self.averageLuminance(settledDark)

        postAppearance(.light)
        if waitForLuminance(of: element, { $0 > darkLevel + 0.15 }) == nil {
            // ライトに戻らなかった。この起動の残りはダークのまま撮り、ライトは撮り直す。
            liveSwitchFailed = true
            currentAppearance = .dark
        }
    }

    /// テストの実行役から、アプリへ明るさの切り替えを伝える（中身は空。サンドボックスの中からは中身付きの通知を送れない）。
    private func postAppearance(_ appearance: GalleryAppearance) {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.seventh-well.terrapin.uitest.appearance." + appearance.rawValue),
            object: nil, userInfo: nil, deliverImmediately: true
        )
    }

    /// 撮った画像の明るさが `condition` を満たすまで撮り直す（最大 4 秒）。満たした画像、だめなら nil。
    private func waitForLuminance(of element: XCUIElement, _ condition: (Double) -> Bool) -> XCUIScreenshot? {
        let deadline = Date().addingTimeInterval(4)
        repeat {
            Thread.sleep(forTimeInterval: 0.25)
            let screenshot = element.screenshot()
            if condition(Self.averageLuminance(screenshot)) { return screenshot }
        } while Date() < deadline
        return nil
    }

    /// 画像の平均の明るさ（0〜1）。32×32 に縮めて求める。読めなければ -1。
    static func averageLuminance(_ screenshot: XCUIScreenshot) -> Double {
        guard let image = screenshot.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return -1 }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return -1 }
        var total = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            total += 0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1]) + 0.0722 * Double(pixels[index + 2])
        }
        return total / Double(side * side) / 255
    }

    // MARK: - 保存

    private func save(_ shot: GalleryShot, appearance: GalleryAppearance, screenshot: XCUIScreenshot, roots: [XCUIElement]) {
        let name = "\(shot.id)--\(appearance.rawValue)"
        if let dialog = gallerySystemDialogText() {
            // システムの対話（ローカルネットワークの許可など）が重なった画像は一覧に載せず、テストを失敗にする。
            print("gallery: system dialog over \(name) in \(self.name): \(dialog)")
            XCTFail("「\(shot.title)」（\(appearance.rawValue)）を撮るときにシステムの対話が出ていた: \(dialog)")
            return
        }
        var findings: [GalleryFinding] = []
        if layoutChecked.insert(shot.id).inserted {
            findings = roots.flatMap { galleryLayoutFindings(in: $0) }
        }

        let image = XCTAttachment(screenshot: screenshot)
        image.name = "gallery--\(name)"
        image.lifetime = .keepAlways
        add(image)

        let meta: [String: Any] = [
            "id": shot.id, "title": shot.title, "order": shot.order, "appearance": appearance.rawValue,
            "image": "\(name).png", "appearances": galleryAppearances.map(\.rawValue),
            "language": shot.language ?? (shot.id.hasPrefix("en-") ? "en" : "ja"),
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let metaData = (try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        let findingsData = (try? encoder.encode(findings)) ?? Data("[]".utf8)
        for (kind, data) in [("meta", metaData), ("findings", findingsData)] {
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
            attachment.name = "gallery-\(kind)--\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let folder = Self.galleryOutputDirectory
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try screenshot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
            try metaData.write(to: folder.appendingPathComponent("gallery-meta--\(name).json"))
            try findingsData.write(to: folder.appendingPathComponent("gallery-findings--\(name).json"))
        } catch {
            // 結果バンドルの添付には残っているので、テストは失敗にしない（CI は添付から取り出す）。
            print("gallery: could not write \(name) into \(folder.path): \(error)")
        }

        let definite = findings.filter { $0.severity == "不具合" }
        if Self.failsOnDefiniteProblems, !definite.isEmpty {
            XCTFail("「\(shot.title)」の見た目の不具合: " + definite.map { "\($0.element): \($0.reason)" }.joined(separator: " / "))
        }
    }

    /// macOS がほかのアプリの上に出す対話（ローカルネットワークの許可など。`com.apple.UserNotificationCenter` が出す）
    /// が出ていれば、その文言。無ければ nil。撮った画像にこれが重なると、一覧が役に立たなくなる。
    func gallerySystemDialogText() -> String? {
        let center = XCUIApplication(bundleIdentifier: "com.apple.UserNotificationCenter")
        guard center.state != .notRunning else { return nil }
        let dialog = center.dialogs.firstMatch
        guard dialog.exists else { return nil }
        let texts = dialog.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
        return texts.isEmpty ? "（文言を読めない対話）" : texts.joined(separator: " / ")
    }

    // MARK: - はみ出し・重なりの確認

    /// 識別子の付いた部品について、(a) 窓の枠の外に出ていないか、(b) 幅か高さが 0 でないか、
    /// (c) ボタン同士が重なっていないかを確かめる。部品の木は `snapshot()` で一度に取る（部品ごとに問い合わせると時間切れになる）。
    /// 一覧（スクロールする範囲）の中の部品は、見えていない行が窓の外の位置で返ることがあるので、枠の外の確認から除く。
    func galleryLayoutFindings(in root: XCUIElement) -> [GalleryFinding] {
        let snapshot: XCUIElementSnapshot
        do {
            snapshot = try root.snapshot()
        } catch {
            return [GalleryFinding(severity: "要確認", element: "（画面全体）", reason: "部品の位置を読めなかった: \(error.localizedDescription)")]
        }
        let bounds = snapshot.frame
        struct Item {
            let identifier: String
            let type: XCUIElement.ElementType
            let frame: CGRect
            let scrolls: Bool
        }
        var items: [Item] = []
        let scrollTypes: Set<XCUIElement.ElementType> = [.scrollView, .table, .outline, .collectionView, .browser, .textView]
        func walk(_ node: XCUIElementSnapshot, insideScroll: Bool) {
            for child in node.children {
                if !child.identifier.isEmpty {
                    items.append(Item(identifier: child.identifier, type: child.elementType, frame: child.frame, scrolls: insideScroll))
                }
                walk(child, insideScroll: insideScroll || scrollTypes.contains(child.elementType))
            }
        }
        walk(snapshot, insideScroll: false)

        var findings: [GalleryFinding] = []
        var reported: Set<String> = []
        func record(_ severity: String, _ identifier: String, _ reason: String) {
            let key = "\(severity)|\(identifier)|\(reason)"
            guard reported.insert(key).inserted else { return }
            findings.append(GalleryFinding(severity: severity, element: identifier, reason: reason))
        }
        func describe(_ frame: CGRect) -> String {
            "x=\(Int(frame.minX - bounds.minX)) y=\(Int(frame.minY - bounds.minY)) 幅=\(Int(frame.width)) 高さ=\(Int(frame.height))"
        }

        for item in items {
            if item.frame.width < 1 || item.frame.height < 1 {
                record("要確認", item.identifier, "幅か高さが 0（文字が切れているか、見えていない部品）: \(describe(item.frame))")
                continue
            }
            guard !item.scrolls else { continue }
            if !item.frame.intersects(bounds) {
                record("不具合", item.identifier, "窓の外に完全に出ている: \(describe(item.frame))")
            } else if !bounds.insetBy(dx: -1, dy: -1).contains(item.frame) {
                record("要確認", item.identifier, "一部が窓の外に出ている: \(describe(item.frame))")
            }
        }

        let buttonTypes: Set<XCUIElement.ElementType> = [.button, .checkBox, .popUpButton, .menuButton, .radioButton, .link, .segmentedControl]
        let buttons = items.filter { buttonTypes.contains($0.type) && $0.frame.width >= 1 && $0.frame.height >= 1 }
        for (offset, first) in buttons.enumerated() {
            for second in buttons[(offset + 1)...] {
                // 同じ識別子（並びに付けた識別子が中の部品にも付く）や、入れ子（片方がもう片方を含む）は重なりとみなさない。
                guard first.identifier != second.identifier, first.scrolls == second.scrolls,
                      !first.frame.contains(second.frame), !second.frame.contains(first.frame) else { continue }
                let overlap = first.frame.intersection(second.frame)
                if overlap.width > 2, overlap.height > 2 {
                    record(
                        "不具合", "\(first.identifier) と \(second.identifier)",
                        "ボタンが重なっている（重なり 幅=\(Int(overlap.width)) 高さ=\(Int(overlap.height))）"
                    )
                }
            }
        }
        return findings
    }

    // MARK: - 撮影の手順で使う道具

    /// 部品が出るまで待つ。出なければ指摘に残して false（撮影は続ける。見た目の一覧が目的なので、ここではテストを失敗にしない）。
    @discardableResult
    func galleryWait(_ element: XCUIElement, timeout: TimeInterval = 30, _ description: String) -> Bool {
        if element.waitForExistence(timeout: timeout) { return true }
        print("gallery: not found: \(description)")
        return false
    }

    /// 入力欄の中身を、クリップボードからの貼り付けで入れ替える（全選択してから ⌘V）。
    /// `typeText` はキーの操作に置き換えて打つため、漢字の一部が「?」になる（画面一覧の Stash Save の「決済の?面」など）。
    /// 製品の欄（SwiftUI の TextField と、文字だけの NSTextView）は入力を加工しないので、テストの入力方法の問題。
    func galleryPasteText(_ text: String, in field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 10), "入力欄が見つからない")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeKey("v", modifierFlags: .command)
    }

    /// 起動する。`environment` は起動時の明るさなど、足す環境変数。
    func galleryLaunch(
        action: String, target: URL? = nil, selecting relativePaths: [String] = [], environment: [String: String]
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["--ui-test", "--action", action, "--target", (target ?? repo).path]
        for path in relativePaths { arguments += ["--selected", repo.appendingPathComponent(path).path] }
        app.launchArguments = arguments + launchLanguage
        app.launchEnvironment = gitEnvironment.merging(environment) { _, new in new }
        app.launch()
        return app
    }

    /// 単色の PNG を書く（画像の比較の画面用）。
    func writeGalleryPNG(red: CGFloat, green: CGFloat, blue: CGFloat, to relativePath: String) throws {
        let side = 96
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw NSError(domain: "gallery", code: 1, userInfo: [NSLocalizedDescriptionKey: "画像を作れない"])
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor(deviceRed: red, green: green, blue: blue, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        NSColor.white.setFill()
        NSRect(x: side / 4, y: side / 4, width: side / 2, height: side / 8).fill()
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "gallery", code: 2, userInfo: [NSLocalizedDescriptionKey: "PNG にできない"])
        }
        let url = repo.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}
