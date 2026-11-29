import AppKit
import SwiftUI
import TerrapinCore

/// Request Pull・Daemon・git svn の画面で共通に使う、git の出力をためておく入れ物。
/// 進捗（`\r` での上書き）は、同じ出力元の直前の行を置き換える。画面に関わるのでメインスレッドで触る。
struct AdvancedOutputBuffer: Equatable {
    struct Line: Identifiable, Equatable {
        let id: Int
        var text: String
        let isError: Bool
    }

    private(set) var lines: [Line] = []
    private var nextID = 0
    private var lastIndex: [GitOutputSource: Int] = [:]

    mutating func append(_ line: GitOutputLine) {
        if line.replacesPrevious, let index = lastIndex[line.source], index < lines.count {
            lines[index].text = line.text
            return
        }
        lines.append(Line(id: nextID, text: line.text, isError: line.source == .standardError))
        nextID += 1
        lastIndex[line.source] = lines.count - 1
    }

    /// 画面の側から足す案内の行（実行したコマンドなど）。
    mutating func note(_ text: String) {
        lines.append(Line(id: nextID, text: text, isError: false))
        nextID += 1
        lastIndex = [:]
    }

    mutating func clear() {
        lines = []
        lastIndex = [:]
    }

    var text: String { lines.map(\.text).joined(separator: "\n") }
}

/// git の出力を届いた順に見せる。新しい行が届くと一番下まで送る。
struct AdvancedOutputView: View {
    let lines: [AdvancedOutputBuffer.Line]
    let placeholder: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if lines.isEmpty {
                        Text(placeholder)
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(lines) { line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .textSelection(.enabled)
                            .id(line.id)
                    }
                }
                .font(Theme.monospaced)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .onChange(of: lines.count) {
                if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// 見出しと入力欄を横に並べた 1 行。
struct AdvancedFieldRow<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 96, alignment: .leading)
            content
        }
    }
}

/// 補足の小さな文字。
struct AdvancedHint: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 注意の 1 行（橙色）。
struct AdvancedWarning: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11))
            .foregroundStyle(.orange)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 画面の文字の整形。
enum AdvancedText {
    static func describe(_ error: Error) -> String {
        ToolsText.describe(error)
    }

    /// 文字列をファイルに保存する場所を選ばせて書く。キャンセルなら nil、書けなければ投げる。
    @MainActor
    static func save(_ text: String, suggestedName: String) throws -> String? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }
}
