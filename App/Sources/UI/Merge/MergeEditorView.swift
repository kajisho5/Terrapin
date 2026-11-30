import AppKit
import SwiftUI
import TerrapinCore

/// 3 者比較のマージエディタ。上段の左に相手側、右に自分側、下段に結果。切り替えで上段の真ん中に共通の元（base）も出せる（4 面）。
///
/// 上段の面は 1 つのスクロールの中に横に並べ、行の高さをそろえてあるので一緒に動く。
/// 下段は別のスクロールで、「前の競合／次の競合」や塊の見出しを押すと 3 面とも同じ競合へ移動する。
struct MergeEditorView: View {
    @Bindable var model: MergeEditorModel
    let onClose: () -> Void
    /// 保存して解決済みにしたあと（閉じる前）に呼ぶ。
    let onResolved: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HistoryHeader(
                title: tr("競合の解決 — \(model.path)"),
                subtitle: tr("競合ごとに使う側を選ぶか、「手で編集」で結果を直してから保存してください。")
            )
            Divider()
            content
            Divider()
            footer
        }
        .task { await model.load() }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.session == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let loadError = model.loadErrorText {
            VStack(spacing: 10) {
                HistoryProblemText(text: loadError)
                    .accessibilityIdentifier("merge-editor-load-error")
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                MergeEditorToolbar(model: model, onModeChange: changeMode)
                Divider()
                VSplitView {
                    MergeSidesPane(model: model)
                        .frame(minHeight: 160, idealHeight: 340, maxHeight: .infinity)
                    MergeResultPane(model: model)
                        .frame(minHeight: 140, idealHeight: 280, maxHeight: .infinity)
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let errorText = model.errorText {
                HistoryErrorBox(text: errorText)
                    .accessibilityIdentifier("merge-editor-error")
            }
            HStack(spacing: 10) {
                Text(model.unresolvedText)
                    .font(.system(size: 12))
                    .foregroundStyle(model.unresolvedCount > 0 && model.mode == .choose ? Theme.removedText : .secondary)
                    .accessibilityIdentifier("merge-editor-unresolved-count")
                Spacer()
                if model.isWorking {
                    ProgressView().controlSize(.small)
                }
                Button("保存せず閉じる") { closeWithoutSaving() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("merge-editor-close")
                Button("保存して解決済みにする") { Task { await save(allowMarkers: false) } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!model.canSave)
                    .help(model.canSave ? tr("結果をファイルに書き、解決済みにします（git add）。") : tr("未解決の競合をすべて選ぶと保存できます。"))
                    .accessibilityIdentifier("merge-editor-save")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    // MARK: - 操作

    private func changeMode(_ mode: MergeResultMode) {
        switch mode {
        case .edit:
            model.startEditing()
        case .choose:
            guard model.mode == .edit else { return }
            if model.isEditedDirty {
                let confirmed = HistoryAlerts.confirm(
                    message: tr("手で編集した内容を捨てますか？"),
                    informative: tr("塊ごとに選ぶモードに戻すと、結果の欄で手で直した内容は失われ、選んでいた内容に戻ります。"),
                    confirmTitle: tr("捨てて戻す")
                )
                guard confirmed else { return }
            }
            model.discardEditing()
        }
    }

    @MainActor
    private func save(allowMarkers: Bool) async {
        switch await model.save(allowMarkers: allowMarkers) {
        case .saved:
            onResolved()
            onClose()
        case .needsMarkerConfirmation(let message):
            let confirmed = HistoryAlerts.confirm(
                message: tr("競合の印が残っています。このまま保存しますか？"),
                informative: message + tr("\n保存すると、印の行もファイルの中身として残り、解決済みになります。"),
                confirmTitle: tr("このまま保存する")
            )
            if confirmed { await save(allowMarkers: true) }
        case .failed:
            break
        }
    }

    private func closeWithoutSaving() {
        if model.hasChanges {
            let confirmed = HistoryAlerts.confirm(
                message: tr("保存せずに閉じますか？"),
                informative: tr("選んだ内容や手で直した内容は失われます。ファイルは競合したままです。"),
                confirmTitle: tr("保存せず閉じる")
            )
            guard confirmed else { return }
        }
        onClose()
    }
}

// MARK: - 上の帯

private struct MergeEditorToolbar: View {
    @Bindable var model: MergeEditorModel
    let onModeChange: (MergeResultMode) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button {
                model.goToPrevious()
            } label: {
                Label("前の競合", systemImage: "chevron.up")
            }
            .disabled(!model.canGoPrevious)
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .help("前の競合へ移動（⌥⌘↑）")
            .accessibilityIdentifier("merge-editor-previous")
            Button {
                model.goToNext()
            } label: {
                Label("次の競合", systemImage: "chevron.down")
            }
            .disabled(!model.canGoNext)
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .help("次の競合へ移動（⌥⌘↓）")
            .accessibilityIdentifier("merge-editor-next")
            Button("次の未解決") { model.goToNextUnresolved() }
                .disabled(model.unresolvedCount == 0 || model.mode == .edit)
                .accessibilityIdentifier("merge-editor-next-unresolved")
            if let current = model.currentConflict, model.conflictCount > 0 {
                Text(tr("競合 \(current + 1) / \(model.conflictCount)"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            Toggle("共通の元（base）を表示", isOn: Binding(get: { model.showsBase }, set: { model.setShowsBase($0) }))
                .toggleStyle(.checkbox)
                .help("上段の相手側と自分側の間に、両方が分かれる前の内容（共通の元）を並べます。")
                .accessibilityIdentifier("merge-editor-show-base")
            Picker("結果の欄", selection: Binding(get: { model.mode }, set: { onModeChange($0) })) {
                ForEach(MergeResultMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(model.isWorking)
            .help("「手で編集」にすると結果の欄を直接書き換えられます。そのあいだ塊ごとのボタンは使えません。")
            .accessibilityIdentifier("merge-editor-mode")
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

// MARK: - 上段（相手側・自分側）

private enum MergeStyle {
    static let rowHeight: CGFloat = 20
    static let numberWidth: CGFloat = 46

    /// 競合の塊の地。未解決は競合の色、選んだあとは追加の色。
    static func conflictBackground(_ choice: MergeChoice) -> Color {
        choice == .unresolved ? Theme.removedBackground : Theme.addedBackground
    }

    /// いまの競合へ移るときの動き。「視差効果を減らす」がオンなら動かさずに移る（nil はアニメーションなし）。
    static func scrollAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.15)
    }
}

private struct MergeSidesPane: View {
    @Bindable var model: MergeEditorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let columns: CGFloat = model.showsBase ? 3 : 2
                let half = max((geometry.size.width - (columns - 1)) / columns, model.showsBase ? 220 : 280)
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        paneTitle(tr("相手側（theirs）")).frame(width: half, alignment: .leading)
                        Theme.separator.frame(width: 1)
                        if model.showsBase {
                            paneTitle(tr("共通の元（base）")).frame(width: half, alignment: .leading)
                            Theme.separator.frame(width: 1)
                        }
                        paneTitle(tr("自分側（ours）")).frame(width: half, alignment: .leading)
                    }
                    // 区切りの線（Color）が縦に広がって見出しの帯が高くならないよう、見出しは文字の高さに留める。
                    .fixedSize(horizontal: false, vertical: true)
                    .background(Theme.panel)
                    Divider()
                    GeometryReader { scrollArea in
                        ScrollViewReader { proxy in
                            ScrollView([.vertical, .horizontal]) {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(model.paneRows) { row in
                                        rowView(row, half: half)
                                    }
                                }
                                // 縦横にスクロールする枠は、中身が短いと上下の中央に置く。行を上から並べるため、枠の高さを下限にする。
                                .frame(
                                    minWidth: geometry.size.width, minHeight: scrollArea.size.height,
                                    alignment: .topLeading
                                )
                            }
                            .accessibilityIdentifier("merge-editor-sides")
                            .onChange(of: model.scrollRequest) {
                                guard let current = model.currentConflict else { return }
                                withAnimation(MergeStyle.scrollAnimation(reduceMotion: reduceMotion)) {
                                    proxy.scrollTo(MergeScrollID.conflict(current), anchor: .top)
                                }
                            }
                        }
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func paneTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }

    @ViewBuilder
    private func rowView(_ row: MergePaneRow, half: CGFloat) -> some View {
        switch row.kind {
        case .common:
            pair(row, half: half, background: .clear)
        case .header(let conflict):
            MergeConflictHeader(model: model, conflict: conflict)
                .id(MergeScrollID.conflict(conflict))
        case .conflict(let conflict):
            pair(row, half: half, background: MergeStyle.conflictBackground(model.choice(for: conflict)))
        }
    }

    private func pair(_ row: MergePaneRow, half: CGFloat, background: Color) -> some View {
        HStack(spacing: 0) {
            MergeCellView(cell: row.theirs, background: background).frame(width: half, alignment: .leading).clipped()
            Theme.separator.frame(width: 1)
            if model.showsBase {
                // 共通の元は選ぶ対象ではないので、塊の中でも色を付けない。
                MergeCellView(cell: row.base, background: .clear, identifierPrefix: "merge-editor-base-line")
                    .frame(width: half, alignment: .leading).clipped()
                Theme.separator.frame(width: 1)
            }
            MergeCellView(cell: row.ours, background: background).frame(width: half, alignment: .leading).clipped()
        }
    }
}

/// スクロールの移動先。
private enum MergeScrollID: Hashable {
    case conflict(Int)
}

/// 1 つの側の 1 行。相手のいない行は薄い地にする。
private struct MergeCellView: View {
    let cell: MergeLineCell?
    let background: Color
    /// 渡したときだけ、本文に「<前置き>-<行番号>」の識別子を付ける（画面操作のテスト用）。
    var identifierPrefix: String? = nil

    var body: some View {
        if let cell {
            HStack(spacing: 0) {
                MergeLineNumber(number: cell.number)
                MergeLineText(text: cell.text)
                    .accessibilityIdentifier(identifierPrefix.map { "\($0)-\(cell.number)" } ?? "")
            }
            .frame(maxWidth: .infinity, minHeight: MergeStyle.rowHeight, alignment: .leading)
            .background(background)
        } else {
            Color(nsColor: .quaternaryLabelColor).opacity(0.25)
                .frame(maxWidth: .infinity, minHeight: MergeStyle.rowHeight)
        }
    }
}

private struct MergeLineNumber: View {
    let number: Int?

    var body: some View {
        Text(number.map(String.init) ?? "")
            .font(Theme.monospaced)
            .foregroundStyle(.tertiary)
            .frame(width: MergeStyle.numberWidth - 8, alignment: .trailing)
            .padding(.trailing, 8)
    }
}

private struct MergeLineText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.monospaced)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.trailing, 12)
    }
}

/// 競合の塊の見出し。塊ごとの選択のボタンを置く。
private struct MergeConflictHeader: View {
    @Bindable var model: MergeEditorModel
    let conflict: Int

    private static let choices: [MergeChoice] = [.theirs, .ours, .theirsThenOurs, .oursThenTheirs]

    var body: some View {
        let selected = model.choice(for: conflict)
        let isCurrent = model.currentConflict == conflict
        HStack(spacing: 6) {
            Button {
                model.goTo(conflict)
            } label: {
                Text(tr("競合 \(conflict + 1)"))
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("3 面をこの競合へ移動")
            .accessibilityIdentifier("merge-editor-conflict-\(conflict)")
            Text(selected == .unresolved ? tr("未解決") : tr("選択: \(selected.resultLabel)"))
                .font(.system(size: 11))
                .foregroundStyle(selected == .unresolved ? Theme.removedText : Theme.addedText)
            Spacer(minLength: 8)
            ForEach(Self.choices, id: \.self) { choice in
                Button {
                    model.choose(choice, for: conflict)
                } label: {
                    HStack(spacing: 3) {
                        if selected == choice {
                            Image(systemName: "checkmark")
                        }
                        Text(choice.buttonTitle)
                    }
                }
                .accessibilityIdentifier("merge-editor-choice-\(choice.identifierName)-\(conflict)")
            }
            Button(MergeChoice.unresolved.buttonTitle) { model.choose(.unresolved, for: conflict) }
                .disabled(selected == .unresolved)
                .accessibilityIdentifier("merge-editor-choice-unresolved-\(conflict)")
        }
        .controlSize(.small)
        .disabled(model.mode == .edit || model.isWorking)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
        .background(isCurrent ? Theme.inlineChange : Theme.hunkBackground)
        .help(model.mode == .edit ? tr("手で編集しているあいだは使えません。「塊ごとに選ぶ」に戻すと使えます。") : "")
    }
}

// MARK: - 下段（結果）

private struct MergeResultPane: View {
    @Bindable var model: MergeEditorModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.mode == .edit ? tr("結果（手で編集中）") : tr("結果"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.panel)
            Divider()
            switch model.mode {
            case .choose:
                MergeResultRows(model: model)
            case .edit:
                MergePlainTextEditor(text: $model.editedText)
                    .accessibilityIdentifier("merge-editor-result-text")
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct MergeResultRows: View {
    @Bindable var model: MergeEditorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.resultRows) { row in
                            rowView(row)
                        }
                    }
                    // 中身が短いと上下の中央に置かれるので、枠の高さを下限にして上から並べる。
                    .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
                }
                .accessibilityIdentifier("merge-editor-result")
                .onChange(of: model.scrollRequest) {
                    guard let current = model.currentConflict else { return }
                    withAnimation(MergeStyle.scrollAnimation(reduceMotion: reduceMotion)) {
                        proxy.scrollTo(MergeScrollID.conflict(current), anchor: .top)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: MergeResultRow) -> some View {
        switch row.kind {
        case .common:
            line(row, background: .clear)
        case .header(let conflict):
            let choice = model.choice(for: conflict)
            HStack(spacing: 6) {
                Text(tr("競合 \(conflict + 1)"))
                    .font(.system(size: 11, weight: .semibold))
                Text(choice.resultLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(choice == .unresolved ? Theme.removedText : Theme.addedText)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: MergeStyle.rowHeight, alignment: .leading)
            .background(model.currentConflict == conflict ? Theme.inlineChange : Theme.hunkBackground)
            .id(MergeScrollID.conflict(conflict))
        case .chosen:
            line(row, background: Theme.addedBackground)
        case .unresolved:
            Text("まだ選んでいません。上の見出しのボタンで使う側を選んでください。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.removedText)
                .padding(.horizontal, MergeStyle.numberWidth)
                .frame(maxWidth: .infinity, minHeight: MergeStyle.rowHeight, alignment: .leading)
                .background(Theme.removedBackground)
        }
    }

    private func line(_ row: MergeResultRow, background: Color) -> some View {
        HStack(spacing: 0) {
            MergeLineNumber(number: row.number)
            MergeLineText(text: row.text)
        }
        .frame(maxWidth: .infinity, minHeight: MergeStyle.rowHeight, alignment: .leading)
        .background(background)
    }
}

/// 結果を手で直す欄。コードを壊さないよう、引用符やダッシュの自動置き換え・自動修正を切ったテキスト欄にする。
private struct MergePlainTextEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.hasHorizontalScroller = true
        if let textView = scroll.documentView as? NSTextView {
            textView.isRichText = false
            textView.allowsUndo = true
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.isAutomaticSpellingCorrectionEnabled = false
            textView.isContinuousSpellCheckingEnabled = false
            textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            textView.textContainerInset = NSSize(width: 4, height: 4)
            // 長い行は折り返さず、横にスクロールする。
            textView.isHorizontallyResizable = true
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.string = text
            textView.delegate = context.coordinator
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
