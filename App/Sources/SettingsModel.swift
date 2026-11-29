import AppKit
import FinderSync
import Observation
import TerrapinCore

@Observable
final class SettingsModel {
    private(set) var folders: [String] = []
    private(set) var extensionEnabled = false
    private(set) var agentStatus = ""
    private(set) var agentRunning = false
    private(set) var gitPath: String?
    private(set) var gitChecked = false
    private(set) var message: String?

    /// 未追跡ファイルがあるとき、親フォルダにも「未追跡」を出すか。
    private(set) var propagateUntracked = Preferences.propagateUntracked

    private(set) var appearance = Preferences.appearance

    func setAppearance(_ value: String) {
        guard value != appearance else { return }
        appearance = value
        Preferences.appearance = value
        AppAppearance.apply()
    }

    func setPropagateUntracked(_ value: Bool) {
        guard value != propagateUntracked else { return }
        propagateUntracked = value
        Preferences.propagateUntracked = value
        onPreferencesChanged()
    }

    private let store: WatchedFolderStore
    private let onPreferencesChanged: () -> Void

    init(store: WatchedFolderStore, onPreferencesChanged: @escaping () -> Void) {
        self.store = store
        self.onPreferencesChanged = onPreferencesChanged
    }

    func refresh() {
        folders = store.folders
        extensionEnabled = FIFinderSyncController.isExtensionEnabled
        let status = AgentRegistrar.service.status
        agentStatus = AgentRegistrar.localizedText(status)
        agentRunning = status == .enabled
        if !gitChecked {
            DispatchQueue.global(qos: .utility).async {
                let path = GitBinaryLocator().locate()
                DispatchQueue.main.async {
                    self.gitPath = path
                    self.gitChecked = true
                }
            }
        }
    }

    func openExtensionSettings() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "追加"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch store.add(url) {
        case .ok:
            message = nil
        case .duplicate:
            message = "すでに追加されています。"
        case .insideExisting(let other):
            message = "「\(other)」の中にあるため追加できません（監視フォルダは入れ子にできません）。"
        case .containsExisting(let other):
            message = "「\(other)」を中に含むため追加できません（監視フォルダは入れ子にできません）。"
        case .rootNotAllowed:
            message = "ディスクの最上位は追加できません。"
        }
        folders = store.folders
    }

    func remove(_ path: String) {
        store.remove(path)
        message = nil
        folders = store.folders
    }
}
