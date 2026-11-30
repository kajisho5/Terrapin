import Foundation
import Observation
import TerrapinCore

/// 設定画面「フック」タブの状態。登録は `~/Library/Application Support/Terrapin/hooks.json` に保存する。
@Observable
final class HooksModel {
    private(set) var hooks: [ClientHook] = []
    private(set) var errorText: String?
    /// 読み込みに失敗した状態。壊れたファイルを上書きしないよう、保存を止める。
    private(set) var loadFailed = false

    /// 画面操作の自動テストで、保存先を一時ファイルに変えるための環境変数（`--ui-test` のときだけ見る）。
    static let uiTestStorePathKey = "TERRAPIN_UITEST_HOOKS_PATH"

    static var storePath: String {
        #if DEBUG
        // 自動テストが利用者の hooks.json を書き換えないよう、テストが指定した場所に保存する（配布用ビルドには入らない）。
        if CommandLine.arguments.contains("--ui-test"),
           let path = ProcessInfo.processInfo.environment[uiTestStorePathKey], !path.isEmpty {
            return path
        }
        #endif
        return ClientHookGate.defaultStorePath
    }

    func load() {
        do {
            hooks = try ClientHookStore.load(from: Self.storePath)
            loadFailed = false
            errorText = nil
        } catch {
            loadFailed = true
            errorText = tr("フックの登録を読めませんでした: \(Self.describe(error))")
        }
    }

    /// 追加または更新する。保存できたら true。
    @discardableResult
    func save(_ hook: ClientHook) -> Bool {
        write(SettingsSupport.upserting(hook, into: hooks))
    }

    func remove(_ id: UUID) {
        write(hooks.filter { $0.id != id })
    }

    func setEnabled(_ id: UUID, _ value: Bool) {
        guard var hook = hooks.first(where: { $0.id == id }), hook.isEnabled != value else { return }
        hook.isEnabled = value
        write(SettingsSupport.upserting(hook, into: hooks))
    }

    @discardableResult
    private func write(_ new: [ClientHook]) -> Bool {
        if loadFailed {
            errorText = tr("登録ファイルを読めない状態のため、保存しません（ファイルを壊さないためです）。\(Self.storePath) を確かめてください。")
            return false
        }
        do {
            try ClientHookStore.save(new, to: Self.storePath)
            hooks = new
            errorText = nil
            return true
        } catch {
            errorText = tr("フックの登録を保存できませんでした: \(Self.describe(error))")
            return false
        }
    }

    static func describe(_ error: Error) -> String {
        guard let hookError = error as? ClientHookError else { return String(describing: error) }
        switch hookError {
        case .invalidFormat(let detail): return tr("ファイルの形式が正しくありません（\(detail)）")
        case .unsupportedVersion(let version): return tr("未対応のバージョンのファイルです（バージョン \(version)）")
        case .fileUnreadable(let path, let reason): return tr("\(path) を読めません（\(reason)）")
        case .fileUnwritable(let path, let reason): return tr("\(path) に書けません（\(reason)）")
        case .temporaryFilesFailed(let reason): return reason
        }
    }
}
