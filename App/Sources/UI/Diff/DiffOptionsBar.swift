import SwiftUI
import TerrapinCore

/// 差分画面の、空白の扱いと文脈の行数の切り替え、空白の表示、差分の文字のコピーと保存。
///
/// Commit 画面には出さない（空白を無視した差分ではハンクを選んでもパッチが合わないため）。
struct DiffOptionsBar: View {
    @Binding var options: DiffOptions
    /// 空白を `·`、タブを `→` で見せるか（表示だけ）。
    @Binding var showsWhitespace: Bool
    /// 表示している差分があるか（コピーと保存を押せるか）。
    var canExport = false
    var onCopy: () -> Void = {}
    var onSave: () -> Void = {}

    var body: some View {
        HStack(spacing: 16) {
            Picker("空白", selection: $options.whitespace) {
                ForEach(DiffWhitespace.allCases, id: \.self) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .fixedSize()
            .help("空白の違いをどこまで変更として扱うか")
            .accessibilityIdentifier("diff-whitespace-picker")

            Picker("前後の文脈", selection: $options.contextLines) {
                Text("既定").tag(Int?.none)
                ForEach(DiffOptions.contextLineChoices, id: \.self) { count in
                    Text(tr("\(count: count) 行")).tag(Int?.some(count))
                }
            }
            .fixedSize()
            .help("変更の前後に何行まで表示するか。「既定」は git の設定に従います（通常は 3 行）。")
            .accessibilityIdentifier("diff-context-picker")

            Toggle("空白を表示", isOn: $showsWhitespace)
                .toggleStyle(.checkbox)
                .help("空白を「·」、タブを「→」で薄く表示します。表示だけで、コピーや保存する文字は変わりません。")
                .accessibilityIdentifier("diff-show-whitespace")

            Spacer(minLength: 0)

            Button("コピー") { onCopy() }
                .disabled(!canExport)
                .help("表示している差分を unified 形式の文字でコピーします。")
                .accessibilityIdentifier("diff-copy")
            Button("ファイルに保存…") { onSave() }
                .disabled(!canExport)
                .help("表示している差分を unified 形式のファイル（パッチ）に保存します。")
                .accessibilityIdentifier("diff-save")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Theme.panel)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diff-options-bar")
    }
}
