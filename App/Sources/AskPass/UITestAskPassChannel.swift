#if DEBUG
import AppKit
import Darwin
import TerrapinCore
import TerrapinIPC

/// 画面テスト（`--ui-test`）専用の、askpass の質問を「画面テスト中のアプリ本体のプロセス」に出させる経路。
/// 開発用のビルドにだけ入る（配布用のビルドには入らない）。製品の経路（常駐への XPC）は変えない。
///
/// なぜ要るか: `--ui-test` のときは常駐が居ないので、askpass として起動されたアプリ本体の別プロセスが自分で窓を出す。
/// ただし実行機に常駐が登録されていると（疎通確認が登録する）、XPC で launchd が常駐を起動し、窓はそちらに出る。
/// どちらに出ても、画面テストから見ると「同じバンドル ID の別プロセスの窓」になり、`XCUIApplication` では確実に掴めない。
/// そこで画面テスト中のアプリ本体が Unix ソケットで待ち受け、askpass のプロセスは質問をそこへ渡して答えを受け取る。
///
/// 秘密（答え）の扱い:
/// - 答えはソケットの上を 1 回流れるだけで、ログ・ファイル・引数・環境変数には残さない。
/// - 環境変数で渡すのはソケットの場所だけ（秘密ではない）。ソケットは本人だけが入れるフォルダ（0700）に置く。
/// - 待ち受け側は、つないできた相手が自分と同じ実行ファイルのときだけ答える（XPC の経路と同じ確かめ方）。
///
/// やりとり: 4 バイト（ビッグエンディアン）の長さ + JSON を 1 往復。質問は `Request`、答えは `Reply`。
enum UITestAskPassChannel {
    /// ソケットの場所を askpass のプロセスへ伝える環境変数（git → askpass のスクリプト → アプリ本体と引き継がれる）。
    static let socketPathKey = "TERRAPIN_UITEST_ASKPASS_SOCKET"

    struct Request: Codable {
        let prompt: String
        /// `AskPassMode` の rawValue。
        let mode: String
        /// `AskPassHelperState` の rawValue。
        let helperState: String
    }

    struct Reply: Codable {
        /// `AskPassReplyStatus` の rawValue。
        let status: String
        let answer: String
    }

    enum Outcome {
        case answered(String)
        case cancelled
        case failed(String)
    }

    /// 1 回のやりとりで受け取る長さの上限（質問文が入れば足りる）。
    static let maximumFrameLength = 1 << 20

    // MARK: - askpass のプロセス側

    /// 質問を渡して、答えが返るまで待つ（利用者が入力するまで待つので、上限は設けない）。
    static func ask(socketPath: String, prompt: String, mode: AskPassMode, helperState: AskPassHelperState) -> Outcome {
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { return .failed("socket: errno \(errno)") }
        defer { close(socket) }
        setOption(SO_NOSIGPIPE, 1, on: socket)
        guard var address = unixAddress(socketPath) else { return .failed("socket path is too long") }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return .failed("connect: errno \(errno)") }
        do {
            let request = Request(prompt: prompt, mode: mode.rawValue, helperState: helperState.rawValue)
            try writeFrame(JSONEncoder().encode(request), to: socket)
            let reply = try JSONDecoder().decode(Reply.self, from: readFrame(from: socket))
            switch AskPassReplyStatus(wireValue: reply.status) {
            case .answered: return .answered(reply.answer)
            case .cancelled: return .cancelled
            case .refused: return .failed("listener refused the request")
            }
        } catch {
            return .failed(String(describing: error))
        }
    }

    // MARK: - 共通

    struct ChannelError: Error, CustomStringConvertible {
        let description: String
    }

    static func setOption(_ option: Int32, _ value: Int32, on socket: Int32) {
        var value = value
        setsockopt(socket, SOL_SOCKET, option, &value, socklen_t(MemoryLayout<Int32>.size))
    }

    static func unixAddress(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        return address
    }

    static func writeFrame(_ data: Data, to socket: Int32) throws {
        var length = UInt32(data.count).bigEndian
        let header = Data(bytes: &length, count: 4)
        try writeAll(header + data, to: socket)
    }

    static func readFrame(from socket: Int32) throws -> Data {
        let header = try readExactly(4, from: socket)
        let length = header.reduce(0) { ($0 << 8) | Int($1) }
        guard length <= maximumFrameLength else { throw ChannelError(description: "frame too long: \(length)") }
        return try readExactly(length, from: socket)
    }

    private static func writeAll(_ data: Data, to socket: Int32) throws {
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < buffer.count {
                let written = write(socket, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw ChannelError(description: "write: errno \(errno)")
                }
                offset += written
            }
        }
    }

    private static func readExactly(_ count: Int, from socket: Int32) throws -> Data {
        var data = Data(count: count)
        var offset = 0
        try data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            while offset < count {
                let received = read(socket, buffer.baseAddress! + offset, count - offset)
                if received < 0 {
                    if errno == EINTR { continue }
                    throw ChannelError(description: "read: errno \(errno)")
                }
                if received == 0 { throw ChannelError(description: "connection closed") }
                offset += received
            }
        }
        return data
    }
}

/// 画面テスト中のアプリ本体の側の待ち受け。`start` は `--ui-test` のときだけ呼ぶ。
final class UITestAskPassListener {
    private let socket: Int32
    private let present: (AskPassDialog, @escaping (String?) -> Void) -> Void
    let socketPath: String

    /// 待ち受けを始め、ソケットの場所を環境変数に入れる（このあと起動する git が引き継ぐ）。
    /// - Parameter present: 質問を画面に出す（メインスレッドで呼ばれる）。答えはキャンセルなら nil。
    static func start(present: @escaping (AskPassDialog, @escaping (String?) -> Void) -> Void) -> UITestAskPassListener? {
        do {
            let listener = try UITestAskPassListener(present: present)
            setenv(UITestAskPassChannel.socketPathKey, listener.socketPath, 1)
            listener.acceptInBackground()
            Log.host.notice("ui-test askpass listener started")
            return listener
        } catch {
            Log.host.error("ui-test askpass listener not started: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private init(present: @escaping (AskPassDialog, @escaping (String?) -> Void) -> Void) throws {
        self.present = present
        // ソケットの場所の長さには上限（104 バイト）があるので、短い名前のフォルダを作る。mkdtemp は 0700 で作る。
        var template = Array((NSTemporaryDirectory() as NSString).appendingPathComponent("tpa-XXXXXX").utf8CString)
        guard let created = mkdtemp(&template) else {
            throw UITestAskPassChannel.ChannelError(description: "mkdtemp: errno \(errno)")
        }
        socketPath = String(cString: created) + "/askpass.sock"

        socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { throw UITestAskPassChannel.ChannelError(description: "socket: errno \(errno)") }
        guard var address = UITestAskPassChannel.unixAddress(socketPath) else {
            close(socket)
            throw UITestAskPassChannel.ChannelError(description: "socket path is too long: \(socketPath)")
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(socketPath, 0o600) == 0, listen(socket, 4) == 0 else {
            let code = errno
            close(socket)
            throw UITestAskPassChannel.ChannelError(description: "bind/listen: errno \(code)")
        }
    }

    private func acceptInBackground() {
        let thread = Thread { [self] in
            while true {
                let connection = accept(socket, nil, nil)
                if connection < 0 {
                    if errno == EINTR { continue }
                    Log.host.error("ui-test askpass accept failed: errno \(errno, privacy: .public)")
                    return
                }
                serve(connection)
            }
        }
        thread.name = "ui-test askpass listener"
        thread.start()
    }

    /// 1 つの接続で 1 往復する。答えは画面の窓から受け取ったまま返し、どこにも残さない。
    private func serve(_ connection: Int32) {
        // 相手（askpass のプロセス）が先に終わっていても、書き込みでこのプロセスごと止められない（SIGPIPE）ようにする。
        UITestAskPassChannel.setOption(SO_NOSIGPIPE, 1, on: connection)
        // 質問が届かないまま待ち受けのスレッドが止まり続けないよう、読み取りに上限を付ける。
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var peer: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(connection, SOL_LOCAL, LOCAL_PEERPID, &peer, &length) == 0,
              PeerExecutable.isSameAsSelf(pid: peer) else {
            Log.host.error("ui-test askpass request refused: caller is not this executable (pid \(peer, privacy: .public))")
            reply(.refused, "", to: connection)
            return
        }
        let request: UITestAskPassChannel.Request
        do {
            request = try JSONDecoder().decode(
                UITestAskPassChannel.Request.self, from: UITestAskPassChannel.readFrame(from: connection)
            )
        } catch {
            Log.host.error("ui-test askpass request unreadable: \(String(describing: error), privacy: .public)")
            close(connection)
            return
        }
        let dialog = AskPassDialog.make(
            prompt: request.prompt, mode: AskPassMode(rawValue: request.mode) ?? .input,
            credentialHelperConfigured: AskPassHelperState(wireValue: request.helperState).configured
        )
        // 質問文や答えはログに出さない。
        Log.host.notice("ui-test askpass request received (pid \(peer, privacy: .public))")
        let present = self.present
        DispatchQueue.main.async {
            present(dialog) { answer in
                // 書き込みは待ち受けのスレッドを止めないよう、別のスレッドで行う。
                DispatchQueue.global(qos: .userInitiated).async {
                    if let answer {
                        self.reply(.answered, answer, to: connection)
                    } else {
                        self.reply(.cancelled, "", to: connection)
                    }
                }
            }
        }
    }

    private func reply(_ status: AskPassReplyStatus, _ answer: String, to connection: Int32) {
        defer { close(connection) }
        do {
            let data = try JSONEncoder().encode(UITestAskPassChannel.Reply(status: status.rawValue, answer: answer))
            try UITestAskPassChannel.writeFrame(data, to: connection)
        } catch {
            Log.host.error("ui-test askpass reply failed: \(String(describing: error), privacy: .public)")
        }
    }
}
#endif
