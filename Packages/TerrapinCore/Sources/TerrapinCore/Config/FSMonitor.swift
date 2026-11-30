import Foundation

// 「大きなリポジトリを速くする」: git 組み込みのファイル監視（`core.fsmonitor=true` と `git fsmonitor--daemon`）を、
// 利用者が選んだリポジトリにだけ入れる・外す。
//
// 根拠（git の公式文書）:
// - git-config の core.fsmonitor: true で組み込みの監視を使う。組み込みの監視は一部の環境（Windows と macOS）だけ。
//   https://git-scm.com/docs/git-config#Documentation/git-config.txt-corefsmonitor
// - git-fsmonitor--daemon: start / stop / status（status は監視中なら終了コード 0）。ネットワーク上のリポジトリは既定で断る。
//   https://git-scm.com/docs/git-fsmonitor--daemon
// - git-update-index の FILE SYSTEM MONITOR: 設定を変えたときは、次に索引を読んだときに索引へ付け外しされる。
//   `--[no-]fsmonitor` はその場で付け外しする。
//   https://git-scm.com/docs/git-update-index#_file_system_monitor
// - `git version --build-options` は、監視が組み込まれたビルドのとき `feature: fsmonitor--daemon` の行を出す（help.c）。

/// このリポジトリ・この git では使えない理由。
public enum FSMonitorUnavailableReason: Equatable, Sendable {
    /// git のバージョンが足りない（組み込みの監視は 2.37 から）。
    case gitTooOld(GitVersion)
    /// この git には監視が組み込まれていない（Linux 向けのビルドなど）。
    case notBuiltIn
    /// ネットワーク上のボリュームにある（git が既定で断る）。
    case networkVolume
    /// 作業ツリーの無い（bare）リポジトリ。
    case bareRepository

    /// 画面に出す理由。
    public var message: String {
        switch self {
        case .gitTooOld(let version):
            let needed = GitFeature.builtinFSMonitor.minimumVersion
            return tr("git \(version) では使えません（git \(needed.major).\(needed.minor) 以降が必要です）")
        case .notBuiltIn:
            return tr("使っている git にファイル監視の機能が組み込まれていません")
        case .networkVolume:
            return tr("ネットワーク上のボリュームにあるため使えません")
        case .bareRepository:
            return tr("作業ツリーの無い（bare）リポジトリでは使えません")
        }
    }
}

/// `core.fsmonitor` の値の意味。git と同じく、真偽値として読めれば真偽値、読めなければ監視用フックのパス。
public enum FSMonitorConfigValue: Equatable, Sendable {
    /// 組み込みの監視を使う（`true` など）。
    case builtin
    /// 使わない（`false` など）。
    case disabled
    /// 外部の監視（Watchman など）を呼ぶフックのパス。
    case hook(String)

    public init(configValue: String) {
        let text = configValue.trimmingCharacters(in: .whitespaces).lowercased()
        switch text {
        case "true", "yes", "on": self = .builtin
        case "false", "no", "off", "": self = .disabled
        default:
            if let number = Int(text) {
                self = number == 0 ? .disabled : .builtin
            } else {
                self = .hook(configValue)
            }
        }
    }
}

/// `core.fsmonitor` の設定が誰のものか。
public enum FSMonitorSetting: Equatable, Sendable {
    /// どの範囲にも設定が無い。
    case notSet
    /// アプリが「速くする」で書いた local の `core.fsmonitor=true`（これだけ）。
    case enabledByApp
    /// 利用者自身の設定。`scope` は git の範囲の名前（local・global・system・worktree・command）。値は最後に効くもの。
    case user(scope: String, value: String)

    /// 利用者自身の設定で、監視が有効になっているか（「すでに有効です」と出す）。
    public var isEnabledByUser: Bool {
        guard case .user(_, let value) = self else { return false }
        return FSMonitorConfigValue(configValue: value) != .disabled
    }
}

/// リポジトリ 1 つぶんの状態。
public struct FSMonitorStatus: Equatable, Sendable {
    public let root: String
    /// 追跡ファイル数の目安（索引の項目数）。読めなければ nil。
    public let trackedFileEstimate: Int?
    /// 使えない理由。使えるなら nil。
    public let unavailableReason: FSMonitorUnavailableReason?
    public let setting: FSMonitorSetting
    /// このリポジトリを監視する常駐プロセスが動いているか。
    public let daemonRunning: Bool

    public init(
        root: String, trackedFileEstimate: Int?, unavailableReason: FSMonitorUnavailableReason?,
        setting: FSMonitorSetting, daemonRunning: Bool
    ) {
        self.root = root
        self.trackedFileEstimate = trackedFileEstimate
        self.unavailableReason = unavailableReason
        self.setting = setting
        self.daemonRunning = daemonRunning
    }

    /// 切り替えを出すか（使えて、利用者自身の設定が無い）。
    public var showsToggle: Bool {
        guard unavailableReason == nil else { return false }
        switch setting {
        case .notSet, .enabledByApp: return true
        case .user: return false
        }
    }

    /// アプリが有効にしているか。
    public var isOnByApp: Bool { setting == .enabledByApp }

    /// 効果が見込めない小さなリポジトリか（1 万ファイルでは速くならず、少し遅くなることもあった）。
    public var isTooSmallToBenefit: Bool {
        guard let trackedFileEstimate else { return false }
        return trackedFileEstimate < FSMonitorService.benefitThreshold
    }

    /// 今の状態を 1 行で。
    public var stateText: String {
        if let unavailableReason { return unavailableReason.message }
        switch setting {
        case .notSet:
            return tr("オフ")
        case .enabledByApp:
            return daemonRunning ? tr("オン（監視中）") : tr("オン（監視の常駐は止まっています。次の git の実行で動き出します）")
        case .user(let scope, let value):
            if setting.isEnabledByUser {
                return tr("すでに有効です（あなたの git の設定: \(scope) の core.fsmonitor=\(value)）")
            }
            return tr("あなたの git の設定があります（\(scope) の core.fsmonitor=\(value)）。この画面からは変えません")
        }
    }
}

/// 失敗の理由。どの手順で失敗したかと、git の出したメッセージを持つ。
public struct FSMonitorError: Error, Equatable, Sendable, CustomStringConvertible {
    public enum Step: Sendable {
        case writeConfig
        case startDaemon
        case attachIndex
        case removeConfig
        case stopDaemon
        case detachIndex

        /// 画面に出す名前。
        public var title: String {
            switch self {
            case .writeConfig: return tr("設定の書き込み")
            case .startDaemon: return tr("監視の常駐プロセスの起動")
            case .attachIndex: return tr("索引への監視の情報の追加")
            case .removeConfig: return tr("設定の取り消し")
            case .stopDaemon: return tr("監視の常駐プロセスの停止")
            case .detachIndex: return tr("索引からの監視の情報の削除")
            }
        }
    }

    public let step: Step
    public let detail: String
    /// 失敗のあと元に戻そうとして、戻しきれなかったこと（戻せたら nil）。
    public let rollbackProblem: String?

    public var description: String {
        var text = tr("\(step.title)に失敗しました: \(detail)")
        if let rollbackProblem { text += tr("（元に戻せなかったもの: \(rollbackProblem)）") }
        return text
    }
}

/// git の環境（バージョンと組み込みの機能）として使えるか。
public enum FSMonitorSupport {
    /// `git version --build-options` が、監視の組み込まれたビルドで出す行。
    public static let featureLine = "feature: fsmonitor--daemon"

    /// - Parameter buildOptions: `git version --build-options` の出力（1 行目は `git version ...`）。
    public static func unavailableReason(buildOptions: String) -> FSMonitorUnavailableReason? {
        guard let version = GitVersion(parsing: buildOptions) else { return .notBuiltIn }
        guard version.supports(.builtinFSMonitor) else { return .gitTooOld(version) }
        let lines = buildOptions.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.contains(featureLine) ? nil : .notBuiltIn
    }
}

/// 状態の読み取りと、入れる・外す。書き込み（`enable` / `disable`）は呼び出し側で順番待ち（`RepositoryQueue.write`）を通すこと。
public struct FSMonitorService: Sendable {
    /// 効果が見込めるおおよその追跡ファイル数（10 万ファイルで 1.1 秒 → 0.39 秒。1 万では速くならなかった）。
    public static let benefitThreshold = 20_000

    static let buildOptionsArguments = ["version", "--build-options"]
    static let bareArguments = ["rev-parse", "--is-bare-repository"]
    static let indexPathArguments = ["rev-parse", "--git-path", "index"]
    /// すべての範囲の値を、範囲つき・読み込み順（後ろほど優先）で。
    static let scopedValuesArguments = ["config", "--show-scope", "-z", "--get-all", "core.fsmonitor"]
    static let enableConfigArguments = ["config", "--local", "core.fsmonitor", "true"]
    static let removeConfigArguments = ["config", "--local", "--unset-all", "core.fsmonitor"]
    static let daemonStatusArguments = ["fsmonitor--daemon", "status"]
    static let daemonStartArguments = ["fsmonitor--daemon", "start"]
    static let daemonStopArguments = ["fsmonitor--daemon", "stop"]
    static let attachIndexArguments = ["update-index", "--fsmonitor"]
    static let detachIndexArguments = ["update-index", "--no-fsmonitor"]
    /// 索引に監視の情報（どのファイルが変わっていないか）を書き戻させる、ロックありの `git status`。
    /// アプリの読み取りは `--no-optional-locks` 付きで索引を書かないため、これを 1 回しないと速くならない。
    static let primeIndexArguments = ["status", "--porcelain=v2", "-z", "-unormal"]

    public let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    // MARK: - 読み取り

    /// この git で使えるか。使えるなら nil。`directory` は存在するフォルダならどこでもよい。
    public func environmentReason(in directory: String) async throws -> FSMonitorUnavailableReason? {
        let result = try await runner.run(Self.buildOptionsArguments, in: directory, readOnly: true)
        return FSMonitorSupport.unavailableReason(buildOptions: String(decoding: result.stdout, as: UTF8.self))
    }

    /// リポジトリ 1 つの状態を読む。
    /// - Parameters:
    ///   - environmentReason: `environmentReason(in:)` の結果（git ごとに 1 回でよい）。
    ///   - appEnabled: アプリがこのリポジトリで有効にしたことを覚えているか。
    ///   - isNetworkVolume: ネットワーク上のボリュームか（`isOnNetworkVolume(_:)`）。
    public func status(
        root: String, environmentReason: FSMonitorUnavailableReason?, appEnabled: Bool, isNetworkVolume: Bool
    ) async throws -> FSMonitorStatus {
        let isBare = try await gitLine(Self.bareArguments, root: root) == "true"
        let reason = Self.unavailableReason(environment: environmentReason, isBare: isBare, isNetworkVolume: isNetworkVolume)
        let setting = Self.classify(try await scopedValues(root: root), appEnabled: appEnabled)
        let estimate = isBare ? nil : try await trackedFileEstimate(root: root)
        let running = reason == nil ? try await daemonRunning(root: root) : false
        return FSMonitorStatus(
            root: root, trackedFileEstimate: estimate, unavailableReason: reason, setting: setting, daemonRunning: running
        )
    }

    /// 使えない理由を、git の環境・bare・ネットワークの順に決める。
    static func unavailableReason(
        environment: FSMonitorUnavailableReason?, isBare: Bool, isNetworkVolume: Bool
    ) -> FSMonitorUnavailableReason? {
        if let environment { return environment }
        if isBare { return .bareRepository }
        if isNetworkVolume { return .networkVolume }
        return nil
    }

    /// 範囲つきの値の並びから、設定が誰のものかを決める。
    /// アプリのものと言えるのは、アプリが書いたと覚えていて、値が local の `true` 1 つだけのときに限る。
    /// それ以外（利用者が local の値を変えた、global に書いた、など）はすべて利用者のものとして扱い、触らない。
    static func classify(_ values: [(scope: String, value: String)], appEnabled: Bool) -> FSMonitorSetting {
        guard let last = values.last else { return .notSet }
        if appEnabled, values.count == 1, last.scope == "local", last.value == "true" {
            return .enabledByApp
        }
        return .user(scope: last.scope, value: last.value)
    }

    /// `git config --show-scope -z --get-all` の出力（`範囲 NUL 値 NUL` の繰り返し）を読む。
    static func parseScopedValues(_ data: Data) -> [(scope: String, value: String)] {
        var parts = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if parts.last == "" { parts.removeLast() }
        var result: [(scope: String, value: String)] = []
        var index = 0
        while index + 1 < parts.count {
            result.append((parts[index], parts[index + 1]))
            index += 2
        }
        return result
    }

    /// 索引ファイルの先頭 12 バイト（`DIRC`・形式・項目数）から項目数を読む。形が違えば nil。
    static func indexEntryCount(header: Data) -> Int? {
        let bytes = [UInt8](header.prefix(12))
        guard bytes.count == 12, bytes[0..<4] == [0x44, 0x49, 0x52, 0x43] else { return nil }
        return bytes[8..<12].reduce(0) { $0 << 8 | Int($1) }
    }

    /// ネットワーク上のボリュームか。分からないときは false（git 自身も断るので、オンにするときにその理由が出る）。
    public static func isOnNetworkVolume(_ path: String) -> Bool {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsLocalKey])
        return values?.volumeIsLocal == false
    }

    private func scopedValues(root: String) async throws -> [(scope: String, value: String)] {
        do {
            let result = try await runner.run(Self.scopedValuesArguments, in: root, readOnly: true)
            return Self.parseScopedValues(result.stdout)
        } catch let error as GitError where error.exitCode == 1
            && error.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []   // どこにも設定が無い
        }
    }

    /// 追跡ファイル数の目安。索引がまだ無い（コミット前の空のリポジトリ）なら 0。
    private func trackedFileEstimate(root: String) async throws -> Int? {
        let relative = try await gitLine(Self.indexPathArguments, root: root)
        let path = relative.hasPrefix("/") ? relative : URL(fileURLWithPath: root).appendingPathComponent(relative).path
        guard FileManager.default.fileExists(atPath: path) else { return 0 }
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        return Self.indexEntryCount(header: try handle.read(upToCount: 12) ?? Data())
    }

    /// 監視の常駐が、このリポジトリを見ているか（`status` は見ていれば終了コード 0、そうでなければ 0 以外）。
    private func daemonRunning(root: String) async throws -> Bool {
        do {
            try await runner.run(Self.daemonStatusArguments, in: root, readOnly: true)
            return true
        } catch let error as GitError where error.kind != .launchFailed {
            return false
        }
    }

    private func gitLine(_ arguments: [String], root: String) async throws -> String {
        let result = try await runner.run(arguments, in: root, readOnly: true)
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 入れる・外す

    /// local の設定に `core.fsmonitor=true` を書き、監視の常駐を起動し、索引に監視の情報を付ける。
    /// 途中で失敗したら、書いた設定を外し、起動した常駐を止め、索引の情報も外してから投げる。
    public func enable(root: String) async throws {
        do {
            try await runner.run(Self.enableConfigArguments, in: root)
        } catch {
            throw FSMonitorError(step: .writeConfig, detail: Self.describe(error), rollbackProblem: nil)
        }
        let alreadyRunning: Bool
        do {
            alreadyRunning = try await daemonRunning(root: root)
        } catch {
            let problem = await rollBack(root: root, stopDaemon: false)
            throw FSMonitorError(step: .startDaemon, detail: Self.describe(error), rollbackProblem: problem)
        }
        if !alreadyRunning {
            do {
                try await runner.run(Self.daemonStartArguments, in: root)
            } catch {
                let problem = await rollBack(root: root, stopDaemon: false)
                throw FSMonitorError(step: .startDaemon, detail: Self.describe(error), rollbackProblem: problem)
            }
        }
        do {
            try await runner.run(Self.attachIndexArguments, in: root)
            try await runner.run(Self.primeIndexArguments, in: root)
        } catch {
            let problem = await rollBack(root: root, stopDaemon: !alreadyRunning)
            throw FSMonitorError(step: .attachIndex, detail: Self.describe(error), rollbackProblem: problem)
        }
    }

    /// アプリが書いた local の `core.fsmonitor` を外し、監視の常駐を止め、索引から監視の情報を外す。
    /// 利用者自身の設定があるリポジトリには呼ばないこと（呼び出し側が `FSMonitorStatus.setting` で確かめる）。
    public func disable(root: String) async throws {
        // 先に設定を外す。設定が残ったまま常駐を止めると、ほかの git の実行がまた起動させてしまう。
        do {
            try await runner.run(Self.removeConfigArguments, in: root)
        } catch let error as GitError where error.exitCode == 5
            && error.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // すでに設定が無い（ほかの方法で消された）。残りの手順は続ける。
        } catch {
            throw FSMonitorError(step: .removeConfig, detail: Self.describe(error), rollbackProblem: nil)
        }
        if try await daemonRunning(root: root) {
            do {
                try await runner.run(Self.daemonStopArguments, in: root)
            } catch {
                throw FSMonitorError(step: .stopDaemon, detail: Self.describe(error), rollbackProblem: nil)
            }
        }
        do {
            try await runner.run(Self.detachIndexArguments, in: root)
        } catch {
            throw FSMonitorError(step: .detachIndex, detail: Self.describe(error), rollbackProblem: nil)
        }
    }

    /// 有効にする途中で失敗したときの後始末。戻せなかったものを文にして返す（全部戻せたら nil）。
    private func rollBack(root: String, stopDaemon: Bool) async -> String? {
        var problems: [String] = []
        do {
            try await runner.run(Self.removeConfigArguments, in: root)
        } catch {
            problems.append(tr("core.fsmonitor の設定（\(Self.describe(error))）"))
        }
        if stopDaemon {
            do {
                if try await daemonRunning(root: root) { try await runner.run(Self.daemonStopArguments, in: root) }
            } catch {
                problems.append(tr("監視の常駐プロセス（\(Self.describe(error))）"))
            }
        }
        do {
            try await runner.run(Self.detachIndexArguments, in: root)
        } catch {
            problems.append(tr("索引の監視の情報（\(Self.describe(error))）"))
        }
        return problems.isEmpty ? nil : problems.joined(separator: tr("、"))
    }

    static func describe(_ error: Error) -> String {
        if let error = error as? GitError {
            let text = error.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? tr("終了コード \(error.exitCode)") : text
        }
        return String(describing: error)
    }
}

/// 「速くする」の一覧に出すリポジトリを集める。
public enum FSMonitorCandidates {
    public struct Result: Equatable, Sendable {
        /// リポジトリの最上位（bare リポジトリはそのフォルダ）。並べ替え済み。
        public var repositories: [String]
        /// 中を読めなかった監視フォルダと、その理由。
        public var unreadableFolders: [String: String]
    }

    /// 監視フォルダ（それ自体がリポジトリの中ならその最上位、そうでなければ 1 段下のリポジトリ）と、
    /// 状態を読んだことのあるリポジトリ（`known`）を合わせ、重ねずに並べる。bare リポジトリも含める（使えない理由を出すため）。
    /// - Parameters:
    ///   - watchedFolders: 正規化済みの絶対パス。
    ///   - known: 正規化済みのリポジトリの最上位。
    public static func collect(watchedFolders: [String], known: [String], fileManager: FileManager = .default) -> Result {
        var found = Set(known)
        var unreadable: [String: String] = [:]
        for folder in watchedFolders {
            if let root = RepositoryLocator.findRoot(for: folder) {
                found.insert(root)
                continue
            }
            if isBareRepository(folder, fileManager: fileManager) {
                found.insert(folder)
                continue
            }
            let children: [String]
            do {
                children = try fileManager.contentsOfDirectory(atPath: folder)
            } catch {
                unreadable[folder] = error.localizedDescription
                continue
            }
            for name in children where !name.hasPrefix(".") {
                let child = (folder as NSString).appendingPathComponent(name)
                if fileManager.fileExists(atPath: child + "/.git") || isBareRepository(child, fileManager: fileManager) {
                    found.insert(child)
                }
            }
        }
        return Result(repositories: found.sorted(), unreadableFolders: unreadable)
    }

    /// git がリポジトリの本体（`.git` の中身）とみなす形か（`HEAD` のファイルと `objects`・`refs` のフォルダがある）。
    static func isBareRepository(_ path: String, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path + "/HEAD", isDirectory: &isDirectory), !isDirectory.boolValue else {
            return false
        }
        for name in ["objects", "refs"] {
            guard fileManager.fileExists(atPath: path + "/" + name, isDirectory: &isDirectory), isDirectory.boolValue else {
                return false
            }
        }
        return true
    }
}
