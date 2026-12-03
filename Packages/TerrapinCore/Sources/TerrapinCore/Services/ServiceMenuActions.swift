import Foundation
import TerrapinIPC

/// macOS のサービス（Finder のショートカットメニューの「サービス」）から開ける画面（Issue #81）。
/// 生の値は Info.plist の `NSServices` の `NSUserData` と同じ（App/Resources/Info.plist）。変えるときは両方を合わせる。
public enum ServiceMenuItem: String, CaseIterable, Sendable {
    case commit
    case diff
    case log

    /// 常駐へ渡す操作。どれも画面を開くだけで、開いた画面のボタンは人が押す。
    public var action: MenuAction {
        switch self {
        case .commit: return .commit
        case .diff: return .diff
        case .log: return .log
        }
    }

    /// 画面の名前（窓の題と同じ。どの言語でも英語のまま）。
    public var windowName: String {
        switch self {
        case .commit: return "Commit"
        case .diff: return "Diff"
        case .log: return "Log"
        }
    }
}

/// サービスから受け取った項目では画面を開けない理由。`message` は画面に出す文（アプリの言語）。
public enum ServiceMenuError: Error, Equatable, Sendable {
    /// ファイルの場所を 1 つも受け取れなかった。
    case noFilePath
    case notInRepository(path: String)
    /// 選んだ項目が、2 つ以上のリポジトリにまたがっている。
    case multipleRepositories
    /// Diff に、リポジトリの最上位のフォルダだけを渡した（比べる項目が無い）。
    case needsItemInsideRepository

    public var message: String {
        switch self {
        case .noFilePath:
            return tr("ファイルかフォルダの場所を受け取れませんでした。")
        case .notInRepository(let path):
            // ショートカット App のアクションと同じ文（ShortcutError）。
            return tr("Git のリポジトリの中ではありません: \(path)")
        case .multipleRepositories:
            return tr("選んだ項目が、複数のリポジトリにまたがっています。1 つのリポジトリの中の項目だけを選んでください。")
        case .needsItemInsideRepository:
            return tr("Diff には、リポジトリの中のファイルかフォルダを渡してください（リポジトリの最上位のフォルダは使えません）。")
        }
    }
}

/// サービスの操作の、Mac に頼らない部分（受け取ったパスから、画面を開く用件を組み立てる）。
///
/// パスの扱いはコマンドラインの `terrapin <操作名> <パス>...` と同じ（Finder で選んだ項目と同じに扱う）:
/// 1 つ目の項目がフォルダならそのフォルダ、ファイルならそれが入っているフォルダを対象にし、受け取った項目を選んだ項目にする。
/// 監視フォルダの中かどうかは問わない（Finder 拡張のメニューが出ないフォルダでも使えるようにするための入口）。
public enum ServiceMenuActions {
    public static func openRequest(
        item: ServiceMenuItem, paths: [String],
        isDirectory: (String) -> Bool = { path in
            var flag: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &flag) && flag.boolValue
        },
        findRoot: (String) -> String? = { RepositoryLocator.findRoot(for: $0) }
    ) -> Result<ActionRequest, ServiceMenuError> {
        let normalized = paths.map { CommandLineInterface.absolutePath($0, currentDirectory: "/") }
        guard !normalized.isEmpty else { return .failure(.noFilePath) }
        // 項目ごとに、入っているリポジトリを調べる（フォルダはそのフォルダ、ファイルは入っているフォルダから）。
        // Finder 拡張の入口は 1 つのフォルダの中の項目しか渡さないが、サービスには一覧の表示で開いた別のフォルダの項目も来る。
        var roots: [String] = []
        for path in normalized {
            let folder = isDirectory(path) ? path : (path as NSString).deletingLastPathComponent
            guard let root = findRoot(folder) else { return .failure(.notInRepository(path: path)) }
            if !roots.contains(root) { roots.append(root) }
        }
        guard roots.count == 1 else { return .failure(.multipleRepositories) }
        let parsed = CommandLineInterface.parseAction(
            item.action, rawPaths: normalized, currentDirectory: "/", isDirectory: isDirectory, findRoot: findRoot
        )
        switch parsed {
        case .success(.open(let request)):
            return .success(request)
        case .success:
            // parseAction は画面を開く用件しか返さない。
            preconditionFailure("parseAction returned a command that does not open a window")
        case .failure(let error):
            // 使い方の誤りは「Diff に最上位のフォルダだけを渡した」。
            if error.exitCode == .usage { return .failure(.needsItemInsideRepository) }
            // 残りは「全部の項目が同じリポジトリの中ではない」（上で調べた結果と同じ判断）。
            return .failure(.multipleRepositories)
        }
    }
}
