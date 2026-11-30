import Foundation

// 部分クローン（`--filter=blob:none`）と、履歴を浅く取る Clone（`--depth`）。Issue #82。
//
// 確かめた事実（git の公式の文書・ソースと、git 2.43.0 での実行）:
// - `git clone --filter=<指定>` は部分クローンにする。`--filter=blob:none` は、ファイルの中身（blob）を
//   git が必要とするまで省く（git-clone の `--filter`）。チェックアウトに要る分は Clone のときに取る。
//   `--filter` は 2.17.0 の builtin/clone.c からあり、受け取ったものの確かめ方が 2.19.0 で直った（RelNotes/2.19.0）。
// - `git clone --depth <数>` は、履歴をその数のコミットで切った浅い複製を作る。`--no-single-branch` を付けなければ
//   `--single-branch`（既定のブランチだけ）になる（git-clone の `--depth`）。0 以下は「depth 0 is not a positive number」で断られる。
// - リモートが `uploadpack.allowFilter` を有効にしていないと、`--filter` は
//   「warning: filtering not recognized by server, ignoring」と出て無視され、全部を取る（終了コードは 0）。
//   このときも `remote.origin.promisor=true` と `remote.origin.partialclonefilter` は設定に書かれ、パックにも `.promisor` の
//   印が付くので、設定や印からは「実際に省かれたか」を見分けられない。省かれたものがあるかは
//   `git rev-list --objects --missing=print` の `?` で始まる行で分かる（この読み方は取りに行かない）。
// - `file://` でない手元のパスからの Clone では、`--depth` も `--filter` も
//   「--depth is ignored in local clones; use file:// instead.」と出て無視される（builtin/clone.c）。
// - 部分クローンでは、足りない中身が要るたびに git が自分でリモートから取る。git 2.43.0 で確かめた範囲では、
//   blame、`log -S`・`-G`、`log --numstat`・`--stat`、`show`・`diff`（差分の本文と行数）、`cat-file`、`ls-tree -l`、
//   `grep`、`archive`、`checkout` が取りに行く。`log`（一覧）、`--name-status`、`status`、`ls-tree`（大きさ無し）は取りに行かない。
//
// 根拠:
// - https://git-scm.com/docs/git-clone （`--filter`、`--depth`）
// - https://git-scm.com/docs/partial-clone
// - https://git-scm.com/docs/git-config#Documentation/git-config.txt-uploadpackallowFilter
// - https://github.com/git/git/blob/v2.17.0/builtin/clone.c 、 https://github.com/git/git/blob/v2.43.0/builtin/clone.c
// - https://github.com/git/git/blob/v2.19.0/Documentation/RelNotes/2.19.0.txt

/// Clone の取り方の指定。
public struct CloneOptions: Equatable, Sendable {
    /// ファイルの中身を、必要になるまで省く（`--filter=blob:none`）。
    public var omitsBlobs: Bool
    /// 履歴をこの数のコミットで切る（`--depth`）。nil は全部。
    public var depth: Int?

    public init(omitsBlobs: Bool = false, depth: Int? = nil) {
        self.omitsBlobs = omitsBlobs
        self.depth = depth
    }

    /// `git clone` の、`--` より前に足す引数。
    /// - Throws: `depth` が 1 未満なら `RepositoryOperationError.invalidArgument`（git は実行しない）。
    public func arguments() throws -> [String] {
        var result: [String] = []
        if omitsBlobs { result.append("--filter=blob:none") }
        if let depth {
            guard depth >= 1 else { throw RepositoryOperationError.invalidArgument(String(depth)) }
            result.append("--depth=\(depth)")
        }
        return result
    }

    /// 画面で入力されたコミット数を読む。1 以上の整数（ASCII の数字だけ）でなければ nil。
    public static func depth(fromText text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, value.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(value), number >= 1 else {
            return nil
        }
        return number
    }
}

/// リポジトリが部分クローンか・浅い複製か。
public struct PartialCloneState: Equatable, Sendable {
    /// 「足りないものを後で取る相手」として設定されているリモートの名前（`remote.<名前>.promisor`）。
    public let promisorRemotes: [String]
    /// 省き方の指定（`remote.<名前>.partialclonefilter`。例: `blob:none`）。無ければ nil。
    public let filter: String?
    /// 履歴が途中で切れた浅い複製か。
    public let isShallow: Bool

    public init(promisorRemotes: [String], filter: String?, isShallow: Bool) {
        self.promisorRemotes = promisorRemotes
        self.filter = filter
        self.isShallow = isShallow
    }

    /// 部分クローンの設定があるか（足りない中身を、読むときにリモートから取りに行くことがある）。
    public var isPartial: Bool { !promisorRemotes.isEmpty }

    /// Blame・履歴の画面に出す案内。部分クローンでなければ nil。
    public var readingNotice: String? {
        guard isPartial else { return nil }
        return tr("このリポジトリは部分クローンです。差分の表示・Blame・変更内容の検索では、足りないファイルの中身をリモートから取るため、通信が起きて時間がかかることがあります。")
    }
}

/// 部分クローンと浅い複製の状態を読む。どれも読むだけで、リモートへは取りに行かない。
public struct PartialCloneService: Sendable {
    /// 読む設定の名前（正規表現。`git config --get-regexp` は節と変数の名前を小文字にして比べる）。
    /// `extensions.partialclone` は、リモートごとの設定になる前の古い書き方。
    static let keyPattern = #"^(remote\..+\.(promisor|partialclonefilter)|extensions\.partialclone)$"#
    static let configArguments = ["config", "-z", "--get-regexp", keyPattern]
    static let shallowArguments = ["rev-parse", "--is-shallow-repository"]
    static let headExistsArguments = ["rev-parse", "--verify", "-q", "HEAD^{commit}"]
    /// 省かれたものを探す範囲（HEAD から数えたコミットの数）の既定。大きなリポジトリでも待たせないための上限。
    public static let defaultCommitLimit = 200

    private let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    public func state(root: String) async throws -> PartialCloneState {
        let entries: [(key: String, value: String)]
        do {
            let result = try await runner.run(Self.configArguments, in: root, readOnly: true)
            entries = Self.parseEntries(result.stdout)
        } catch let error as GitError where error.exitCode == 1 {
            // 合う設定が 1 つも無いとき、git config --get-regexp は終了コード 1 で何も出さない。
            entries = []
        }
        let shallow = try await runner.run(Self.shallowArguments, in: root, readOnly: true)
        return Self.state(entries: entries, isShallow: ToolsSupport.trimmed(shallow.stdout) == "true")
    }

    /// 省かれた（手元に無い）ものが、HEAD から `commitLimit` 個のコミットの範囲にあるか。
    /// コミットがまだ無いリポジトリでは false。
    public func hasOmittedObjects(root: String, commitLimit: Int = defaultCommitLimit) async throws -> Bool {
        do {
            try await runner.run(Self.headExistsArguments, in: root, readOnly: true)
        } catch let error as GitError where error.exitCode == 1 {
            // HEAD がまだコミットを指していない（空のリポジトリ）。
            return false
        }
        let result = try await runner.run(Self.missingObjectsArguments(commitLimit: commitLimit), in: root, readOnly: true)
        return Self.containsMissingObject(result.stdout)
    }

    static func missingObjectsArguments(commitLimit: Int) -> [String] {
        ["rev-list", "--objects", "--missing=print", "--max-count=\(max(1, commitLimit))", "HEAD"]
    }

    /// `git rev-list --missing=print` の出力に、手元に無いもの（`?` で始まる行）があるか。
    static func containsMissingObject(_ data: Data) -> Bool {
        data.split(separator: UInt8(ascii: "\n")).contains { $0.first == UInt8(ascii: "?") }
    }

    /// `git config -z --get-regexp` の出力（1 件は 名前 改行 値 NUL）を読む。
    static func parseEntries(_ data: Data) -> [(key: String, value: String)] {
        RepositoryConfigGuard.parseEntries(data, scoped: false).map { ($0.key, $0.value) }
    }

    static func state(entries: [(key: String, value: String)], isShallow: Bool) -> PartialCloneState {
        // 同じ名前の設定は後に書かれたものが効く。
        var promisor: [String: Bool] = [:]
        var filters: [String: String] = [:]
        var order: [String] = []
        var legacy: String?
        for entry in entries {
            if entry.key == "extensions.partialclone" {
                legacy = entry.value.isEmpty ? nil : entry.value
                continue
            }
            guard entry.key.hasPrefix("remote.") else { continue }
            let rest = entry.key.dropFirst("remote.".count)
            if rest.hasSuffix(".promisor") {
                let name = String(rest.dropLast(".promisor".count))
                if promisor[name] == nil { order.append(name) }
                promisor[name] = isTrue(entry.value)
            } else if rest.hasSuffix(".partialclonefilter") {
                filters[String(rest.dropLast(".partialclonefilter".count))] = entry.value
            }
        }
        var remotes = order.filter { promisor[$0] == true }
        if let legacy, !remotes.contains(legacy) { remotes.append(legacy) }
        let filter = remotes.compactMap { filters[$0] }.first { !$0.isEmpty }
        return PartialCloneState(promisorRemotes: remotes, filter: filter, isShallow: isShallow)
    }

    /// git の真偽値の読み方（値なし・true・yes・on・0 以外の数は真）。
    static func isTrue(_ value: String) -> Bool {
        let text = value.trimmingCharacters(in: .whitespaces).lowercased()
        switch text {
        case "", "true", "yes", "on": return true
        case "false", "no", "off": return false
        default: return (Int(text) ?? 0) != 0
        }
    }
}

/// Clone のあとで確かめた、指定が効いたかどうか。
public struct CloneOutcome: Equatable, Sendable {
    /// 浅い複製になったか。
    public let isShallow: Bool
    /// 省かれたファイルの中身があるか（調べた範囲で）。
    public let hasOmittedObjects: Bool

    public init(isShallow: Bool, hasOmittedObjects: Bool) {
        self.isShallow = isShallow
        self.hasOmittedObjects = hasOmittedObjects
    }

    /// 指定したのに効かなかったことの案内（効いていれば空）。
    public func notes(for options: CloneOptions) -> [String] {
        var result: [String] = []
        // コミット 1 つだけの浅い複製には、省けるもの（過去のファイルの中身）がもともと無い。
        let nothingToOmit = options.depth == 1 && isShallow
        if options.omitsBlobs && !hasOmittedObjects && !nothingToOmit {
            result.append(tr("省かれたファイルの中身は見つかりませんでした。リモートが --filter に対応していない（git の出力に warning が出ます）、ローカルのパスからの Clone、省く対象が無い、のどれかです。"))
        }
        if options.depth != nil && !isShallow {
            result.append(tr("履歴は全部取られました。指定した数より履歴が短いか、ローカルのパスからの Clone で --depth が無視されたためです。"))
        }
        return result
    }
}
