import Foundation

/// git / ssh に askpass として渡す小さなシェルスクリプト。
///
/// git も ssh も askpass を「パスだけ」で起動し、引数には質問文しか付けない（引数つきのコマンドは書けない）。
/// そこで、アプリ本体の実行ファイルを `--askpass` 付きで起動し直すだけのスクリプトを書き出して、それを指す。
/// スクリプトには秘密を書かない。答えはアプリ本体の標準出力から、git / ssh へ直接渡る。
public enum AskPassScript {
    /// アプリ本体を askpass として起動するときの最初の引数。
    public static let argument = "--askpass"

    /// スクリプトの名前。実行ファイルの場所ごとに分ける。
    ///
    /// 常駐しているアプリと、開発中に別の場所から起動したアプリ（`--ui-test` など）が同時に動いても、
    /// 互いのスクリプトを書き換えないようにするため。名前は場所から決まるので、起動のたびに増えはしない。
    public static func fileName(forExecutablePath executablePath: String) -> String {
        // FNV-1a（64 ビット）。区別できれば足りるので、暗号の強さは要らない。
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in executablePath.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return "askpass-" + String(hash, radix: 16) + ".sh"
    }

    /// 書き出す場所の既定（アプリのサポート用フォルダ）。
    public static var defaultDirectory: String {
        NSHomeDirectory() + "/Library/Application Support/Terrapin"
    }

    /// スクリプトの中身。実行ファイルのパスは単一引用符で囲む（空白・引用符・`$` などを含んでも壊れない）。
    public static func contents(executablePath: String) -> String {
        """
        #!/bin/sh
        # Terrapin が起動のたびに書き出す askpass です。git / ssh の質問をアプリの入力欄へ渡します。
        exec \(AskPassEnvironment.shellQuotedIfNeeded(executablePath)) \(argument) "$@"

        """ // l10n-ignore（画面に出ないスクリプトの中身）
    }

    public enum InstallError: Error, Equatable, CustomStringConvertible {
        case emptyExecutablePath
        case writeFailed(String)
        case renameFailed(String, Int32)

        public var description: String {
            switch self {
            case .emptyExecutablePath: return tr("askpass に使う実行ファイルのパスが空です")
            case .writeFailed(let path): return tr("askpass のスクリプトを書き出せません: \(path)")
            case .renameFailed(let path, let code): return tr("askpass のスクリプトを置き換えられません: \(path)（errno \(code)）")
            }
        }
    }

    /// スクリプトを書き出し、そのパスを返す。中身と権限が同じならそのまま使う。
    ///
    /// フォルダが無ければ 0700 で作る（既にあるフォルダの権限は変えない）。ファイルは 0700。
    /// 書きかけのファイルを git が実行しないよう、同じフォルダに一時ファイルを書いてから名前を置き換える。
    /// - Throws: `InstallError`、またはフォルダを作れないときの `CocoaError`。
    @discardableResult
    public static func install(executablePath: String, directory: String = defaultDirectory) throws -> String {
        guard !executablePath.isEmpty else { throw InstallError.emptyExecutablePath }
        let manager = FileManager.default
        try manager.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        let name = fileName(forExecutablePath: executablePath)
        let path = (directory as NSString).appendingPathComponent(name)
        let data = Data(contents(executablePath: executablePath).utf8)

        if let existing = manager.contents(atPath: path), existing == data,
           let permissions = (try? manager.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber,
           permissions.intValue & 0o777 == 0o700 {
            return path
        }

        let temporary = (directory as NSString).appendingPathComponent(".\(name).\(UUID().uuidString)")
        guard manager.createFile(atPath: temporary, contents: data, attributes: [.posixPermissions: 0o700]) else {
            throw InstallError.writeFailed(temporary)
        }
        do {
            // umask の影響を受けないよう、作ったあとにも権限を明示する。
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporary)
        } catch {
            try? manager.removeItem(atPath: temporary)
            throw error
        }
        guard rename(temporary, path) == 0 else {
            let code = errno
            try? manager.removeItem(atPath: temporary)
            throw InstallError.renameFailed(path, code)
        }
        return path
    }
}

/// `credential.helper`（入力したパスワードを保存する仕組み）が設定されているかを調べる。
public enum CredentialHelperCheck {
    public struct CheckFailed: Error, Equatable, CustomStringConvertible {
        public let exitCode: Int32
        public let stderr: String
        public var description: String { tr("credential.helper を調べられません（終了コード \(exitCode)）: \(stderr)") }
    }

    /// 呼び出したスレッドを止めて git を実行する（askpass のプロセスは画面を出す前に使う）。
    /// - Parameters:
    ///   - url: 質問文にある URL。あれば URL ごとの設定（`credential.<url>.helper`）も含めて調べる。
    /// - Returns: 空でない helper が 1 つでもあれば true。
    /// - Throws: git を起動できない（`Process` のエラー）、または「未設定」以外で失敗したとき `CheckFailed`。
    public static func isConfigured(
        gitPath: String, directory: String, url: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> Bool {
        var arguments = ["config"]
        if let url, url.contains("://") {
            arguments += ["--get-urlmatch", "credential.helper", url]
        } else {
            arguments += ["--get-all", "credential.helper"]
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gitPath)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        // 調べるだけなので、askpass が再び呼ばれる経路を断っておく。
        var launchEnvironment = environment
        launchEnvironment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = launchEnvironment
        process.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        // 出力は短いので、片方ずつ読んでも詰まらない。
        let out = outPipe.fileHandleForReading.readDataToEndOfFile()
        let err = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        switch process.terminationStatus {
        case 0:
            let values = String(decoding: out, as: UTF8.self).split(whereSeparator: \.isNewline)
            return values.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        case 1:
            // `git config` は、値が無いとき終了コード 1 を返す。
            return false
        default:
            throw CheckFailed(exitCode: process.terminationStatus, stderr: String(decoding: err, as: UTF8.self))
        }
    }
}
