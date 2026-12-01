import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// 編集中のフック。新規かどうかも持つ（シートの表示に使う）。
private struct HookEditing: Identifiable {
    var hook: ClientHook
    var isNew: Bool
    var id: UUID { hook.id }
}

/// 「フック」タブ（TortoiseGit の Client Side Hook Scripts 相当）: 登録の一覧と、追加・編集・削除。
/// その下に、git 自身が動かすフックの一覧（見るだけ。`GitHooksSections`）。
struct HooksSettingsTab: View {
    let model: HooksModel
    let gitHooks: GitHooksSectionModel
    @State private var editing: HookEditing?

    var body: some View {
        Form {
            Section("登録したフック") {
                if model.hooks.isEmpty {
                    Text("まだありません。「追加…」から登録できます。")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.hooks) { hook in
                    HookRow(
                        hook: hook,
                        onToggle: { model.setEnabled(hook.id, $0) },
                        onEdit: { editing = HookEditing(hook: hook, isNew: false) },
                        onDelete: { confirmDelete(hook) }
                    )
                }
                Button("追加…") {
                    editing = HookEditing(
                        hook: ClientHook(kind: .preCommit, repositoryPath: "", executable: ""), isNew: true
                    )
                }
                .accessibilityIdentifier("settings-hook-add")
                if let error = model.errorText {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("settings-hook-error")
                }
            }
            Section {
                Text("登録したフックは Commit（画面を開いたとき・コミットの前後）と Push・Sync（送る前後）で実行されます。Fetch と Pull では実行しません。登録の変更は次の操作から反映されます。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(tr("保存先: \(HooksModel.storePath)"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings-hook-store-path")
            }
            GitHooksSections(model: gitHooks)
        }
        .formStyle(.grouped)
        .onAppear { model.load() }
        .task { await gitHooks.reload() }
        .sheet(item: $editing) { item in
            HookEditSheet(
                original: item.hook,
                isNew: item.isNew,
                onSave: { hook in
                    if model.save(hook) { editing = nil }
                },
                onCancel: { editing = nil }
            )
        }
    }

    private func confirmDelete(_ hook: ClientHook) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("このフックを削除しますか？")
        alert.informativeText = tr("\((hook.executable as NSString).lastPathComponent)（\(hook.kind.rawValue)）の登録を消します。実行ファイルは消えません。")
        alert.addButton(withTitle: tr("削除"))
        alert.addButton(withTitle: tr("キャンセル"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.remove(hook.id)
    }
}

private struct HookRow: View {
    let hook: ClientHook
    let onToggle: (Bool) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    /// 識別子に使う名前（実行ファイルの名前）。
    private var name: String { (hook.executable as NSString).lastPathComponent }

    var body: some View {
        HStack(spacing: 8) {
            Toggle("有効", isOn: Binding(get: { hook.isEnabled }, set: { onToggle($0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityIdentifier("settings-hook-enabled-\(name)")
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("\(hook.kind.rawValue)　\(SettingsSupport.executableSummary(hook))"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("settings-hook-row-\(name)")
                Text(tr("\(hook.repositoryPath)　\(SettingsSupport.behaviorSummary(hook))"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help("\(hook.executable)\n\(hook.repositoryPath)")
            Spacer(minLength: 8)
            Button("編集…", action: onEdit)
                .accessibilityIdentifier("settings-hook-edit-\(name)")
            Button {
                onDelete()
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("このフックを削除")
            .accessibilityIdentifier("settings-hook-delete-\(name)")
        }
    }
}

/// フックの追加・編集シート。
private struct HookEditSheet: View {
    let original: ClientHook
    let isNew: Bool
    let onSave: (ClientHook) -> Void
    let onCancel: () -> Void

    @State private var kind: ClientHookKind
    @State private var repositoryPath: String
    @State private var executable: String
    @State private var argumentsText: String
    @State private var waits: Bool
    @State private var aborts: Bool
    @State private var enabled: Bool

    init(original: ClientHook, isNew: Bool, onSave: @escaping (ClientHook) -> Void, onCancel: @escaping () -> Void) {
        self.original = original
        self.isNew = isNew
        self.onSave = onSave
        self.onCancel = onCancel
        _kind = State(initialValue: original.kind)
        _repositoryPath = State(initialValue: original.repositoryPath)
        _executable = State(initialValue: original.executable)
        _argumentsText = State(initialValue: SettingsSupport.argumentsText(original.arguments))
        _waits = State(initialValue: original.waitsForCompletion)
        _aborts = State(initialValue: original.abortsOnFailure)
        _enabled = State(initialValue: original.isEnabled)
    }

    private var draft: ClientHook {
        ClientHook(
            id: original.id, kind: kind, repositoryPath: repositoryPath, executable: executable,
            arguments: SettingsSupport.parseArguments(argumentsText),
            waitsForCompletion: waits, abortsOnFailure: waits && aborts, isEnabled: enabled
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(isNew ? tr("フックを追加") : tr("フックを編集")) {
                    Picker("種類", selection: $kind) {
                        ForEach(ClientHookKind.allCases, id: \.self) { value in
                            Text(SettingsSupport.label(for: value)).tag(value)
                        }
                    }
                    .accessibilityIdentifier("settings-hook-kind")
                    LabeledContent("対象フォルダ") {
                        PathChooserRow(
                            text: $repositoryPath, chooseDirectory: true, prompt: tr("選ぶ"), identifier: "settings-hook-repository"
                        )
                    }
                    LabeledContent("実行ファイル") {
                        PathChooserRow(
                            text: $executable, chooseDirectory: false, prompt: tr("選ぶ"), identifier: "settings-hook-executable"
                        )
                    }
                }
                Section("引数（1行に1つ）") {
                    HookArgumentsEditor(text: $argumentsText, identifier: "settings-hook-arguments")
                        .frame(height: 70)
                    Text("この後ろに、対象ファイル一覧のファイル、メッセージのファイル、作業フォルダが自動で付きます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Toggle("終わるまで待つ", isOn: $waits)
                        .accessibilityIdentifier("settings-hook-waits")
                    Toggle("失敗したら操作を止める", isOn: $aborts)
                        .disabled(!waits)
                        .accessibilityIdentifier("settings-hook-aborts")
                    Toggle("有効", isOn: $enabled)
                        .accessibilityIdentifier("settings-hook-enabled")
                }
                if let problem = SettingsSupport.problem(for: draft) {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("settings-hook-problem")
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("キャンセル", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("settings-hook-cancel")
                Button("保存") { onSave(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(SettingsSupport.problem(for: draft) != nil)
                    .accessibilityIdentifier("settings-hook-save")
            }
            .padding(12)
        }
        .frame(width: 520, height: 520)
    }
}

/// パスの入力欄と「選ぶ…」ボタン。
private struct PathChooserRow: View {
    @Binding var text: String
    let chooseDirectory: Bool
    let prompt: String
    /// 入力欄の識別子。
    let identifier: String

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $text)
                .labelsHidden()
                .font(.system(.body, design: .monospaced))
                .accessibilityIdentifier(identifier)
            Button("選ぶ…") { choose() }
        }
    }

    private func choose() {
        let chosen = chooseDirectory
            ? PanelChooser.chooseFolder(prompt: prompt)
            : PanelChooser.chooseFile(prompt: prompt)
        guard let url = chosen else { return }
        text = url.path
    }
}

/// 引数の入力欄。`--strict` のような引数が「—strict」に変わらないよう、引用符やダッシュの自動置き換え・自動修正を切る
/// （SwiftUI の TextEditor は Mac の「スマート引用符とスマートダッシュ」の設定に従って置き換えてしまう）。
/// 識別子は中のテキスト欄に付ける。
private struct HookArgumentsEditor: NSViewRepresentable {
    @Binding var text: String
    let identifier: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        if let textView = scroll.documentView as? NSTextView {
            textView.isRichText = false
            textView.allowsUndo = true
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.isAutomaticSpellingCorrectionEnabled = false
            textView.isContinuousSpellCheckingEnabled = false
            textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            textView.string = text
            textView.delegate = context.coordinator
            textView.setAccessibilityIdentifier(identifier)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private let text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}
