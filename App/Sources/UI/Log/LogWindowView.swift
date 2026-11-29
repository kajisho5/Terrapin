import AppKit
import SwiftUI
import TerrapinCore

/// 履歴画面。上に表示範囲と検索、中に履歴の表、下に選んだコミットの変更ファイルと差分。
struct LogWindowView: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        VStack(spacing: 0) {
            LogToolbar(model: model)
            Divider()
            VSplitView {
                LogHistoryPane(model: model)
                    .frame(minHeight: 140, idealHeight: 340)
                LogBottomPane(model: model)
                    .frame(minHeight: 160, idealHeight: 300)
            }
        }
        .onAppear { model.startIfNeeded() }
    }
}

/// 上の帯: 表示範囲、検索、更新。
struct LogToolbar: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.branch")
                .foregroundStyle(.secondary)
            Picker("表示範囲", selection: scopeBinding) {
                Text("現在のブランチ").tag(LogScopeChoice.current)
                Text("すべてのブランチ").tag(LogScopeChoice.all)
                if !model.branches.local.isEmpty {
                    Divider()
                    ForEach(model.branches.local, id: \.fullName) { branch in
                        Text(branch.name).tag(LogScopeChoice.branch(branch.fullName))
                    }
                }
                if !model.branches.remote.isEmpty {
                    Divider()
                    ForEach(model.branches.remote, id: \.fullName) { branch in
                        Text(branch.name).tag(LogScopeChoice.branch(branch.fullName))
                    }
                }
                // タグやハッシュなど、上の一覧に無いものから開いたときは、その名前を選択肢に足す（表示を空にしない）。
                if let extra = LogDisplay.extraScopeTitle(model.scope, branches: model.branches) {
                    Divider()
                    Text(extra).tag(model.scope)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()

            if let pathFilter = model.pathFilter {
                HStack(spacing: 4) {
                    Image(systemName: pathFilter.isFolder ? "folder" : "doc.text")
                        .foregroundStyle(.secondary)
                    Text(pathFilter.path)
                        .font(Theme.monospaced)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help("この\(pathFilter.isFolder ? "フォルダ" : "ファイル")の履歴だけを表示しています: \(pathFilter.path)")
                .accessibilityIdentifier("log-path-filter")
            }

            Spacer(minLength: 8)

            Picker("検索の対象", selection: searchFieldBinding) {
                Text("メッセージ").tag(LogSearchField.message)
                Text("作者").tag(LogSearchField.author)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()

            TextField("履歴を検索", text: searchTextBinding)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)

            Button {
                model.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("履歴を読み直す（⌘R）")
            .keyboardShortcut("r", modifiers: .command)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.panel)
    }

    private var scopeBinding: Binding<LogScopeChoice> {
        Binding(get: { model.scope }, set: { model.changeScope($0) })
    }

    private var searchFieldBinding: Binding<LogSearchField> {
        Binding(get: { model.searchField }, set: { model.changeSearchField($0) })
    }

    private var searchTextBinding: Binding<String> {
        Binding(get: { model.searchText }, set: { model.updateSearchText($0) })
    }
}

/// 中段: 履歴の表。
struct LogHistoryPane: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        let graphWidth = model.showsGraph ? LogLayout.graphWidth(columnCount: model.graphColumnCount) : LogLayout.leadingInset
        VStack(spacing: 0) {
            LogColumnHeader(graphWidth: graphWidth)
            Divider()
            content(graphWidth: graphWidth)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder
    private func content(graphWidth: CGFloat) -> some View {
        if let errorText = model.errorText, model.rows.isEmpty {
            ErrorTextView(text: errorText)
        } else if model.isLoading && model.rows.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.rows.isEmpty {
            Text(model.isShowingFilteredResults ? "条件に合うコミットはありません。" : "コミットはまだありません。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                LogTable(model: model, graphWidth: graphWidth)
                if let errorText = model.errorText {
                    // 続きの読み込みに失敗したときは、読めた分を残したまま下に理由を出す。
                    Divider()
                    ErrorTextView(text: errorText)
                        .frame(maxHeight: 80)
                }
            }
        }
    }
}

/// 履歴の行の並び。行の高さを固定し、図の線が行の境目で途切れないよう、行の間に隙間を入れない。
struct LogTable: View {
    @Bindable var model: LogWindowModel
    let graphWidth: CGFloat
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        rowView(row)
                    }
                    if model.isLoadingMore {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .padding(6)
                    }
                }
            }
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) {
                moveSelection(by: -1, proxy: proxy)
            }
            .onKeyPress(.downArrow) {
                moveSelection(by: 1, proxy: proxy)
            }
            .onAppear { isFocused = true }
        }
    }

    private func rowView(_ row: LogRow) -> some View {
        LogRowView(row: row, graphWidth: graphWidth, isSelected: row.id == model.selectedHash, isFocused: isFocused)
            .onTapGesture {
                model.select(hash: row.id)
                isFocused = true
            }
            .onAppear { model.rowAppeared(at: row.index) }
            .contextMenu {
                LogRowContextMenu(commit: row.commit, model: model)
            }
    }

    private func moveSelection(by offset: Int, proxy: ScrollViewProxy) -> KeyPress.Result {
        guard let hash = model.neighborHash(offset: offset) else { return .ignored }
        model.select(hash: hash)
        proxy.scrollTo(hash)
        return .handled
    }
}

/// 行の右クリックメニュー。
struct LogRowContextMenu: View {
    let commit: Commit
    let model: LogWindowModel

    var body: some View {
        Button("ハッシュをコピー") { model.copyHash(of: commit) }
        Divider()
        actionButton(.checkout)
        Divider()
        actionButton(.revert)
        actionButton(.reset)
        actionButton(.cherryPick)
        Divider()
        actionButton(.createBranch)
    }

    private func actionButton(_ action: LogAction) -> some View {
        Button(action.title) { model.perform(action, on: commit) }
    }
}

/// 下段: 左にコミットの詳細と変更ファイル、右に選んだファイルの差分。
struct LogBottomPane: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        HSplitView {
            LogCommitDetailView(model: model)
                .frame(minWidth: 240, idealWidth: 340)
            VStack(spacing: 0) {
                DiffHeaderBar(path: model.selectedFilePath, mode: $model.diffMode)
                Divider()
                if model.isLoadingDetail {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    DiffContentView(file: model.selectedDiff, mode: model.diffMode)
                }
            }
            .frame(minWidth: 320)
        }
    }
}
