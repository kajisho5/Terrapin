import Foundation

/// ショートカットメニューの操作内容。Host へ通信で送れないときは URL（terrapin://action?...）に載せて渡す。
public struct ActionRequest: Equatable, Sendable {
    public let name: String
    public let targetPath: String
    public let selectedPaths: [String]

    public init(name: String, targetPath: String, selectedPaths: [String]) {
        self.name = name
        self.targetPath = targetPath
        self.selectedPaths = selectedPaths
    }

    public init?(url: URL) {
        guard url.scheme == IPCConfig.urlScheme, url.host == "action",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let name = items.first(where: { $0.name == "name" })?.value, !name.isEmpty,
              let target = items.first(where: { $0.name == "target" })?.value
        else { return nil }
        self.name = name
        self.targetPath = target
        self.selectedPaths = items.filter { $0.name == "selected" }.compactMap(\.value)
    }

    public var url: URL? {
        var components = URLComponents()
        components.scheme = IPCConfig.urlScheme
        components.host = "action"
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "target", value: targetPath),
        ] + selectedPaths.map { URLQueryItem(name: "selected", value: $0) }
        return components.url
    }
}
