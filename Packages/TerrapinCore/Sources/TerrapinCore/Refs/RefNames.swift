import Foundation

/// 名前を付けるものの種類（検証の規則が少しずつ違う）。
public enum RefNameKind: Equatable, Sendable {
    case branch
    case tag
    case remote
}

/// 参照の名前として使えない理由。`message` は画面にそのまま出す説明。
public enum RefNameProblem: Equatable, Sendable {
    case empty
    case whitespace
    case controlCharacter
    case forbiddenCharacter(Character)
    case startsWithDash
    case onlyAt
    case atBrace
    case doubleDot
    case slashAtEdge
    case doubleSlash
    case componentStartsWithDot
    case endsWithLock
    case endsWithDot
    case reserved(String)
    case alreadyExists(String)
    /// 大文字・小文字だけが違う名前がある（macOS の標準のファイルシステムでは同じ名前として扱われる）。
    case differsOnlyInCase(String)
    /// `feature` と `feature/cart` のように、片方がもう片方の「フォルダ」になってしまう。
    case conflictsWith(String)

    public var message: String {
        switch self {
        case .empty: return tr("名前を入力してください。")
        case .whitespace: return tr("空白は使えません。")
        case .controlCharacter: return tr("制御文字は使えません。")
        case .forbiddenCharacter(let character): return tr("「\(character)」は使えません（~ ^ : ? * [ \\ は使えません）。")
        case .startsWithDash: return tr("「-」で始まる名前は使えません。")
        case .onlyAt: return tr("「@」だけの名前は使えません。")
        case .atBrace: return tr("「@{」は使えません。")
        case .doubleDot: return tr("「..」は使えません。")
        case .slashAtEdge: return tr("「/」で始まる名前、「/」で終わる名前は使えません。")
        case .doubleSlash: return tr("「//」は使えません。")
        case .componentStartsWithDot: return tr("「.」で始まる名前（「/」で区切った各部分も含む）は使えません。")
        case .endsWithLock: return tr("「.lock」で終わる名前（「/」で区切った各部分も含む）は使えません。")
        case .endsWithDot: return tr("「.」で終わる名前は使えません。")
        case .reserved(let name): return tr("「\(name)」は git が使う名前なので使えません。")
        case .alreadyExists(let name): return tr("「\(name)」は既にあります。")
        case .differsOnlyInCase(let name): return tr("大文字・小文字だけが違う「\(name)」が既にあります。")
        case .conflictsWith(let name): return tr("既にある「\(name)」とぶつかります（片方がもう片方の「/」の手前と同じ名前です）。")
        }
    }
}

/// 参照の名前の検証。git の `check-ref-format` の主な規則と、既にある名前との重複を調べる。
public enum RefNameValidator {
    static let forbiddenCharacters: Set<Character> = ["~", "^", ":", "?", "*", "[", "\\"]

    /// - Parameters:
    ///   - existing: 同じ種類の既にある名前（ブランチなら手元のブランチの短い名前）。
    /// - Returns: 使えない理由。使えるなら nil。
    public static func problem(_ name: String, kind: RefNameKind, existing: [String] = []) -> RefNameProblem? {
        if name.isEmpty { return .empty }
        for character in name {
            if character.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
                // 改行やタブは空白として伝えたほうが分かりやすい。
                return character.isWhitespace ? .whitespace : .controlCharacter
            }
            if character.isWhitespace { return .whitespace }
            if forbiddenCharacters.contains(character) { return .forbiddenCharacter(character) }
        }
        if name.hasPrefix("-") { return .startsWithDash }
        if name == "@" { return .onlyAt }
        if name.contains("@{") { return .atBrace }
        if name.contains("..") { return .doubleDot }
        if name.hasPrefix("/") || name.hasSuffix("/") { return .slashAtEdge }
        if name.contains("//") { return .doubleSlash }
        for component in name.split(separator: "/") {
            if component.hasPrefix(".") { return .componentStartsWithDot }
            if component.hasSuffix(".lock") { return .endsWithLock }
        }
        if name.hasSuffix(".") { return .endsWithDot }
        if kind == .branch && name == "HEAD" { return .reserved(name) }

        if existing.contains(name) { return .alreadyExists(name) }
        let lowered = name.lowercased()
        if let other = existing.first(where: { $0.lowercased() == lowered }) { return .differsOnlyInCase(other) }
        if kind != .remote {
            if let other = existing.first(where: { $0.hasPrefix(name + "/") || name.hasPrefix($0 + "/") }) {
                return .conflictsWith(other)
            }
        }
        return nil
    }
}

/// リモートのブランチ名を、リモート名とブランチ名に分けたもの。
public struct RemoteBranchName: Equatable, Sendable {
    public let remote: String
    public let branch: String

    public init(remote: String, branch: String) {
        self.remote = remote
        self.branch = branch
    }
}

/// 参照の一覧の画面で使う、名前の計算。
public enum RefNames {
    /// `origin/feature/cart-badge` を `origin` と `feature/cart-badge` に分ける。
    /// リモート名に `/` が入ることもあるので、登録済みの名前のうち最も長く一致するものを使う。
    /// - Returns: どのリモートにも当てはまらなければ nil。
    public static func splitRemoteBranch(_ name: String, remotes: [String]) -> RemoteBranchName? {
        let match = remotes.filter { !$0.isEmpty && name.hasPrefix($0 + "/") && name.count > $0.count + 1 }
            .max { $0.count < $1.count }
        guard let match else { return nil }
        return RemoteBranchName(remote: match, branch: String(name.dropFirst(match.count + 1)))
    }

    /// 絞り込みの語に当てはまるか。大文字・小文字を区別せず、空白で区切った語がすべて含まれていれば当てはまる。
    public static func matches(_ name: String, filter: String) -> Bool {
        let words = filter.split(whereSeparator: { $0.isWhitespace })
        return words.allSatisfy { name.localizedCaseInsensitiveContains($0) }
    }

    /// 絞り込んだ一覧（順番はそのまま）。
    public static func filtered<T>(_ items: [T], by filter: String, name: (T) -> String) -> [T] {
        items.filter { matches(name($0), filter: filter) }
    }

    /// 画面に出す短いハッシュ。
    public static func shortHash(_ hash: String, length: Int = 8) -> String {
        String(hash.prefix(length))
    }

    /// 上流との差の表示（`↑2 ↓1`）。どちらも 0 なら「最新」。
    public static func aheadBehindText(ahead: Int, behind: Int) -> String {
        if ahead == 0 && behind == 0 { return tr("最新") }
        var parts: [String] = []
        if ahead > 0 { parts.append("↑\(ahead)") }
        if behind > 0 { parts.append("↓\(behind)") }
        return parts.joined(separator: " ")
    }
}

extension RepositoryOperations {
    /// ブランチではないもの（タグ・コミット）へ、ブランチから離れた状態（detached HEAD）で切り替える。
    /// 未コミットの変更が切り替え先と食い違うときは、git が拒否して `GitError` になる（変更は失われない）。
    /// - Parameter target: コミットのハッシュ、または `refs/tags/v1.0` のような参照の名前。
    public func switchDetached(to target: String) async throws {
        guard !target.isEmpty, !target.hasPrefix("-"), !target.contains(where: { $0.isNewline || $0 == "\0" }) else {
            throw RepositoryOperationError.invalidArgument(target)
        }
        try await runner.run(["switch", "--detach", target], in: root)
    }
}
