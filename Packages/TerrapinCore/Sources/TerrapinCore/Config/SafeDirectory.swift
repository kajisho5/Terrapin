import Foundation
import TerrapinIPC

// フォルダの持ち主が今の利用者と違うとき、git は操作を断る（safe.directory。Issue #80）。
//
// 確かめた事実（git の公式のソースと文書）:
// - 断るときの文面は setup.c にある。2.36〜2.37 は「unsafe repository ('<パス>' is owned by someone else)」、
//   2.38 からは「detected dubious ownership in repository at '<パス>'」。どちらも最後の行は
//   「<タブ>git config --global --add safe.directory <引用符つきのパス>」で、パスは quote.c の `sq_quote_buf_pretty` で
//   引用される（英数字と `+,-./:=@_^` だけならそのまま。それ以外は '…' で囲み、' は '\''、! は '\!' にする）。
// - 文面は訳される（po/）が、訳のあるどの言語でも最後のコマンドの行はそのまま残っている（2.43.0 の de・fr・es・zh_CN・zh_TW で確かめた。
//   ko・it・ru・pt_PT はこの文が未訳で英語のまま出る。日本語の訳は git 本体に無い）。そこで、訳される説明の文ではなく、
//   このコマンドの行で見分ける（git の表示の言語によらない）。
// - `safe.directory` は「保護された設定」（system・global・command の範囲）に書いたものだけが効く。リポジトリの設定に書いても効かない。
//   値 `*` はすべてのフォルダで確認をやめる指定、`<フォルダ>/*` はその下のすべて。
// - テストでは環境変数 `GIT_TEST_ASSUME_DIFFERENT_OWNER=1` で、持ち主が違うものとして扱わせられる（setup.c の
//   `ensure_valid_ownership`、公式のテスト t/t0033-safe-directory.sh。2.36.0 からある）。
//
// 根拠:
// - https://git-scm.com/docs/git-config#Documentation/git-config.txt-safedirectory
// - https://github.com/git/git/blob/v2.43.0/setup.c （`GIT_DIR_INVALID_OWNERSHIP` の die、`ensure_valid_ownership`）
// - https://github.com/git/git/blob/v2.36.0/setup.c （古い文面）
// - https://github.com/git/git/blob/v2.43.0/quote.c （`sq_quote_buf_pretty`）
// - https://github.com/git/git/blob/v2.43.0/t/t0033-safe-directory.sh

/// git が「持ち主が違う」と断ったフォルダ。
public struct DubiousOwnership: Equatable, Sendable {
    /// git が `safe.directory` に足すよう案内したパス（リポジトリの最上位。git が比べるときの書き方のまま）。
    public let path: String

    public init(path: String) {
        self.path = path
    }
}

/// `safe.directory` に足せない値だったときのエラー（git は実行していない）。
public enum SafeDirectoryError: Error, Equatable, Sendable {
    /// 1 つのフォルダの絶対パスではない（空、相対パス、`*`、`…/*`、改行を含む、など）。
    case notASingleDirectory(String)
    /// git が案内したパスで確かめ直したら、同じパスが案内されなかった（足さない）。
    case unconfirmedPath(String)
}

public enum SafeDirectory {
    /// git が案内に出すコマンドの、パスより前の部分。
    static let commandPrefix = "git config --global --add safe.directory "

    /// git の標準エラーが「持ち主が違う」の断りなら、案内されたパスを返す。そうでなければ nil。
    ///
    /// コマンドの行がちょうど 1 つのときだけ受け取る。git は文面の 1 行目にフォルダのパスをそのまま出すので、
    /// 名前に改行とコマンドの形の文字を入れたフォルダは、偽のコマンドの行を文面に混ぜられる。そのときはコマンドの行が
    /// 2 つ以上になる（1 行目の中と、引用されたパスの中）ので、見分けられたことにしない（別のフォルダを足させないため）。
    public static func detect(standardError: String) -> DubiousOwnership? {
        let commands = standardError.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix(commandPrefix) }
        guard commands.count == 1, let command = commands.first else { return nil }
        guard let path = unquote(String(command.dropFirst(commandPrefix.count))), isSingleDirectory(path) else { return nil }
        return DubiousOwnership(path: path)
    }

    /// 失敗が「持ち主が違う」の断りなら、案内されたパスを返す。
    public static func detect(_ error: Error) -> DubiousOwnership? {
        guard let git = error as? GitError else { return nil }
        return detect(standardError: git.stderr)
    }

    /// git が引用符なしで出す文字（quote.c の `sq_quote_buf_pretty`: 英数字と `+,-./:=@_^`）。
    private static let unquotedPunctuation = Set("+,-./:=@_^".unicodeScalars)

    /// git の `sq_quote_buf_pretty` で引用されたパスを元に戻す。形が合わなければ nil。
    static func unquote(_ text: String) -> String? {
        guard text.hasPrefix("'") else {
            // 引用符なしで出るのは、決まった文字だけでできたパス。それ以外の文字があれば、git が作った行ではない。
            let plain = text.unicodeScalars.allSatisfy { scalar in
                scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || unquotedPunctuation.contains(scalar))
            }
            return text.isEmpty || !plain ? nil : text
        }
        var result = ""
        var rest = Substring(text).dropFirst()
        while true {
            guard let close = rest.firstIndex(of: "'") else { return nil }
            result += rest[rest.startIndex..<close]
            rest = rest[rest.index(after: close)...]
            if rest.isEmpty { return result }
            // 続きは `\'` か `\!` のあとに、もう一度 `'`。
            guard rest.first == "\\" else { return nil }
            rest = rest.dropFirst()
            guard let escaped = rest.first, escaped == "'" || escaped == "!" else { return nil }
            result.append(escaped)
            rest = rest.dropFirst()
            guard rest.first == "'" else { return nil }
            rest = rest.dropFirst()
        }
    }

    /// 1 つのフォルダだけを指す絶対パスか。`*`（すべて）と `…/*`（その下のすべて）は認めない。
    public static func isSingleDirectory(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.contains(where: \.isNewline), !path.contains("\0") else { return false }
        return path != "/*" && !path.hasSuffix("/*")
    }

    /// 利用者がターミナルで実行できる形のコマンド（パスはシェルの 1 語になるよう引用する）。
    public static func commandText(path: String) -> String {
        commandPrefix + HistoryOperations.shellQuoted(path)
    }

    /// エラーの表示に足す、理由と直し方の案内。
    public static func adviceText(for problem: DubiousOwnership) -> String {
        tr("このフォルダの持ち主が今の利用者と違うため、git が操作を断りました（safe.directory）。")
            + "\n" + tr("持ち主の違うリポジトリは、開いただけでプログラムを動かす設定を仕込めます。中身を信頼できるときだけ、次のコマンドでこのフォルダを例外に足してください。")
            + "\n" + commandText(path: problem.path)
            + "\n" + tr("Finder の Terrapin のメニューの「\(MenuModel.trustFolderTitle)」からも足せます。")
    }

    /// 画面に出すエラーの文に、「持ち主が違う」の断りなら案内を足す。そうでなければそのまま返す。
    public static func appendingAdvice(to text: String, error: GitError) -> String {
        guard let problem = detect(standardError: error.stderr) else { return text }
        return text.trimmingCharacters(in: .newlines) + "\n\n" + adviceText(for: problem)
    }

    /// 足す前の確認に出す説明。
    public static func confirmationText(for problem: DubiousOwnership) -> String {
        tr("このフォルダの持ち主は、今の利用者と違います。git は、持ち主の違うリポジトリを開きません。リポジトリの設定やフックに、開いただけで動くプログラムを仕込めるためです。")
            + "\n\n" + tr("中身を信頼できるときだけ足してください。足すのはこのフォルダ 1 つだけで、利用者の設定（global）に次の値を書きます。")
            + "\n" + "safe.directory = " + problem.path
            + "\n\n" + tr("取り消すには、ターミナルで次を実行します。")
            + "\n" + "git config --global --unset-all --fixed-value safe.directory " + HistoryOperations.shellQuoted(problem.path)
    }
}

/// 「持ち主が違う」の断りを確かめ、利用者が決めたときだけ `safe.directory` に足す。
public struct SafeDirectoryService: Sendable {
    public enum AddResult: Equatable, Sendable {
        case added
        /// 同じ値がすでに利用者の設定にあった（書き足していない）。
        case alreadyListed
    }

    private let runner: GitRunner

    public init(runner: GitRunner) {
        self.runner = runner
    }

    /// そのフォルダで git が「持ち主が違う」と断るかを確かめる。断らなければ nil。
    ///
    /// 読むだけの `git rev-parse --git-dir` を、表示を英語に固定して動かす（`LC_ALL=C`）。
    /// リポジトリの外・git を起動できないなど、ほかの理由の失敗は nil にせず投げる。
    /// 案内されたパスが `directory` と違う（中のフォルダから確かめた）ときは、そのパスでも確かめ直し、
    /// 同じパスが案内されることを見る（git が見つけたリポジトリの最上位そのものだけを返すため）。
    /// - Throws: 確かめ直して同じパスにならなければ `SafeDirectoryError.unconfirmedPath`。
    public func check(directory: String) async throws -> DubiousOwnership? {
        guard let problem = try await probe(directory: directory) else { return nil }
        if problem.path != directory {
            let confirmed = try await probe(directory: problem.path)
            guard confirmed == problem else { throw SafeDirectoryError.unconfirmedPath(problem.path) }
        }
        return problem
    }

    private func probe(directory: String) async throws -> DubiousOwnership? {
        do {
            try await ToolsSupport.englishRunner(from: runner).run(["rev-parse", "--git-dir"], in: directory, readOnly: true)
            return nil
        } catch let error as GitError {
            guard let problem = SafeDirectory.detect(standardError: error.stderr) else { throw error }
            return problem
        }
    }

    /// 利用者の設定（global）の `safe.directory` に、そのフォルダ 1 つを足す。
    ///
    /// **利用者が確認したあとにだけ呼ぶこと。** 自動では呼ばない（安全のための確認を外す設定なので）。
    /// - Throws: `*` や `…/*`、絶対パスでない値は `SafeDirectoryError`（git は実行しない）。
    @discardableResult
    public func add(path: String) async throws -> AddResult {
        guard SafeDirectory.isSingleDirectory(path) else { throw SafeDirectoryError.notASingleDirectory(path) }
        if try await globalValues().contains(path) { return .alreadyListed }
        // 持ち主の違うフォルダの中では動かさない（global の設定の読み書きにリポジトリは要らない）。
        // macOS の git は、`core.precomposeunicode` が真だと引数の文字を合成済みの形（NFC）に直してから受け取る。
        // 濁点つきのかなやアクセントつきの文字を含むフォルダは、ディスクの上では分解した形（NFD）のことがあり、
        // 直された値は git が比べるパスとバイトが合わず、足しても断られたままになる。ここだけは直させずに、そのまま書く。
        try await runner.run(
            ["-c", "core.precomposeunicode=false", "config", "--global", "--add", "safe.directory", path],
            in: Self.neutralDirectory
        )
        return .added
    }

    /// 利用者の設定（global）にある `safe.directory` の値。
    public func globalValues() async throws -> [String] {
        do {
            let result = try await runner.run(
                ["config", "--global", "--null", "--get-all", "safe.directory"], in: Self.neutralDirectory, readOnly: true
            )
            return result.stdout.split(separator: 0, omittingEmptySubsequences: false).dropLast()
                .map { String(decoding: $0, as: UTF8.self) }
        } catch let error as GitError where error.exitCode == 1 {
            // 値が 1 つも無いとき、git config --get-all は終了コード 1 で何も出さない。
            return []
        }
    }

    /// global の設定を読み書きするときに git を動かす場所（どのリポジトリの中でもない場所）。
    static let neutralDirectory = "/"
}
