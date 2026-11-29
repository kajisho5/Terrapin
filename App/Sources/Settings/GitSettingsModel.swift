import AppKit
import Observation
import TerrapinCore

/// 設定画面「Git」タブの状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class GitSettingsModel {
    /// いま使っている git（手動の指定、なければ自動検出）。
    private(set) var effectivePath: String?
    /// 手動の指定を使わないときに選ばれる git。
    private(set) var detectedPath: String?
    private(set) var pathChecked = false
    /// 場所の入力欄。保存するのは「適用」を押したときだけ。
    var pathInput: String = Preferences.gitPath ?? ""
    private(set) var pathProblem: String?

    private(set) var version: GitVersion?
    private(set) var versionError: String?
    private(set) var lfsText: String?
    private(set) var lfsAvailable = false

    /// 利用者の設定（global）の入力欄。
    var form = GitUserSettingsForm()
    /// 最後に読んだ設定。画面に出していない項目も含む。保存のときの土台になる。
    private(set) var loadedSettings: GitCommonSettings?
    private(set) var settingsError: String?
    private(set) var saveMessage: String?
    private(set) var isSaving = false
    private(set) var isLoading = false

    private let onPreferencesChanged: () -> Void
    private var loadGeneration = 0
    private var cachedEnvironment: [String: String]?

    init(onPreferencesChanged: @escaping () -> Void) {
        self.onPreferencesChanged = onPreferencesChanged
    }

    /// git の設定はどのフォルダで実行してもよいので、ホームで実行する。
    private var home: String { NSHomeDirectory() }

    var hasChanges: Bool {
        guard let loaded = loadedSettings else { return false }
        return form.hasChanges(from: loaded)
    }

    var formProblem: String? { form.problem() }

    var versionNotice: String? {
        guard let version, !version.isSupported else { return nil }
        return SettingsSupport.unsupportedVersionNotice
    }

    // MARK: - 読み込み

    @MainActor
    func reload() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        let userPath = Preferences.gitPath
        let located = await Task.detached(priority: .utility) { () -> [String?] in
            let locator = GitBinaryLocator()
            return [locator.locate(userPath: userPath), locator.locate()]
        }.value
        guard generation == loadGeneration else { return }
        effectivePath = located[0]
        detectedPath = located[1]
        pathChecked = true
        version = nil
        versionError = nil
        lfsText = nil
        lfsAvailable = false
        settingsError = nil

        guard let gitPath = located[0] else {
            isLoading = false
            return
        }
        let environment = await gitEnvironment()
        guard generation == loadGeneration else { return }
        let runner = GitRunner(gitPath: gitPath, environment: environment)
        let config = GitConfigService(runner: runner)

        do {
            let found = try await config.gitVersion(in: home)
            guard generation == loadGeneration else { return }
            version = found
        } catch {
            guard generation == loadGeneration else { return }
            versionError = Self.describe(error)
        }

        do {
            let availability = try await LFSService(runner: runner, root: home).availability()
            guard generation == loadGeneration else { return }
            switch availability {
            case .available(let text):
                lfsAvailable = true
                lfsText = text
            case .unavailable:
                lfsAvailable = false
                lfsText = "使えません（Git LFS が入っていないか、動きません）"
            }
        } catch {
            guard generation == loadGeneration else { return }
            lfsAvailable = false
            lfsText = "確認できませんでした: \(Self.describe(error))"
        }

        do {
            let dirty = hasChanges
            let settings = try await config.commonSettings(target: .global, in: home)
            guard generation == loadGeneration else { return }
            loadedSettings = settings
            // 入力の途中の内容は、読み直しで消さない。
            if !dirty { form = GitUserSettingsForm(from: settings) }
        } catch {
            guard generation == loadGeneration else { return }
            settingsError = "設定を読めませんでした: \(Self.describe(error))"
        }
        isLoading = false
    }

    /// 常駐サービスから起動されたときは PATH が最小限なので、ログインシェルの PATH を引き継ぐ（初回だけ調べる）。
    @MainActor
    private func gitEnvironment() async -> [String: String] {
        if let cachedEnvironment { return cachedEnvironment }
        let captured = await LoginEnvironment.capture()
        let environment = LoginEnvironment.merge(current: ProcessInfo.processInfo.environment, captured: captured)
        cachedEnvironment = environment
        return environment
    }

    // MARK: - git の場所

    /// 入力欄の場所を検査し、使えるときだけ保存する。
    @MainActor
    func applyPath() async {
        let check = SettingsSupport.checkGitPath(pathInput)
        if let problem = check.problem {
            pathProblem = problem
            return
        }
        pathProblem = nil
        Preferences.gitPath = check.savedPath
        pathInput = check.savedPath ?? ""
        onPreferencesChanged()
        await reload()
    }

    @MainActor
    func chooseGitFile() async {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "選ぶ"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pathInput = url.path
        await applyPath()
    }

    @MainActor
    func resetPathToAutomatic() async {
        pathInput = ""
        pathProblem = nil
        Preferences.gitPath = nil
        onPreferencesChanged()
        await reload()
    }

    // MARK: - 利用者の設定

    /// 変更した項目だけを書き換えて、global の設定へ保存する。
    @MainActor
    func saveSettings() async {
        guard let base = loadedSettings, let gitPath = effectivePath else { return }
        if let problem = form.problem() {
            saveMessage = problem
            return
        }
        isSaving = true
        saveMessage = nil
        defer { isSaving = false }
        let runner = GitRunner(gitPath: gitPath, environment: await gitEnvironment())
        let config = GitConfigService(runner: runner)
        do {
            // 読み込み後に別の場所で global が書き換えられていても上書きしないよう、保存の直前に読み直す。
            // 画面で変えた項目（読み込んだ値と違う項目）だけを、読み直した値に重ねて書く。
            let fresh = try await config.commonSettings(target: .global, in: home)
            let updated = Self.edits(of: form, since: base).applied(to: fresh)
            try await config.apply(updated, target: .global, in: home)
            let reread = try await config.commonSettings(target: .global, in: home)
            loadedSettings = reread
            form = GitUserSettingsForm(from: reread)
            saveMessage = "保存しました。"
        } catch {
            saveMessage = "保存できませんでした: \(Self.describe(error))"
        }
    }

    /// `form` のうち、`base` を読んだときの入力欄から変えた項目だけを `base` から写した入力欄を返す。
    /// これを読み直した設定に `applied(to:)` で重ねると、変えていない項目は読み直した値のまま残る。
    static func edits(of form: GitUserSettingsForm, since base: GitCommonSettings) -> GitUserSettingsForm {
        let original = GitUserSettingsForm(from: base)
        var result = original
        if form.userName != original.userName { result.userName = form.userName }
        if form.userEmail != original.userEmail { result.userEmail = form.userEmail }
        if form.defaultBranch != original.defaultBranch { result.defaultBranch = form.defaultBranch }
        if form.pullRebase != original.pullRebase { result.pullRebase = form.pullRebase }
        if form.autoCRLF != original.autoCRLF { result.autoCRLF = form.autoCRLF }
        return result
    }

    /// 入力を読み込み直した値に戻す。
    func revertForm() {
        guard let loaded = loadedSettings else { return }
        form = GitUserSettingsForm(from: loaded)
        saveMessage = nil
    }

    static func describe(_ error: Error) -> String {
        if let git = error as? GitError {
            return git.stderr.isEmpty ? "git の実行に失敗しました（終了コード \(git.exitCode)）。" : git.stderr
        }
        return String(describing: error)
    }
}
