import Foundation

/// Commit 画面の拡張（ハンク単位のステージ、コミットのオプション）で、git を呼ぶ前に分かる誤り。
public enum CommitExtrasError: Error, Equatable, Sendable {
    /// ハンクが 1 つも選ばれていない。
    case noHunksSelected
    /// 存在しないハンクの番号が指定された。
    case hunkOutOfRange(Int)
    /// ハンク単位で扱えない種類の差分（バイナリ、リネーム）。
    case unsupportedFileKind(FileDiff.Kind)
    /// 新規・削除のファイルは、ハンクを全部選ぶ必要がある（git の差分では 1 つのハンクにまとまる）。
    case partialSelectionOfWholeFileChange
    /// UTF-8 として読めない行が含まれていて、元のバイト列を再現できない。値はファイルのパス。
    case undecodableText(String)
    /// ファイルの種類（モード）を確かめられなかった。値はファイルのパス。
    case fileModeUnknown(String)
    /// 作者の指定が「名前 <メール>」の形でない。
    case invalidAuthor(String)
    /// 署名の鍵の指定が使えない形（空、改行入りなど）。
    case invalidSigningKey(String)
    /// 索引に何も入っていない（マージの途中でもない）ので、コミットするものがない。
    case nothingStaged
}

/// ハンクのパッチをどちら向きに当てるか。
public enum HunkPatchDirection: Equatable, Sendable {
    /// 差分の旧側に当てる。未ステージの差分（索引と作業ツリーの差）から選んで、索引に入れるとき。
    case stage
    /// 差分の新側から逆向きに外す。ステージ済みの差分（HEAD と索引の差）から選んで、索引から外すとき。
    case unstage
}

/// 選んだハンクだけを含むパッチを組み立てる（`git apply --cached` に渡すもの）。
public enum HunkPatch {
    /// - Parameters:
    ///   - file: `DiffService` が返した 1 ファイル分の差分。`.stage` なら未ステージの差分か未追跡ファイルの差分、
    ///     `.unstage` ならステージ済みの差分。
    ///   - hunks: 選んだハンクの添字（`file.hunks` の位置）。
    ///   - direction: 当てる向き。選ばなかったハンクの分だけ、反対側の行番号をずらす。
    ///   - mode: 新規・削除のファイルの種類（`100644`、`100755`、`120000`）。それ以外では使わない。
    /// - Returns: パッチの中身（UTF-8）。
    public static func make(
        file: FileDiff, hunks selected: Set<Int>, direction: HunkPatchDirection, mode: String? = nil
    ) throws -> Data {
        guard !selected.isEmpty else { throw CommitExtrasError.noHunksSelected }
        if let bad = selected.sorted().first(where: { $0 < 0 || $0 >= file.hunks.count }) {
            throw CommitExtrasError.hunkOutOfRange(bad)
        }
        switch file.kind {
        case .binary, .renamed:
            throw CommitExtrasError.unsupportedFileKind(file.kind)
        case .added, .deleted:
            guard selected.count == file.hunks.count else { throw CommitExtrasError.partialSelectionOfWholeFileChange }
        case .modified:
            break
        }
        let path = file.path
        for index in selected {
            if file.hunks[index].lines.contains(where: { $0.text.contains("\u{FFFD}") }) {
                throw CommitExtrasError.undecodableText(path)
            }
        }

        var lines: [String] = []
        let oldPath = file.oldPath ?? path
        let newPath = file.newPath ?? path
        lines.append("diff --git \(quoted(oldPath, prefix: "a/")) \(quoted(newPath, prefix: "b/"))")
        switch file.kind {
        case .added:
            guard let mode, isValidMode(mode) else { throw CommitExtrasError.fileModeUnknown(path) }
            lines.append("new file mode \(mode)")
            lines.append("--- /dev/null")
            lines.append("+++ " + fileLine(newPath, prefix: "b/"))
        case .deleted:
            guard let mode, isValidMode(mode) else { throw CommitExtrasError.fileModeUnknown(path) }
            lines.append("deleted file mode \(mode)")
            lines.append("--- " + fileLine(oldPath, prefix: "a/"))
            lines.append("+++ /dev/null")
        default:
            lines.append("--- " + fileLine(oldPath, prefix: "a/"))
            lines.append("+++ " + fileLine(newPath, prefix: "b/"))
        }

        // 選ばなかったハンクが増減させた行数。反対側の開始行をこの分ずらす。
        var skippedDelta = 0
        for (index, hunk) in file.hunks.enumerated() {
            guard selected.contains(index) else {
                skippedDelta += hunk.newCount - hunk.oldCount
                continue
            }
            var oldStart = hunk.oldStart
            var newStart = hunk.newStart
            switch direction {
            case .stage: newStart -= skippedDelta
            case .unstage: oldStart += skippedDelta
            }
            lines.append(hunkHeader(
                oldStart: oldStart, oldCount: hunk.oldCount, newStart: newStart, newCount: hunk.newCount,
                heading: hunk.heading
            ))
            for line in hunk.lines {
                let marker: String
                switch line.kind {
                case .context: marker = " "
                case .added: marker = "+"
                case .deleted: marker = "-"
                }
                lines.append(marker + line.text)
                // 文面は git も読まない（先頭の `\` だけを見る）。git の英語の文面に合わせる。
                if line.noNewlineAtEnd { lines.append("\\ No newline at end of file") }
            }
        }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    /// `@@ -旧開始,旧行数 +新開始,新行数 @@ 見出し`。行数が 1 のときは git と同じく省く。
    static func hunkHeader(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, heading: String) -> String {
        func range(_ start: Int, _ count: Int) -> String { count == 1 ? String(start) : "\(start),\(count)" }
        let head = "@@ -\(range(oldStart, oldCount)) +\(range(newStart, newCount)) @@"
        return heading.isEmpty ? head : head + " " + heading
    }

    /// `---` / `+++` 行のパス。git と同じく、パスに空白があれば行末にタブを付ける
    /// （パッチを読む側が、行末の空白をパスの一部と取り違えないための印）。
    static func fileLine(_ path: String, prefix: String) -> String {
        quoted(path, prefix: prefix) + (path.contains(" ") ? "\t" : "")
    }

    /// git の `core.quotepath=false` のときと同じ引用。`"`・`\`・制御文字を含むパスだけを `"..."` で囲む。
    /// 日本語などの ASCII 以外の文字はそのまま残す。
    static func quoted(_ path: String, prefix: String) -> String {
        let bytes = Array((prefix + path).utf8)
        let needsQuote = bytes.contains { $0 < 0x20 || $0 == 0x7F || $0 == UInt8(ascii: "\"") || $0 == UInt8(ascii: "\\") }
        guard needsQuote else { return prefix + path }
        var result: [UInt8] = [UInt8(ascii: "\"")]
        for byte in bytes {
            switch byte {
            case 0x07: result += Array("\\a".utf8)
            case 0x08: result += Array("\\b".utf8)
            case 0x09: result += Array("\\t".utf8)
            case 0x0A: result += Array("\\n".utf8)
            case 0x0B: result += Array("\\v".utf8)
            case 0x0C: result += Array("\\f".utf8)
            case 0x0D: result += Array("\\r".utf8)
            case UInt8(ascii: "\""): result += Array("\\\"".utf8)
            case UInt8(ascii: "\\"): result += Array("\\\\".utf8)
            case let value where value < 0x20 || value == 0x7F:
                result += Array(("\\" + String(format: "%03o", Int(value))).utf8)
            default:
                result.append(byte)
            }
        }
        result.append(UInt8(ascii: "\""))
        return String(decoding: result, as: UTF8.self)
    }

    static func isValidMode(_ mode: String) -> Bool {
        ["100644", "100755", "120000"].contains(mode)
    }
}

/// コミットのオプション。
public struct CommitOptions: Equatable, Sendable {
    /// 末尾に `Signed-off-by:` を付ける（`--signoff`）。
    public var signOff: Bool
    /// GPG / SSH で署名する（`-S`）。どちらを使うかは利用者の git の設定（`gpg.format`）に従う。
    public var sign: Bool
    /// 署名に使う鍵。nil なら git の設定（`user.signingKey`）に従う。
    public var signingKey: String?
    /// 作者（`名前 <メール>`）。nil なら git の設定どおり。
    public var author: String?
    /// 作者の日時。nil なら今。
    public var authorDate: Date?
    /// 作者の日時を書くときの時間帯。nil ならこの端末の時間帯。
    public var authorTimeZone: TimeZone?
    /// 変更のないコミットを許す（`--allow-empty`）。
    public var allowEmpty: Bool
    /// pre-commit・commit-msg フックを飛ばす（`--no-verify`）。
    public var noVerify: Bool

    public init(
        signOff: Bool = false, sign: Bool = false, signingKey: String? = nil, author: String? = nil,
        authorDate: Date? = nil, authorTimeZone: TimeZone? = nil, allowEmpty: Bool = false, noVerify: Bool = false
    ) {
        self.signOff = signOff
        self.sign = sign
        self.signingKey = signingKey
        self.author = author
        self.authorDate = authorDate
        self.authorTimeZone = authorTimeZone
        self.allowEmpty = allowEmpty
        self.noVerify = noVerify
    }

    /// `git commit` に足す引数。
    /// - Throws: 作者や鍵の指定が使えない形のとき `CommitExtrasError`。
    public func arguments() throws -> [String] {
        var result: [String] = []
        if signOff { result.append("--signoff") }
        if sign {
            if let signingKey {
                let key = signingKey.trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty, !key.contains(where: { $0.isNewline || $0 == "\0" }) else {
                    throw CommitExtrasError.invalidSigningKey(signingKey)
                }
                // `-S` と鍵は 1 つの引数にする（離すと、鍵が別の引数として読まれる）。
                result.append("-S" + key)
            } else {
                result.append("-S")
            }
        }
        if let author {
            result.append("--author=" + (try Self.validatedAuthor(author)))
        }
        if let authorDate {
            result.append("--date=" + Self.formatDate(authorDate, timeZone: authorTimeZone ?? .current))
        }
        if allowEmpty { result.append("--allow-empty") }
        if noVerify { result.append("--no-verify") }
        return result
    }

    /// `名前 <メール>` の形か確かめる。形が違うと git は「過去のコミットの作者を探す言葉」として扱ってしまうため、ここで断る。
    static func validatedAuthor(_ text: String) throws -> String {
        let value = text.trimmingCharacters(in: .whitespaces)
        guard !value.contains(where: { $0.isNewline || $0 == "\0" }), value.hasSuffix(">"),
              let open = value.lastIndex(of: "<") else {
            throw CommitExtrasError.invalidAuthor(text)
        }
        let name = value[..<open].trimmingCharacters(in: .whitespaces)
        let email = value[value.index(after: open)..<value.index(before: value.endIndex)]
        guard !name.isEmpty, !name.contains("<"), !name.contains(">"), !email.contains("<"), !email.contains(">") else {
            throw CommitExtrasError.invalidAuthor(text)
        }
        return "\(name) <\(email)>"
    }

    /// git の `iso` 表記（`2026-11-29 14:15:00 +0900`）。git が必ず読める形。
    static func formatDate(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let offset = timeZone.secondsFromGMT(for: date)
        let sign = offset < 0 ? "-" : "+"
        let minutes = abs(offset) / 60
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let time = String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        let zone = String(format: "%02d%02d", minutes / 60, minutes % 60)
        return day + " " + time + " " + sign + zone
    }
}

extension RepositoryOperations {
    // MARK: - ハンク単位のステージ

    /// 未ステージの差分のうち、選んだハンクだけを索引に入れる。残りは作業ツリーに残る。
    /// - Parameters:
    ///   - file: `DiffService.unstagedDiff(root:)` の 1 件、または未追跡ファイルの `DiffService.untrackedDiff(root:path:)`。
    ///   - hunks: 選んだハンクの添字。
    public func stageHunks(of file: FileDiff, hunks: Set<Int>) async throws {
        var mode: String?
        switch file.kind {
        case .added: mode = try workingTreeMode(file.path)
        case .deleted: mode = try await indexMode(file.path)
        default: break
        }
        let patch = try HunkPatch.make(file: file, hunks: hunks, direction: .stage, mode: mode)
        try await applyToIndex(patch, reverse: false)
    }

    /// ステージ済みの差分のうち、選んだハンクだけを索引から外す。作業ツリーは変えない。
    /// - Parameters:
    ///   - file: `DiffService.stagedDiff(root:)` の 1 件。
    ///   - hunks: 選んだハンクの添字。
    public func unstageHunks(of file: FileDiff, hunks: Set<Int>) async throws {
        var mode: String?
        switch file.kind {
        case .added: mode = try await indexMode(file.path)
        case .deleted: mode = try await headMode(file.path)
        default: break
        }
        let patch = try HunkPatch.make(file: file, hunks: hunks, direction: .unstage, mode: mode)
        try await applyToIndex(patch, reverse: true)
    }

    private func applyToIndex(_ patch: Data, reverse: Bool) async throws {
        // 利用者の設定（apply.whitespace=error など）で、行末の空白を理由に断られないようにする。
        var arguments = ["apply", "--cached", "--recount", "--whitespace=nowarn"]
        if reverse { arguments.append("--reverse") }
        arguments.append("-")
        try await runner.run(arguments, in: root, standardInput: patch)
    }

    /// 作業ツリーのファイルの種類。
    private func workingTreeMode(_ path: String) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: root + "/" + path)
        if attributes[.type] as? FileAttributeType == .typeSymbolicLink { return "120000" }
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
        return permissions & 0o100 != 0 ? "100755" : "100644"
    }

    /// 索引に入っているファイルの種類。
    private func indexMode(_ path: String) async throws -> String {
        let result = try await runner.run(
            ["--literal-pathspecs", "ls-files", "-s", "-z", "--", path], in: root, readOnly: true
        )
        // `<mode> <hash> <stage>\t<path>\0`
        let text = String(decoding: result.stdout, as: UTF8.self)
        guard let mode = text.split(separator: " ").first.map(String.init), HunkPatch.isValidMode(mode) else {
            throw CommitExtrasError.fileModeUnknown(path)
        }
        return mode
    }

    /// 直前のコミットに入っているファイルの種類。
    private func headMode(_ path: String) async throws -> String {
        let result = try await runner.run(
            ["--literal-pathspecs", "ls-tree", "-z", "HEAD", "--", path], in: root, readOnly: true
        )
        // `<mode> <type> <hash>\t<path>\0`
        let text = String(decoding: result.stdout, as: UTF8.self)
        guard let mode = text.split(separator: " ").first.map(String.init), HunkPatch.isValidMode(mode) else {
            throw CommitExtrasError.fileModeUnknown(path)
        }
        return mode
    }

    // MARK: - オプションつきのコミット

    /// `commit(message:paths:amend:)` にオプションを足したもの。`paths` に指定したものだけをコミットする。
    ///
    /// - `options.allowEmpty` が true なら、`paths` が空でも（変更なしの）コミットを作れる。
    /// - マージの途中では git が一部だけのコミットを受け付けないため失敗する。そのときは `commitStaged` を使う。
    /// - Returns: できたコミットのハッシュ。
    @discardableResult
    public func commit(message: String, paths: [String], amend: Bool = false, options: CommitOptions) async throws -> String {
        let selected = try extrasNormalized(paths)
        if selected.isEmpty && !amend && !options.allowEmpty { throw RepositoryOperationError.noPathsSelected }
        let extra = try options.arguments()

        if !selected.isEmpty {
            // 未追跡のものが選ばれていたら、先に追加する（`commit --only` は未追跡のものを含められない）。
            let chosen = Set(selected)
            let status = try await runner.run(["status", "--porcelain=v2", "-z", "-uall"], in: root, readOnly: true)
            let untracked = try StatusParser.parse(status.stdout).entries
                .filter { $0.state == .untracked && !Self.selections(covering: $0.path, in: chosen).isEmpty }
                .map(\.path)
            if !untracked.isEmpty {
                try await runner.run(
                    ["--literal-pathspecs", "add", "--pathspec-from-file=-", "--pathspec-file-nul"], in: root,
                    standardInput: Self.nulSeparated(untracked)
                )
            }
        }

        let messageFile = try TemporaryFile.write(Data(message.utf8))
        defer { try? FileManager.default.removeItem(at: messageFile) }
        let arguments = Self.commitArguments(messageFile: messageFile.path, amend: amend, only: true, options: extra)
        if selected.isEmpty {
            try await runner.run(arguments, in: root)
        } else {
            try await runner.run(
                ["--literal-pathspecs"] + arguments + ["--pathspec-from-file=-", "--pathspec-file-nul"], in: root,
                standardInput: Self.nulSeparated(selected)
            )
        }
        return try await headHash(after: arguments)
    }

    /// 索引に入っているものをそのままコミットする（パスを指定しない `git commit`）。
    ///
    /// ハンク単位でステージしたものをコミットするときや、マージ・cherry-pick の競合を解決したあとに使う。
    /// - Throws: 索引に何も無く、Amend でも変更なしのコミットの許可でもなく、マージの途中でもないとき
    ///   `CommitExtrasError.nothingStaged`（git はこのとき理由を標準出力にしか出さないため、先に調べる）。
    /// - Returns: できたコミットのハッシュ。
    @discardableResult
    public func commitStaged(message: String, amend: Bool = false, options: CommitOptions = CommitOptions()) async throws -> String {
        let extra = try options.arguments()
        if !amend && !options.allowEmpty {
            let staged = try await hasStagedChanges()
            if !staged {
                let merging = try await isMerging()
                if !merging { throw CommitExtrasError.nothingStaged }
            }
        }
        let messageFile = try TemporaryFile.write(Data(message.utf8))
        defer { try? FileManager.default.removeItem(at: messageFile) }
        let arguments = Self.commitArguments(messageFile: messageFile.path, amend: amend, only: false, options: extra)
        try await runner.run(arguments, in: root)
        return try await headHash(after: arguments)
    }

    /// `git commit` の引数。`only` は「指定したパスだけ」（`--only`）。
    static func commitArguments(messageFile: String, amend: Bool, only: Bool, options: [String]) -> [String] {
        var arguments = ["commit"]
        if only { arguments.append("--only") }
        arguments += ["-F", messageFile]
        if amend { arguments.append("--amend") }
        return arguments + options
    }

    /// 索引と HEAD に差があるか（最初のコミットの前は、索引が空でないか）。
    private func hasStagedChanges() async throws -> Bool {
        do {
            try await runner.run(["diff", "--cached", "--quiet", "--no-ext-diff"], in: root, readOnly: true)
            return false
        } catch let error as GitError where error.exitCode == 1 {
            return true   // 差があると終了コード 1
        }
    }

    /// マージの途中か（MERGE_HEAD がある）。
    private func isMerging() async throws -> Bool {
        do {
            try await runner.run(["rev-parse", "--quiet", "--verify", "MERGE_HEAD"], in: root, readOnly: true)
            return true
        } catch let error as GitError where error.exitCode == 1 {
            return false
        }
    }

    private func headHash(after arguments: [String]) async throws -> String {
        let result = try await runner.run(["rev-parse", "--verify", "HEAD^{commit}"], in: root, readOnly: true)
        let hash = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hash.isEmpty else { throw GitError(arguments: arguments, exitCode: 0, stderr: tr("HEAD を確認できない")) }
        return hash
    }

    /// `commit(message:paths:amend:)` と同じ、パスのそろえ方（最上位からの相対、NFC、末尾の `/` なし）。
    private func extrasNormalized(_ paths: [String]) throws -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for original in paths {
            var path = original.precomposedStringWithCanonicalMapping
            if path.hasPrefix(root + "/") { path = String(path.dropFirst(root.count + 1)) }
            while path.hasSuffix("/") { path.removeLast() }
            guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0") else {
                throw RepositoryOperationError.invalidArgument(original)
            }
            if seen.insert(path).inserted { result.append(path) }
        }
        return result
    }

    private static func nulSeparated(_ paths: [String]) -> Data {
        var data = Data()
        for path in paths {
            data.append(Data(path.utf8))
            data.append(0)
        }
        return data
    }
}
