import Foundation

// 定期的な手入れ（`git maintenance`）に、利用者が選んだリポジトリを登録する・外す。Issue #91。
//
// 確かめた事実（git の公式の文書・ソース・テストと、git 2.43.0 での実行）:
// - `git maintenance register`: 利用者の設定（global）の `maintenance.repo` にそのリポジトリのパスを足す（複数の値を持つ設定）。
//   あわせて、そのリポジトリの設定に `maintenance.auto=false`（コマンドのあとの自動の手入れを止める）を書き、
//   `maintenance.strategy` がどこにも無ければ `incremental` を書く。この 2 つは `unregister` しても残る。
// - `incremental` の予定: commit-graph と prefetch が 1 時間ごと、loose-objects と incremental-repack が毎日、
//   pack-refs が毎週。gc はしない。prefetch は、登録されたすべてのリモートに `git fetch` をする（通信）。
//   `maintenance.prefetch.enabled=false` を書いておくと、予定の実行でも prefetch は動かない
//   （builtin/gc.c の `initialize_task_config` と `maintenance_run_tasks`。2.43.0 で `GIT_TRACE` を見て確かめた）。
// - `git maintenance start`: `register` と同じ設定をしたうえで、裏で定期的に動かす仕組みに登録する。
//   macOS では launchd。`~/Library/LaunchAgents/` に `org.git-scm.git.hourly.plist`・`daily`・`weekly` の 3 つを書き、
//   `launchctl bootout gui/<利用者の番号> <plist>`（前のものを外す）と `launchctl bootstrap gui/<利用者の番号> <plist>` を実行する。
//   plist は `<git の実行用フォルダ>/git --exec-path=… for-each-repo --config=maintenance.repo maintenance run --schedule=<頻度>` を動かす
//   （`start` を実行した git がそのまま使われ、登録したすべてのリポジトリをまとめて手入れする）。
// - `git maintenance stop`: launchd の登録を外して 3 つの plist を消す。`maintenance.repo` の一覧はそのまま。
//   頻度ごとに `launchctl bootout` を実行してから plist を消す（builtin/gc.c の `launchctl_remove_plist`）。ただし 3 つを `||` でつないでいるので、
//   bootout が 1 つ失敗すると（読み込まれていない plist の bootout は失敗する）、その plist を消したところで止まり、失敗で終わる。
//   launchctl を実行できないときは、消す前に「failed to start launchctl」で止まる（`launchctl_boot_plist` の `die`）。
// - `start` は頻度の順（hourly → daily → weekly）に、plist を書く → bootout（失敗は無視）→ bootstrap を行う。
//   bootstrap に失敗するとその場で止まり、書いた plist を片づけない（`launchctl_schedule_plist` の `die`。2.36.0・2.43.0・master で同じ）。
//   つまり失敗のあとに残るのは「読み込まれた plist が 0〜2 個」と「読み込まれていない plist が 1 個」。
// - `git maintenance unregister`: `maintenance.repo` からそのリポジトリを消すだけ。裏の仕組み（launchd）は止めない。
//   登録されていないと「repository '…' is not registered」で終了コード 128（`--force` は 2.39 から。ここでは使わない）。
// - `start`・`stop` は、リポジトリの中で実行する必要がある（予定を書き換える間の鍵をリポジトリの中に作るため。RelNotes/2.30.0）。
// - 2.38 までの `register` は、パスを引数にして子の `git config --global --add maintenance.repo <パス>` を呼ぶ。
//   2.39 からは設定ファイルへ直接書く。どちらも、パスは git が自分で求めたもの（引数で渡したものではない）。
// - テストでは環境変数 `GIT_TEST_MAINT_SCHEDULER="launchctl:<代わりのコマンド>"` で、launchctl の代わりのコマンドを
//   呼ばせられる（builtin/gc.c の `get_schedule_cmd`、公式のテスト t/t7900-maintenance.sh。2.36.0 にもある）。
//   plist は `$HOME/Library/LaunchAgents/` に書かれるので、テストでは `HOME` も一時フォルダにする。
//
// 根拠:
// - https://git-scm.com/docs/git-maintenance
// - https://git-scm.com/docs/git-config#Documentation/git-config.txt-maintenanceauto
// - https://github.com/git/git/blob/v2.43.0/builtin/gc.c 、 https://github.com/git/git/blob/v2.36.0/builtin/gc.c
// - https://github.com/git/git/blob/v2.43.0/t/t7900-maintenance.sh
// - https://github.com/git/git/blob/v2.31.0/Documentation/RelNotes/2.31.0.txt

/// 登録のときにリポジトリの設定（local）に書かれる値。
public enum MaintenanceLocalSetting: String, CaseIterable, Sendable {
    case auto = "maintenance.auto"
    case strategy = "maintenance.strategy"
    case prefetchEnabled = "maintenance.prefetch.enabled"

    /// 登録が書く値（`auto`・`strategy` は git が、`prefetchEnabled` は Terrapin が書く）。
    public var registeredValue: String {
        switch self {
        case .auto: return "false"
        case .strategy: return "incremental"
        case .prefetchEnabled: return "false"
        }
    }
}

/// リポジトリ 1 つぶんの、定期的な手入れの状態。
public struct MaintenanceStatus: Equatable, Sendable {
    public let root: String
    /// git が `maintenance.repo` に書くパス（作業ツリーの最上位。bare では git のフォルダ）。
    public let path: String
    /// 利用者の設定（global）の `maintenance.repo` に入っているか。
    public let isRegistered: Bool
    /// 効いている `maintenance.strategy`（無ければ nil）。
    public let strategy: String?
    /// 効いている `maintenance.prefetch.enabled`（無ければ nil）。
    public let prefetchEnabled: Bool?

    public init(root: String, path: String, isRegistered: Bool, strategy: String?, prefetchEnabled: Bool?) {
        self.root = root
        self.path = path
        self.isRegistered = isRegistered
        self.strategy = strategy
        self.prefetchEnabled = prefetchEnabled
    }

    /// 予定の実行で、裏での取得（prefetch。通信）が動くか。
    /// 設定があればその値。無ければ、`incremental` のときだけ動く。
    public var prefetchRuns: Bool {
        prefetchEnabled ?? (strategy?.lowercased() == "incremental")
    }
}

/// macOS で `git maintenance start` が launchd に登録するもの。
public enum MaintenanceScheduler {
    /// 実行の頻度。頻度ごとに plist が 1 つある。
    public static let frequencies = ["hourly", "daily", "weekly"]

    /// plist の置き場所。`home` は git に渡す環境変数 `HOME`（git は `~/Library/LaunchAgents/` と書いて `HOME` から求める）。
    public static func launchAgentsDirectory(home: String) -> String {
        (home as NSString).appendingPathComponent("Library/LaunchAgents")
    }

    public static func plistName(frequency: String) -> String {
        "org.git-scm.git.\(frequency).plist"
    }

    public static func plistPaths(home: String) -> [String] {
        let directory = launchAgentsDirectory(home: home)
        return frequencies.map { (directory as NSString).appendingPathComponent(plistName(frequency: $0)) }
    }

    /// 置かれている plist のパス。ファイルがあるかどうかだけを見る（launchd に読み込まれているかは見ない）。
    public static func installedPlists(home: String) -> [String] {
        plistPaths(home: home).filter { FileManager.default.fileExists(atPath: $0) }
    }
}

/// 登録の失敗。git のメッセージと、元に戻せずに残ったものを持つ。
public struct MaintenanceError: Error, Equatable, Sendable, CustomStringConvertible {
    public let detail: String
    /// 失敗のあと元に戻そうとして、戻せなかったリポジトリの設定の名前（戻せたら空）。
    public let leftoverSettings: [String]
    /// 失敗した登録が書き、片づけられずに残った plist のパス（片づけられたら空）。Issue #104。
    public let leftoverPlists: [String]

    public init(detail: String, leftoverSettings: [String], leftoverPlists: [String] = []) {
        self.detail = detail
        self.leftoverSettings = leftoverSettings
        self.leftoverPlists = leftoverPlists
    }

    public var description: String {
        let leftover = leftoverSettings + leftoverPlists
        guard !leftover.isEmpty else { return detail }
        return detail + "\n" + tr("（元に戻せなかったもの: \(leftover.joined(separator: ", "))）")
    }
}

/// 状態の読み取りと、登録する・外す・止める。書き込みは呼び出し側で順番待ち（`RepositoryQueue.write`）を通すこと。
/// **どれも利用者が確認したあとにだけ呼ぶこと。** 自動では登録しない。
public struct MaintenanceService: Sendable {
    static let registeredArguments = ["config", "--global", "--null", "--get-all", "maintenance.repo"]
    static let bareArguments = ["rev-parse", "--is-bare-repository"]
    static let topLevelArguments = ["rev-parse", "--show-toplevel"]
    static let gitDirectoryArguments = ["rev-parse", "--absolute-git-dir"]
    static let settingsPattern = #"^maintenance\.(auto|strategy|prefetch\.enabled)$"#
    /// すべての範囲の値（後ろほど優先）。
    static let effectiveSettingsArguments = ["config", "-z", "--get-regexp", settingsPattern]
    /// このリポジトリの設定（local）にある値だけ。
    static let localSettingsArguments = ["config", "--local", "-z", "--get-regexp", settingsPattern]
    static let disablePrefetchArguments = [
        "config", "--local", MaintenanceLocalSetting.prefetchEnabled.rawValue, MaintenanceLocalSetting.prefetchEnabled.registeredValue,
    ]
    static let unregisterArguments = ["maintenance", "unregister"]
    static let stopArguments = ["maintenance", "stop"]

    /// `git maintenance start` の引数。`scheduler` を指定しなければ git が OS に合わせて選ぶ（macOS では launchctl）。
    static func startArguments(scheduler: String?) -> [String] {
        ["maintenance", "start"] + (scheduler.map { ["--scheduler=" + $0] } ?? [])
    }

    static func unsetArguments(_ setting: MaintenanceLocalSetting) -> [String] {
        ["config", "--local", "--unset-all", setting.rawValue]
    }

    public let runner: GitRunner
    /// 裏で動かす仕組みの指定（`--scheduler`）。nil は git に任せる。テストが launchctl を名指しするためのもの。
    private let scheduler: String?

    public init(runner: GitRunner, scheduler: String? = nil) {
        self.runner = runner
        self.scheduler = scheduler
    }

    /// git が plist の置き場所を求めるときの `HOME`（実行役が git に渡す環境変数。無ければ利用者のホーム）。
    var home: String {
        runner.baseEnvironment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
    }

    // MARK: - 読み取り

    /// 利用者の設定（global）の `maintenance.repo` にあるパス。`directory` は存在するフォルダならどこでもよい。
    public func registeredPaths(in directory: String) async throws -> [String] {
        do {
            let result = try await runner.run(Self.registeredArguments, in: directory, readOnly: true)
            return result.stdout.split(separator: 0, omittingEmptySubsequences: false).dropLast()
                .map { String(decoding: $0, as: UTF8.self) }
        } catch let error as GitError where error.exitCode == 1 {
            // 値が 1 つも無いとき、git config --get-all は終了コード 1 で何も出さない。
            return []
        }
    }

    /// リポジトリ 1 つの状態を読む。
    /// - Parameter registered: `registeredPaths(in:)` の結果（利用者ごとに 1 回でよい）。
    public func status(root: String, registered: [String]) async throws -> MaintenanceStatus {
        let path = try await maintenancePath(root: root)
        let settings = try await settings(Self.effectiveSettingsArguments, root: root)
        return MaintenanceStatus(
            root: root, path: path,
            // 文字の合成の形（NFC・NFD）だけが違うパスも同じとみなす（Swift の文字列の比較は正準等価）。
            isRegistered: registered.contains(path),
            strategy: settings[.strategy],
            prefetchEnabled: settings[.prefetchEnabled].map(PartialCloneService.isTrue)
        )
    }

    /// git が `maintenance.repo` に書くパス（builtin/gc.c の `get_maintpath`: 作業ツリーがあればその最上位、無ければ git のフォルダ）。
    func maintenancePath(root: String) async throws -> String {
        let isBare = try await gitLine(Self.bareArguments, root: root) == "true"
        return try await gitLine(isBare ? Self.gitDirectoryArguments : Self.topLevelArguments, root: root)
    }

    /// `git config -z --get-regexp` の出力から、名前ごとに最後の値（効く値）を取り出す。
    static func parseSettings(_ data: Data) -> [MaintenanceLocalSetting: String] {
        var result: [MaintenanceLocalSetting: String] = [:]
        for entry in RepositoryConfigGuard.parseEntries(data, scoped: false) {
            guard let setting = MaintenanceLocalSetting(rawValue: entry.key) else { continue }
            result[setting] = entry.value
        }
        return result
    }

    private func settings(_ arguments: [String], root: String) async throws -> [MaintenanceLocalSetting: String] {
        do {
            return Self.parseSettings(try await runner.run(arguments, in: root, readOnly: true).stdout)
        } catch let error as GitError where error.exitCode == 1 {
            // 合う設定が 1 つも無いとき、git config --get-regexp は終了コード 1 で何も出さない。
            return [:]
        }
    }

    private func gitLine(_ arguments: [String], root: String) async throws -> String {
        let result = try await runner.run(arguments, in: root, readOnly: true)
        // パスの末尾の改行だけを落とす（名前の前後の空白は残す）。
        var text = String(decoding: result.stdout, as: UTF8.self)
        if text.hasSuffix("\n") { text.removeLast() }
        return text
    }

    // MARK: - 登録する・外す・止める

    /// 定期的な手入れに登録し、裏で動かす仕組み（macOS では launchd）にも登録する（`git maintenance start`）。
    ///
    /// 裏での取得（prefetch。通信）は動かさない: `maintenance.prefetch.enabled` がどこにも無ければ、
    /// 先にこのリポジトリの設定へ `false` を書く（利用者が自分で決めた値があれば、それを変えない）。
    /// - Returns: この登録で、リポジトリの設定（local）に新しく増えた値。外すときに `unregister(root:restoring:)` へ渡すと元に戻せる。
    /// - Throws: `MaintenanceError`（git が失敗したとき。途中まで書いた設定と一覧は、元に戻してから投げる。
    ///   登録の前に plist が 1 つも無かったときは、git が書いた plist も片づける。前からあった plist には触らない）。
    @discardableResult
    public func register(root: String) async throws -> [MaintenanceLocalSetting] {
        let before = try await settings(Self.localSettingsArguments, root: root)
        let effective = try await settings(Self.effectiveSettingsArguments, root: root)
        let path = try await maintenancePath(root: root)
        let wasRegistered = try await registeredPaths(in: root).contains(path)
        // 前から plist があるとき（ほかのリポジトリやターミナルでの登録）は、失敗しても plist に触らない。
        let hadPlists = !MaintenanceScheduler.installedPlists(home: home).isEmpty
        do {
            if effective[.prefetchEnabled] == nil {
                try await runner.run(Self.disablePrefetchArguments, in: root)
            }
            try await runner.run(Self.startArguments(scheduler: scheduler), in: root)
        } catch let error as GitError {
            // `start` は、一覧と設定を書いたあとで裏の仕組みへの登録に失敗することがある。書かれたものを外してから知らせる。
            let leftover = await rollBack(root: root, path: path, before: before, wasRegistered: wasRegistered)
            let plists = hadPlists ? [] : await removeLeftoverPlists(root: root)
            throw MaintenanceError(detail: Self.detail(of: error), leftoverSettings: leftover, leftoverPlists: plists)
        }
        let after = try await settings(Self.localSettingsArguments, root: root)
        return MaintenanceLocalSetting.allCases.filter { before[$0] == nil && after[$0] != nil }
    }

    /// 失敗した登録が書いたものを外す。外せなかったもの（確かめられなかったものも含む）の名前を返す。
    private func rollBack(
        root: String, path: String, before: [MaintenanceLocalSetting: String], wasRegistered: Bool
    ) async -> [String] {
        var leftover: [String] = []
        if !wasRegistered {
            do {
                if try await registeredPaths(in: root).contains(path) {
                    try await runner.run(Self.unregisterArguments, in: root)
                }
            } catch {
                leftover.append("maintenance.repo")
            }
        }
        let added: [MaintenanceLocalSetting]
        do {
            let after = try await settings(Self.localSettingsArguments, root: root)
            added = MaintenanceLocalSetting.allCases.filter { before[$0] == nil && after[$0] != nil }
        } catch {
            return leftover + MaintenanceLocalSetting.allCases.filter { before[$0] == nil }.map(\.rawValue)
        }
        for setting in added {
            do {
                try await runner.run(Self.unsetArguments(setting), in: root)
            } catch {
                leftover.append(setting.rawValue)
            }
        }
        return leftover
    }

    /// 失敗した登録が残した plist を片づける。片づけられずに残った plist のパスを返す。
    /// **登録の前に plist が 1 つも無かったときにだけ呼ぶこと**（残っているのは、失敗した `start` が書いたものだけ）。
    ///
    /// まず `git maintenance stop` を実行する。失敗の前に launchd へ読み込まれた plist があれば、これで外れる
    /// （ファイルを消すだけでは、読み込まれた登録がログアウトまで残る）。
    /// `stop` は、読み込まれていない plist に出会うと失敗で終わり、launchctl を実行できなければ消す前に止まるので、
    /// 終了コードでは片づいたかどうかが分からない。結果はファイルの有無で確かめ、残ったファイルは
    /// git が書く 3 つの名前に限って消す（残るのは、launchd に読み込めなかったもの）。
    private func removeLeftoverPlists(root: String) async -> [String] {
        guard !MaintenanceScheduler.installedPlists(home: home).isEmpty else { return [] }
        do {
            try await runner.run(Self.stopArguments, in: root)
        } catch {
            // 上に書いたとおり、ここでの失敗は「片づけられなかった」を意味しない。下でファイルを確かめる。
        }
        var leftover: [String] = []
        for plist in MaintenanceScheduler.installedPlists(home: home) {
            do {
                try FileManager.default.removeItem(atPath: plist)
            } catch {
                leftover.append(plist)
            }
        }
        return leftover
    }

    /// 登録を外す（`git maintenance unregister`）。裏で動かす仕組み（launchd）は止めない。
    ///
    /// - Parameter settings: 登録のときに増えた、リポジトリの設定（`register(root:)` の戻り値）。
    ///   値が登録のときのままなら消す。利用者があとで変えた値は残す。
    public func unregister(root: String, restoring settings: [MaintenanceLocalSetting]) async throws {
        do {
            try await runner.run(Self.unregisterArguments, in: root)
        } catch let error as GitError {
            throw MaintenanceError(detail: Self.detail(of: error), leftoverSettings: [])
        }
        let current = try await self.settings(Self.localSettingsArguments, root: root)
        for setting in settings where current[setting]?.lowercased() == setting.registeredValue {
            try await runner.run(Self.unsetArguments(setting), in: root)
        }
    }

    /// 裏で動かす仕組みを止める（`git maintenance stop`）。macOS では launchd の登録を外して plist を消す。
    /// `maintenance.repo` の一覧は変えない。git の決まりで、リポジトリの中（`root`）で実行する。
    public func stopScheduler(in root: String) async throws {
        do {
            try await runner.run(Self.stopArguments, in: root)
        } catch let error as GitError {
            throw MaintenanceError(detail: Self.detail(of: error), leftoverSettings: [])
        }
    }

    private static func detail(of error: GitError) -> String {
        let text = error.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? String(describing: error) : text
    }
}
