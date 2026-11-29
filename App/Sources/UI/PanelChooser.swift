import AppKit

/// ファイル・フォルダを選ぶ対話（NSOpenPanel / NSSavePanel）の入口。アプリの中で対話を出すときは、必ずここを通す。
///
/// 通常は今までどおり対話を出す。DEBUG ビルドを `--ui-test` で起動し、環境変数 `TERRAPIN_UITEST_PANEL_ANSWERS` を
/// 渡したときだけ、対話を出さずにその答えを順に返す（画面操作のテストは対話を操作できないため）。
/// 答えは `|` 区切りのパスの列で、1 回の対話に 1 つずつ使う。空の要素は「キャンセル」。答えを使い切った後も「キャンセル」。
/// 配布用のビルドには、この答えの経路は入らない。
enum PanelChooser {
    /// 1 つのファイルを選ぶ。キャンセルなら nil。
    static func chooseFile(prompt: String) -> URL? {
        #if DEBUG
        if let answer = takeTestAnswer(kind: "file") { return answer.map { URL(fileURLWithPath: $0, isDirectory: false) } }
        #endif
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    /// ファイルを 1 つ以上選ぶ。キャンセルなら nil。
    /// テストの答えは 1 回の対話につき 1 つのパスなので、選ばれるのは 1 ファイルになる。
    static func chooseFiles(prompt: String) -> [URL]? {
        #if DEBUG
        if let answer = takeTestAnswer(kind: "files") { return answer.map { [URL(fileURLWithPath: $0, isDirectory: false)] } }
        #endif
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = prompt
        guard panel.runModal() == .OK else { return nil }
        return panel.urls
    }

    /// 1 つのフォルダを選ぶ。キャンセルなら nil。
    /// - Parameter directoryURL: 対話を開いたときに表示する場所。nil なら対話の既定。
    static func chooseFolder(prompt: String, directoryURL: URL? = nil, canCreateDirectories: Bool = false) -> URL? {
        #if DEBUG
        if let answer = takeTestAnswer(kind: "folder") { return answer.map { URL(fileURLWithPath: $0, isDirectory: true) } }
        #endif
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = canCreateDirectories
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        if let directoryURL { panel.directoryURL = directoryURL }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    /// 保存する場所（ファイルのパス）を選ぶ。キャンセルなら nil。同じ名前があるときの置き換えの確認は対話が行う。
    /// - Parameters:
    ///   - title: 対話の題。nil なら対話の既定。
    ///   - message: 対話に出す説明。nil なら出さない。
    static func chooseSaveLocation(
        suggestedName: String, title: String? = nil, message: String? = nil, canCreateDirectories: Bool = true
    ) -> URL? {
        #if DEBUG
        if let answer = takeTestAnswer(kind: "save") { return answer.map { URL(fileURLWithPath: $0, isDirectory: false) } }
        #endif
        let panel = NSSavePanel()
        if let title { panel.title = title }
        if let message { panel.message = message }
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = canCreateDirectories
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    #if DEBUG
    /// 画面操作のテストで渡された答え（まだ使っていないもの）。nil なら答えの経路を使わず、対話を出す。
    private static var testAnswers: [String]?

    static let testAnswersEnvironmentKey = "TERRAPIN_UITEST_PANEL_ANSWERS"

    /// `--ui-test` で起動したときに 1 回だけ呼ぶ。環境変数が無ければ何もしない（対話は通常どおり出る）。
    static func configureForUITest(environment: [String: String]) {
        guard let raw = environment[testAnswersEnvironmentKey] else { return }
        let answers = raw.components(separatedBy: "|")
        testAnswers = answers
        Log.host.notice("panel answers configured for ui-test: \(answers.count, privacy: .public)")
    }

    /// 答えを 1 つ取り出す。答えの経路を使わないときは nil、使うときは「選んだパス（キャンセルなら nil）」を返す。
    private static func takeTestAnswer(kind: String) -> String?? {
        guard var answers = testAnswers else { return nil }
        guard !answers.isEmpty else {
            Log.host.notice("panel answer (\(kind, privacy: .public)): no answers left, treated as cancel")
            return .some(nil)
        }
        let answer = answers.removeFirst()
        testAnswers = answers
        if answer.isEmpty {
            Log.host.notice("panel answer (\(kind, privacy: .public)): cancel")
            return .some(nil)
        }
        Log.path("panel answer (\(kind)) used:", answer)
        return .some(answer)
    }
    #endif
}
