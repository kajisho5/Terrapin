import Foundation
import os
import TerrapinIPC

enum Log {
    static let host = Logger(subsystem: IPCConfig.logSubsystem, category: "host")

    /// パスを含むログ。配布用ビルドではパスを伏せる。
    static func path(_ message: String, _ path: String) {
        #if DEBUG
        host.notice("\(message, privacy: .public) \(path, privacy: .public)")
        #else
        host.notice("\(message, privacy: .public) \(path, privacy: .private)")
        #endif
    }
}
