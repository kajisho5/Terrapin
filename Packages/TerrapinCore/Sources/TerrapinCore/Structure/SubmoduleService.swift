import Foundation

/// 構造に関する操作（サブモジュール・ワークツリー・Git LFS）で、git の外側の理由で失敗したとき。
public enum StructureError: Error, Equatable, Sendable {
    /// 名前の分からないサブモジュールの `.git/modules` を片付けようとした。
    case submoduleNameUnknown(path: String)
    /// 片付け先として安全と確かめられないパス。
    case unsafeModulesPath(String)
    /// 取得対象のパスに、git lfs が区切りとして扱う `,` が含まれている。
    case unsupportedPath(String)
    /// 想定した形でない出力が返ってきた。
    case unexpectedOutput(String)
}

/// サブモジュールの一覧と操作。
public struct SubmoduleService: Sendable {
    public let runner: GitRunner
    /// 親リポジトリの最上位（正規化済みの絶対パス）。
    public let root: String
    /// すべての git 実行の、サブコマンドの前に付ける引数。
    /// 製品では空。テストでローカルパスのサブモジュールを使うときに `-c protocol.file.allow=always` を渡す。
    public let extraGitArguments: [String]

    public init(runner: GitRunner, root: String, extraGitArguments: [String] = []) {
        self.runner = runner
        self.root = root
        self.extraGitArguments = extraGitArguments
    }

    @discardableResult
    private func git(_ arguments: [String], readOnly: Bool = false) async throws -> GitCommandResult {
        try await runner.run(extraGitArguments + arguments, in: root, readOnly: readOnly)
    }

    // MARK: 一覧

    /// 直下のサブモジュールの一覧（入れ子の中は含めない）。
    public func list() async throws -> [Submodule] {
        let gitlinks = SubmoduleParser.parseGitlinks(try await git(["ls-files", "-s", "-z"], readOnly: true).stdout)
        if gitlinks.isEmpty { return [] }
        let configs = try await readConfigs()
        let statusText = String(decoding: try await git(["submodule", "status"], readOnly: true).stdout, as: UTF8.self)
        let workStates = try SubmoduleParser.parseWorkStates(
            try await git(["status", "--porcelain=v2", "-z", "-unormal"], readOnly: true).stdout
        )
        return SubmoduleParser.assemble(
            status: try SubmoduleParser.parseStatus(statusText), configs: configs, gitlinks: gitlinks, workStates: workStates
        )
    }

    private func readConfigs() async throws -> [SubmoduleConfig] {
        // `.gitmodules` が無いときは `git config -f` が失敗するので、先に有無を確かめる。
        guard FileManager.default.fileExists(atPath: root + "/.gitmodules") else { return [] }
        let result = try await git(["config", "-f", ".gitmodules", "--list", "-z"], readOnly: true)
        return SubmoduleParser.parseGitmodules(result.stdout)
    }

    // MARK: 操作

    /// 追加する。`.gitmodules` と索引に反映されるが、コミットはしない。
    public func add(url: String, path: String, branch: String? = nil, name: String? = nil) async throws {
        var arguments = ["submodule", "add"]
        if let branch { arguments += ["-b", branch] }
        if let name { arguments += ["--name", name] }
        arguments += ["--", url, path]
        try await git(arguments)
    }

    /// 更新する。`paths` が空なら全部。
    /// - Parameters:
    ///   - initialize: 未初期化のものを初期化して取得する（`--init`）。
    ///   - recursive: 入れ子のサブモジュールも対象にする。
    ///   - remote: 記録されたコミットでなく、リモートの追跡ブランチの最新へ進める（`--remote`）。
    public func update(
        paths: [String] = [], initialize: Bool = false, recursive: Bool = false, remote: Bool = false
    ) async throws {
        var arguments = ["submodule", "update"]
        if initialize { arguments.append("--init") }
        if recursive { arguments.append("--recursive") }
        if remote { arguments.append("--remote") }
        if !paths.isEmpty { arguments += ["--"] + paths }
        try await git(arguments)
    }

    /// `.gitmodules` の URL を `.git/config` と各サブモジュールの設定へ反映する。
    public func sync(paths: [String] = [], recursive: Bool = false) async throws {
        var arguments = ["submodule", "sync"]
        if recursive { arguments.append("--recursive") }
        if !paths.isEmpty { arguments += ["--"] + paths }
        try await git(arguments)
    }

    /// 取り除く（`deinit` のあと `git rm`）。コミットはしない。
    /// - Parameters:
    ///   - force: 中に変更があっても捨てる。
    ///   - removeModulesDirectory: `.git/modules` 以下に残る本体も消す。
    public func remove(path: String, force: Bool = false, removeModulesDirectory: Bool = false) async throws {
        // `git rm` で `.gitmodules` の項目が消えるので、名前は先に調べる。
        var modulesPath: String?
        if removeModulesDirectory {
            guard let name = try await readConfigs().first(where: { $0.path == path })?.name, !name.isEmpty else {
                throw StructureError.submoduleNameUnknown(path: path)
            }
            modulesPath = try await resolveModulesPath(name: name)
        }
        try await git(["submodule", "deinit"] + (force ? ["--force"] : []) + ["--", path])
        try await git(["rm"] + (force ? ["--force"] : []) + ["--", path])
        if let modulesPath, FileManager.default.fileExists(atPath: modulesPath) {
            try FileManager.default.removeItem(atPath: modulesPath)
        }
    }

    /// `.git/modules/<名前>` の絶対パス。ワークツリーでも正しい場所を指すよう、git に聞く。
    private func resolveModulesPath(name: String) async throws -> String {
        let result = try await git(["rev-parse", "--git-path", "modules/" + name], readOnly: true)
        let printed = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
        let absolute = printed.hasPrefix("/") ? printed : root + "/" + printed
        // 消す先が「modules」フォルダの下であることを確かめる（名前が `..` を含むなどの事故を防ぐ）。
        let components = absolute.split(separator: "/")
        guard let index = components.lastIndex(of: "modules"), index < components.count - 1,
              !components.contains("..") else {
            throw StructureError.unsafeModulesPath(absolute)
        }
        return absolute
    }
}
