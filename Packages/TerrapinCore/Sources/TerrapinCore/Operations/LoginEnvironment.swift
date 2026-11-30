import Foundation

/// ログインシェルの環境変数を取得する。
///
/// 常駐サービスとして起動したアプリは `PATH` が `/usr/bin:/bin:/usr/sbin:/sbin` だけになり、
/// Homebrew の git や、利用者が設定した認証まわりのコマンドが見つからないため。
/// ログインシェルの起動は遅い（設定ファイルによっては数秒）ので、呼ぶ側は結果を覚えて使い回す
/// （常駐は `AppDelegate.loginEnvironment` で起動後に 1 回だけ取り、設定画面の各タブもそれぞれ初回だけ取る）。
public enum LoginEnvironment {
    /// シェルの応答を待つ上限（秒）。
    public static let defaultTimeout: TimeInterval = 3
    /// `PATH` を取得できなかったときに前へ足す場所。
    public static let fallbackPathPrefix = ["/opt/homebrew/bin", "/usr/local/bin"]
    /// 現在の環境に `PATH` が無いときに使う、OS の既定。
    public static let systemPath = "/usr/bin:/bin:/usr/sbin:/sbin"

    /// シェルに実行させる内容。環境変数を NUL 区切りで出し、前後を目印で囲む。
    /// シェルの起動時出力（挨拶文など）が前後に混ざっても、目印の間だけを読めば済む。
    public static func command(marker: String) -> String {
        "printf %s \(marker); /usr/bin/env -0; printf %s \(marker)"
    }

    /// シェルの出力から環境変数を取り出す。
    /// - Parameters:
    ///   - output: `command(marker:)` を実行した標準出力。
    ///   - marker: 前後を囲んだ目印。
    /// - Returns: 目印が 2 つそろっていなければ nil（途中で切れた出力を信用しない）。
    public static func parse(_ output: Data, marker: String) -> [String: String]? {
        let markerData = Data(marker.utf8)
        guard !markerData.isEmpty,
              let start = output.range(of: markerData),
              let end = output.range(of: markerData, options: .backwards),
              start.upperBound <= end.lowerBound
        else { return nil }

        var result: [String: String] = [:]
        // NUL 区切りの `KEY=VALUE`。値に `=` や改行があってもよいよう、最初の `=` だけで分ける。
        for record in output[start.upperBound..<end.lowerBound].split(separator: 0, omittingEmptySubsequences: true) {
            guard let equal = record.firstIndex(of: UInt8(ascii: "=")), equal > record.startIndex else { continue }
            let key = String(decoding: record[record.startIndex..<equal], as: UTF8.self)
            result[key] = String(decoding: record[record.index(after: equal)...], as: UTF8.self)
        }
        return result
    }

    /// ログインシェルを起動して環境変数を取得する。
    /// - Parameters:
    ///   - shellPath: シェルの場所。既定は環境変数 `SHELL`。
    ///   - timeout: 待つ上限（秒）。過ぎたらシェルを終了させる。
    ///   - environment: シェルに渡す環境変数。
    /// - Returns: シェルが無い・起動できない・出力が読めない・時間切れのときは nil。
    public static func capture(
        shellPath: String? = ProcessInfo.processInfo.environment["SHELL"],
        timeout: TimeInterval = defaultTimeout,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> [String: String]? {
        guard let shellPath, !shellPath.isEmpty, FileManager.default.isExecutableFile(atPath: shellPath) else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: captureBlocking(
                    shellPath: shellPath, timeout: timeout, environment: environment
                ))
            }
        }
    }

    /// 取得した環境変数と現在の環境を合成し、git の実行に使う環境を作る。
    /// 取り込むのは `PATH` と `SSH_AUTH_SOCK` だけ。ほかは現在の値のまま。
    /// - Parameters:
    ///   - current: 現在の環境。
    ///   - captured: `capture` の結果。取得できなかったときは nil。
    public static func merge(current: [String: String], captured: [String: String]?) -> [String: String] {
        var result = current
        if let path = captured?["PATH"], !path.isEmpty {
            result["PATH"] = path
        } else {
            // 取得できなかったときは、Homebrew の場所を前に足す。
            let existing = (current["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? systemPath)
                .split(separator: ":").map(String.init)
            result["PATH"] = (fallbackPathPrefix.filter { !existing.contains($0) } + existing).joined(separator: ":")
        }
        // 現在の値（OS が起動時に渡したもの）を優先し、無いときだけ取得値を使う。
        if (current["SSH_AUTH_SOCK"] ?? "").isEmpty, let socket = captured?["SSH_AUTH_SOCK"], !socket.isEmpty {
            result["SSH_AUTH_SOCK"] = socket
        }
        return result
    }

    /// 使う git のあるフォルダが `PATH` に無ければ、末尾に足す。
    ///
    /// git は `git lfs` などの拡張コマンド（`git-lfs`）を、自分の実行用フォルダと `PATH` からしか探さない。
    /// Homebrew の git-lfs は git と同じフォルダ（`/opt/homebrew/bin` など）に入るが、ログインシェルの設定で
    /// そのフォルダを `PATH` に入れていない Mac では、アプリが Homebrew の git を使っていても git-lfs が見つからない。
    /// 末尾に足すので、利用者の `PATH` にあるコマンドの優先順は変わらない。
    public static func addingDirectory(ofGit gitPath: String, to environment: [String: String]) -> [String: String] {
        let directory = (gitPath as NSString).deletingLastPathComponent
        guard gitPath.hasPrefix("/"), !directory.isEmpty else { return environment }
        let existing = (environment["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? systemPath)
            .split(separator: ":").map(String.init)
        guard !existing.contains(directory) else { return environment }
        var result = environment
        result["PATH"] = (existing + [directory]).joined(separator: ":")
        return result
    }

    private static func captureBlocking(
        shellPath: String, timeout: TimeInterval, environment: [String: String]
    ) -> [String: String]? {
        // 環境変数の値と偶然一致しないよう、毎回ちがう目印にする。
        let marker = "__TERRAPIN_ENV_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))__"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shellPath)
        // -l: ログインシェルとして（.zprofile など）、-i: 対話シェルとして（.zshrc など）設定を読ませる。
        process.arguments = ["-l", "-i", "-c", command(marker: marker)]
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        do {
            try process.run()
        } catch {
            return nil
        }

        // 終了ではなく「2 つ目の目印が届いたこと」を待つ。設定ファイルが起こした常駐プロセスが
        // 出力先を握ったまま残ると、出力の終わりがいつまでも来ないため。
        let collector = Collector()
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let handle = pipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                if collector.append(chunk, isCompleteWith: marker) { break }
            }
            finished.signal()
        }
        let inTime = finished.wait(timeout: .now() + timeout) == .success
        // 止まっている（入力待ちなど）シェルも確実に終わらせる。終了は待たない
        // （シェルが起こした別のプロセスが残っていると、終了の確認がいつまでも来ないことがあるため）。
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        return inTime ? parse(collector.data, marker: marker) : nil
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = Data()

        var data: Data {
            lock.lock()
            defer { lock.unlock() }
            return buffer
        }

        func append(_ chunk: Data, isCompleteWith marker: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            buffer.append(chunk)
            return LoginEnvironment.parse(buffer, marker: marker) != nil
        }
    }
}
