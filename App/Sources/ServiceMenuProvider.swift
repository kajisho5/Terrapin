import AppKit
import TerrapinCore
import TerrapinIPC

/// macOS のサービス（Finder のショートカットメニューの「サービス」）の受け口（Issue #81）。
///
/// 宣言は Info.plist の `NSServices`。3 つのサービス（Commit・Diff・Log）は同じメッセージ `openInTerrapin` を送り、
/// どの画面かは `NSUserData`（`ServiceMenuItem` の生の値）で見分ける。受け取るのはファイルとフォルダの URL
/// （`NSSendFileTypes` が `public.item`）。用件の組み立ては TerrapinCore の `ServiceMenuActions`（Linux でテストする）。
/// 根拠: Apple の Services Implementation Guide（docs/DESIGN.md の 2.6）。
final class ServiceMenuProvider: NSObject {
    private let onOpen: (ActionRequest) -> Void
    private let onRefused: (ServiceMenuItem, ServiceMenuError) -> Void

    /// - Parameters:
    ///   - onOpen: 画面を開く用件ができた。
    ///   - onRefused: 受け取った項目では画面を開けない（リポジトリの外、2 つのリポジトリにまたがる、など）。
    init(onOpen: @escaping (ActionRequest) -> Void, onRefused: @escaping (ServiceMenuItem, ServiceMenuError) -> Void) {
        self.onOpen = onOpen
        self.onRefused = onRefused
    }

    /// Info.plist の `NSMessage`（`openInTerrapin`）から、システムが `openInTerrapin:userData:error:` として呼ぶ。メインスレッドで呼ばれる。
    @objc func openInTerrapin(
        _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard let item = userData.flatMap(ServiceMenuItem.init(rawValue:)) else {
            // Info.plist の宣言とコードが食い違っている。理由はシステムのログに残る。
            Log.host.error("service: unknown user data: \(userData ?? "(none)", privacy: .public)")
            error.pointee = "Terrapin: unknown service" as NSString
            return
        }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        Log.host.notice("service: \(item.rawValue, privacy: .public) with \(urls.count, privacy: .public) item(s)")
        switch ServiceMenuActions.openRequest(item: item, paths: urls.map(\.path)) {
        case .success(let request):
            onOpen(request)
        case .failure(let refusal):
            // 理由の種類だけを残す（パスはログに出さない）。
            Log.host.error("service: refused: \(Self.kind(of: refusal), privacy: .public)")
            onRefused(item, refusal)
        }
    }

    private static func kind(of refusal: ServiceMenuError) -> String {
        switch refusal {
        case .noFilePath: return "no file path"
        case .notInRepository: return "not in a repository"
        case .multipleRepositories: return "items in more than one repository"
        case .needsItemInsideRepository: return "diff needs an item inside the repository"
        }
    }
}
