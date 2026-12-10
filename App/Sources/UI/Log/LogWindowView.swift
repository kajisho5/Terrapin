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
            if let pathFilter = model.pathFilter, let lineRange = pathFilter.lineRange {
                LogLineRangeNote(path: pathFilter.path, lineRange: lineRange)
                Divider()
            }
            if model.isFilterBarShown {
                LogFilterBar(model: model)
                Divider()
            }
            VSplitView {
                LogHistoryPane(model: model)
                    .frame(minHeight: 140, idealHeight: 340)
                LogBottomPane(model: model)
                    .frame(minHeight: 160, idealHeight: 300)
            }
        }
        .onAppear { model.startIfNeeded() }
        .sheet(isPresented: $model.isStatsShown) {
            if let stats = model.statsModel {
                LogStatsView(model: stats, onClose: { model.isStatsShown = false })
            }
        }
    }
}

/// 行の範囲の履歴（`git log -L`）を出しているときの説明。何を出しているかと、使えない機能とその理由を出す。
struct LogLineRangeNote: View {
    let path: String
    let lineRange: LogLineRange

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tr("\(path) の行 \(lineRange.displayText) を変えたコミットだけを表示しています。差分も、この範囲の中の変更だけです。"))
            Text("この履歴では、表示範囲の切り替え、ハッシュ・変更パス・変更の中身（-S / -G）での検索、統計は使えません（git log -L は、起点が 1 つで、パスの指定と一緒には使えないため）。")
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 11))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.panel)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("log-line-range-note")
    }
}

/// 上の帯でまとめてメニューに移す部品の組。使う頻度の低い組から先に移す。
enum LogToolbarFold: Hashable {
    /// 参照へ移動・表示する列・統計。列は一度決めれば残り、統計と移動はたまにしか使わない。
    case display
    /// 検索語の解釈（文字どおり・正規表現）と大小無視。検索のたびに変えるものではないが、検索欄の近くに置きたいので 2 番目。
    case searchOptions
}

/// 上の帯: 表示範囲、検索、更新。
///
/// 窓が狭いとき・言葉が長いとき（英語、今後の言語）に帯が窓からはみ出さないよう、全部を並べて収まらなければ、
/// 使う頻度の低い組（`LogToolbarFold`）から順に「ほかの項目」のメニューへ移す（ViewThatFits。macOS 13 から）。
/// 表示範囲・検索の対象・検索欄・絞り込み・読み直しは、いつも帯に残す（絞り込みは使っているかをアイコンで示すため）。
/// ViewThatFits は各案の「理想の幅」で収まるかを決めるので、伸び縮みする部品（検索欄・パスの表示）の理想の幅を
/// 最小の幅にそろえる。余った幅は検索欄と、表示範囲の右の空きに配られる。
///
/// メニューの 3 つ（表示範囲・検索の対象・検索語の解釈）は、幅をいま選んでいる名前に合わせる（Menu と fixedSize）。
/// Picker のメニューは最も長い選択肢の幅になるうえ、幅を決めて置くと名前が省略される
/// （日本語の「すべてのブランチ」が「すべてのブラ…」になっていた）。言葉の長い言語では、選んでいない選択肢
/// （ドイツ語の「Einfacher regulärer Ausdruck」など）の幅のために、空きがあるのに部品が「ほかの項目」へ移っていた。
///
/// 幅の見積もり（2026-11-30。画面一覧の実測と、13 ポイントの文字の幅から。帯に使える幅は 窓の幅 − 24）:
/// - 文字に関係なく決まる分は、全部を並べた案で約 453（印 16、検索欄 100、ボタン 5 つで 249、間隔 8 × 11）。
/// - メニューは「文字の幅 + 約 48」、「大小無視」は「文字の幅 + 約 20」。
/// - 幅 976（使える幅 952）で全部を並べた案: 日本語は約 920〜935、英語は約 905。どちらも収まる。
///   韓国語と中国語は約 850〜890 で収まる。
///   ドイツ語・フランス語・スペイン語・イタリア語・ポルトガル語・ロシア語は約 930〜1010 で、収まらないときは
///   表示系の組だけを移した案（約 125 小さい）になる。検索の細かい指定は帯に残る。
/// - 窓の最小幅 640（使える幅 616）では、両方の組を移した案（日本語で約 560）になる。
/// - 長いブランチ名を選ぶと、表示範囲は最大で約 180 になり、幅 976 では表示系の組が移る。
struct LogToolbar: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(folding: [])
            row(folding: [.display])
            row(folding: [.display, .searchOptions])
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.panel)
    }

    private func row(folding folded: Set<LogToolbarFold>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .foregroundStyle(.secondary)
            // 見出しは、いま選んでいる名前の幅に合わせる（省略しない）。長いブランチ名だけは中間を省略して、幅に上限を置く。
            Menu {
                scopeChoices
            } label: {
                Text(scopeTitle.shown)
            }
            .fixedSize()
            .help(tr("表示範囲: \(scopeTitle.full)"))
            // 行の範囲の履歴では、行番号が起点のコミットのものなので、起点を変えさせない。
            .disabled(!model.canChangeScope)
            // 見出しを省略していても、読み上げと画面テストには名前の全体を渡す。
            .accessibilityValue(scopeTitle.full)
            .accessibilityIdentifier("log-scope")

            if let pathFilter = model.pathFilter {
                HStack(spacing: 4) {
                    Image(systemName: pathFilter.isFolder ? "folder" : "doc.text")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(pathFilter.displayText)
                        .font(Theme.monospaced)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                // 長いパスでも、収まるかの判定では 120 として数える（並べたあとは従来どおり縮む）。
                .frame(idealWidth: 120)
                .help(pathFilterHelp(pathFilter))
                // 印と文字を 1 つの部品にまとめる（読み上げでも画面テストでも、この部品からパスの文字を読めるように。
                // まとめないと、識別子が印と文字の両方に付き、先に見つかる印には文字が無い）。
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("log-path-filter")
            }

            Spacer(minLength: 0)

            // 選択肢の一覧は Menu にして、幅をいま選んでいる名前に合わせる（Picker のメニューは最も長い選択肢の幅になり、
            // 「変更行の正規表現（-G）」のぶんだけ帯がいつも広くなって、通常の幅でも部品が「ほかの項目」へ移ってしまう）。
            Menu {
                Picker("検索の対象", selection: searchFieldBinding) {
                    Text("メッセージ").tag(LogSearchField.message)
                    Text("作者").tag(LogSearchField.author)
                    // 行の範囲の履歴では、ハッシュ・変更の中身の検索は使えない（理由は `LogDisplay.isAvailable` と、帯の下の説明）。
                    if model.isAvailable(.hash) {
                        Text("ハッシュ").tag(LogSearchField.hash)
                    }
                    // パスで絞った履歴では、変更パスの検索は使えない（パスの指定を「両方に当たる」で組み合わせられないため）。
                    if model.isAvailable(.path) {
                        Text("変更パス").tag(LogSearchField.path)
                    }
                    if model.isAvailable(.addedOrRemovedText) {
                        Divider()
                        // 変更の中身（差分）を探す。-S は文字の数が変わったコミット、-G は追加・削除した行が正規表現に当たるコミット。
                        Text("増減した文字（-S）").tag(LogSearchField.addedOrRemovedText)
                        Text("変更行の正規表現（-G）").tag(LogSearchField.changedLines)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(searchFieldTitle)
            }
            .fixedSize()
            .help("増減した文字（-S）: その文字の数が増えた・減ったコミットを探します。行を動かしただけのコミットは出ません。変更行の正規表現（-G）: 追加・削除した行が正規表現に当たるコミットを探します。数が変わらなくても出ます。")
            .accessibilityIdentifier("log-search-field")

            TextField(searchPlaceholder, text: searchTextBinding)
                .textFieldStyle(.roundedBorder)
                // 窓が狭いときは検索欄が先に縮む（右端のボタンが窓の外へ押し出されないように）。
                .frame(minWidth: 100, idealWidth: 100, maxWidth: 220)
                .accessibilityIdentifier("log-search")

            if model.isSearchingContent {
                // 変更の中身の検索は、大きなリポジトリでは全部の差分を読むので時間がかかる。進んでいることと、止める手段を出す。
                ProgressView()
                    .controlSize(.small)
                    .help("変更の中身を探しています。大きなリポジトリでは時間がかかります。")
                    .accessibilityIdentifier("log-content-search-progress")
                Button {
                    model.cancelContentSearch()
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .help("変更の中身の検索を中止")
                .accessibilityIdentifier("log-content-search-cancel")
            }

            if !folded.contains(.searchOptions) {
                // 幅をいま選んでいる名前に合わせる（選んでいない長い選択肢のぶんまで広げない）。
                Menu {
                    Picker("検索語の解釈", selection: matchingBinding) {
                        matchingChoices
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Text(model.searchMatching.title)
                }
                .fixedSize()
                .help("メッセージと作者の検索語を、文字どおりに探すか、正規表現として読むか（ハッシュ・変更パスの検索には効きません）")
                .accessibilityIdentifier("log-search-matching")

                Toggle("大小無視", isOn: ignoresCaseBinding)
                    .toggleStyle(.checkbox)
                    .fixedSize()
                    .help("メッセージと作者の検索で、大文字と小文字を区別しません（-i）")
                    .accessibilityIdentifier("log-search-ignore-case")
            }

            if !folded.contains(.display) {
                LogJumpMenu(model: model)
                LogColumnsMenu(model: model)
            }
            if !folded.isEmpty {
                moreMenu(folded: folded)
            }

            Button {
                model.isFilterBarShown.toggle()
            } label: {
                Image(systemName: model.filter.isActive
                    ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .help(model.filter.isActive ? tr("絞り込み（使用中）") : tr("絞り込み（作者・期間・マージ・最初の親）"))
            .accessibilityIdentifier("log-filter-toggle")

            if !folded.contains(.display) {
                Button {
                    model.showStatistics()
                } label: {
                    Image(systemName: "chart.bar.xaxis")
                }
                .disabled(!model.canShowStatistics)
                .help(model.canShowStatistics ? tr("統計（作者ごと・週ごとのコミット数）") : tr("行の範囲の履歴では、統計は使えません。"))
                .accessibilityIdentifier("log-stats-button")
            }

            Button {
                model.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("履歴を読み直す（⌘R）")
            .keyboardShortcut("r", modifiers: .command)
        }
    }

    /// 表示範囲の選択肢（メニューの中身）。
    private var scopeChoices: some View {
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
        .pickerStyle(.inline)
        .labelsHidden()
    }

    /// 表示範囲のメニューの見出し。`shown` は帯に出す文字（長いブランチ名は中間を省略）、`full` は名前の全体。
    /// 「現在のブランチ」「すべてのブランチ」は、どの言語でも省略しない。
    private var scopeTitle: (shown: String, full: String) {
        switch model.scope {
        case .current:
            let title = tr("現在のブランチ")
            return (title, title)
        case .all:
            let title = tr("すべてのブランチ")
            return (title, title)
        case .branch(let fullName):
            let title = LogDisplay.scopeBranchTitle(fullName, branches: model.branches)
            return (LogDisplay.shortenedInMiddle(title, limit: LogDisplay.scopeTitleLimit), title)
        }
    }

    private var matchingChoices: some View {
        ForEach(LogSearchMatching.allCases, id: \.self) { matching in
            Text(matching.title).tag(matching)
        }
    }

    /// 帯からはずした部品をまとめるメニュー。中身は帯にあったときと同じ操作（同じ状態を読み書きする）。
    private func moreMenu(folded: Set<LogToolbarFold>) -> some View {
        Menu {
            if folded.contains(.searchOptions) {
                Picker("検索語の解釈", selection: matchingBinding) {
                    matchingChoices
                }
                .accessibilityIdentifier("log-more-search-matching")
                Toggle("大小無視", isOn: ignoresCaseBinding)
                    .accessibilityIdentifier("log-more-ignore-case")
                Divider()
            }
            if folded.contains(.display) {
                Menu("参照へ移動") {
                    LogJumpMenuItems(model: model)
                }
                .disabled(model.jumpTargets.isEmpty)
                .accessibilityIdentifier("log-more-jump")
                Menu("表示する列") {
                    LogColumnsMenuItems(model: model)
                }
                .accessibilityIdentifier("log-more-columns")
                Button("統計") {
                    model.showStatistics()
                }
                .disabled(!model.canShowStatistics)
                .accessibilityIdentifier("log-more-stats")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .fixedSize()
        .help("ほかの項目（窓が狭いため、ここにまとめています）")
        .accessibilityIdentifier("log-toolbar-more")
    }

    private func pathFilterHelp(_ pathFilter: LogPathFilter) -> String {
        if let lineRange = pathFilter.lineRange {
            return tr("このファイルの行 \(lineRange.displayText) の履歴だけを表示しています: \(pathFilter.path)")
        }
        return pathFilter.isFolder ? tr("このフォルダの履歴だけを表示しています: \(pathFilter.path)") : tr("このファイルの履歴だけを表示しています: \(pathFilter.path)")
    }

    private var scopeBinding: Binding<LogScopeChoice> {
        Binding(get: { model.scope }, set: { model.changeScope($0) })
    }

    private var searchFieldTitle: String {
        switch model.searchField {
        case .message: return tr("メッセージ")
        case .author: return tr("作者")
        case .hash: return tr("ハッシュ")
        case .path: return tr("変更パス")
        case .addedOrRemovedText: return tr("増減した文字（-S）")
        case .changedLines: return tr("変更行の正規表現（-G）")
        }
    }

    private var searchPlaceholder: String {
        switch model.searchField {
        case .message: return tr("メッセージを検索")
        case .author: return tr("作者を検索")
        case .hash: return tr("ハッシュ（4 文字以上）")
        case .path: return tr("変更したパスの一部")
        case .addedOrRemovedText: return tr("増えた・減った文字")
        case .changedLines: return tr("変更行に当たる正規表現")
        }
    }

    private var matchingBinding: Binding<LogSearchMatching> {
        Binding(get: { model.searchMatching }, set: { model.setSearchMatching($0) })
    }

    private var ignoresCaseBinding: Binding<Bool> {
        Binding(get: { model.searchIgnoresCase }, set: { model.setSearchIgnoresCase($0) })
    }

    private var searchFieldBinding: Binding<LogSearchField> {
        Binding(get: { model.searchField }, set: { model.changeSearchField($0) })
    }

    private var searchTextBinding: Binding<String> {
        Binding(get: { model.searchText }, set: { model.updateSearchText($0) })
    }
}

/// 上の帯の「参照へ移動」。ブランチやタグを選ぶと、その行まで読み進めて選ぶ。
struct LogJumpMenu: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        Menu {
            LogJumpMenuItems(model: model)
        } label: {
            Image(systemName: "arrow.down.to.line")
        }
        .fixedSize()
        .disabled(model.jumpTargets.isEmpty)
        .help("参照へ移動（ブランチやタグの指すコミットの行まで読み進めて選びます）")
        .accessibilityIdentifier("log-jump-menu")
    }
}

/// 「参照へ移動」のメニューの中身（帯のボタンと、狭いときの「ほかの項目」の両方で使う）。
struct LogJumpMenuItems: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        section(tr("ローカルブランチ"), kind: .localBranch)
        section(tr("リモートブランチ"), kind: .remoteBranch)
        section(tr("タグ"), kind: .tag)
    }

    @ViewBuilder
    private func section(_ title: String, kind: LogJumpTarget.Kind) -> some View {
        let targets = model.jumpTargets.filter { $0.kind == kind }
        if !targets.isEmpty {
            Section(title) {
                ForEach(targets) { target in
                    Button(target.name) { model.jump(toRef: target) }
                }
            }
        }
    }
}

/// 上の帯の「表示する列」。設定は UserDefaults に残る。
struct LogColumnsMenu: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        Menu {
            LogColumnsMenuItems(model: model)
        } label: {
            Image(systemName: "rectangle.split.3x1")
        }
        .fixedSize()
        .help("表示する列")
        .accessibilityIdentifier("log-columns-menu")
    }
}

/// 「表示する列」のメニューの中身（帯のボタンと、狭いときの「ほかの項目」の両方で使う）。
struct LogColumnsMenuItems: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        toggle(.author)
        toggle(.date)
        toggle(.hash)
        if model.hasIssueColumn {
            toggle(.issue)
        }
    }

    private func toggle(_ column: LogColumn) -> some View {
        Toggle(tr("\(column.title)の列"), isOn: Binding(
            get: { model.columns.isShown(column) }, set: { model.setColumn(column, shown: $0) }
        ))
    }
}

/// 部分クローンのリポジトリで、読み取りが通信を起こすことを知らせる 1 行（履歴と Blame の画面で使う）。
struct PartialCloneNoticeBar: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "arrow.down.circle")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
    }
}

/// 中段: 履歴の表。
struct LogHistoryPane: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        let graphWidth = model.showsGraph ? LogLayout.graphWidth(columnCount: model.graphColumnCount) : LogLayout.leadingInset
        VStack(spacing: 0) {
            LogColumnHeader(graphWidth: graphWidth, columns: model.columns, showsIssue: model.showsIssueColumn)
            Divider()
            if let bugtraqError = model.bugtraqErrorText {
                Text(bugtraqError)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.removedText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("log-bugtraq-error")
                Divider()
            }
            if let notice = model.partialCloneNotice {
                PartialCloneNoticeBar(text: notice)
                    .accessibilityIdentifier("log-partial-clone-notice")
                Divider()
            }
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
            Text(model.isShowingFilteredResults ? tr("条件に合うコミットはありません。") : tr("コミットはまだありません。"))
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
            .onChange(of: model.scrollTarget) {
                // 親へ移ったときなど、選んだ行が見えるところまで動かす。
                guard let target = model.scrollTarget else { return }
                proxy.scrollTo(target, anchor: .center)
                model.scrollTargetHandled()
            }
        }
        .accessibilityIdentifier("log-table")
    }

    private func rowView(_ row: LogRow) -> some View {
        LogRowView(
            row: row, graphWidth: graphWidth, isSelected: row.id == model.selectedHash, isFocused: isFocused,
            isMarked: row.id == model.markedHash, columns: model.columns, showsIssue: model.showsIssueColumn
        )
            .onTapGesture {
                // ⌘ を押しながらのクリックは、比べる相手に選ぶ（選択中のコミットと 2 つで比べるため）。
                if NSEvent.modifierFlags.contains(.command) {
                    model.toggleMark(hash: row.id)
                } else {
                    model.select(hash: row.id)
                }
                isFocused = true
            }
            .onAppear { model.rowAppeared(at: row.index) }
            .contextMenu {
                LogRowContextMenu(commit: row.commit, issues: row.issues, model: model)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("log-row-\(row.id)")
    }

    private func moveSelection(by offset: Int, proxy: ScrollViewProxy) -> KeyPress.Result {
        guard let hash = model.neighborHash(offset: offset) else { return .ignored }
        model.select(hash: hash)
        proxy.scrollTo(hash)
        return .handled
    }
}

/// 行のショートカットメニュー。
struct LogRowContextMenu: View {
    let commit: Commit
    /// その行のメッセージから拾った課題番号。
    var issues: [BugtraqIssueReference] = []
    let model: LogWindowModel

    var body: some View {
        Button("ハッシュをコピー") { model.copyHash(of: commit) }
            .accessibilityIdentifier("log-menu-copy-hash")
        Button("メッセージをコピー") { model.copyMessage(of: commit) }
            .accessibilityIdentifier("log-menu-copy-message")
        Divider()
        actionButton(.compareWithParent)
        actionButton(.compareWithWorkingTree)
        compareButtons
        Divider()
        actionButton(.browse)
        actionButton(.exportPatch)
        Divider()
        actionButton(.checkout)
        actionButton(.createBranch)
        actionButton(.createTag)
        Divider()
        actionButton(.revert)
        actionButton(.cherryPick)
        actionButton(.reset)
        Divider()
        rebaseButtons
        issueButtons
        remoteButtons
    }

    /// リモート（origin）のコミットのページ。ホスティングの種類が分からないリモートでは出さない。
    @ViewBuilder
    private var remoteButtons: some View {
        if let url = model.remoteCommitURL(commit) {
            Divider()
            Button("リモートでコミットを開く") { model.openRemotePage(url) }
                .help("origin のコミットのページをブラウザで開きます。まだ Push していないコミットのページはありません。")
                .accessibilityIdentifier("log-menu-open-remote")
            Button("リモートのリンクをコピー") { model.copyRemoteLink(url) }
                .accessibilityIdentifier("log-menu-copy-remote-link")
        }
    }

    /// 対話式 Rebase の画面を、載せ替え先を入れた状態か、該当の行を Squash / Reword にした状態で開く。
    @ViewBuilder
    private var rebaseButtons: some View {
        Button("このコミットを載せ替え先にして Rebase...") { model.openRebase(model.ontoPreset(for: commit)) }
            .help("このコミットを載せ替え先にして、Rebase の画面を開きます。現在のブランチの中のコミットなら、それより後のコミットが対象になります。")
            .accessibilityIdentifier("log-menu-rebase-onto")
        let previous = model.squashIntoParentPreset(for: commit)
        Button("ひとつ前のコミットとまとめる（Squash）...") {
            if let previous { model.openRebase(previous) }
        }
        .disabled(previous == nil)
        .help(model.squashIntoParentProblemText(for: commit) ?? tr("このコミットをひとつ前のコミットにまとめる指定で、Rebase の画面を開きます。"))
        .accessibilityIdentifier("log-menu-squash-previous")
        let squash = model.squashPreset(for: commit)
        Button("このコミットからここまでを 1 つにまとめる（Squash）...") {
            if let squash { model.openRebase(squash) }
        }
        .disabled(squash == nil)
        .help("選択中の行と、比較の相手に選んだ行（またはショートカットメニューを開いた行）の間の、一続きのコミットを 1 つにまとめます。")
        .accessibilityIdentifier("log-menu-squash")
        let reword = model.rewordPreset(for: commit)
        Button("このコミットのメッセージを修正（Reword）...") {
            if let reword { model.openRebase(reword) }
        }
        .disabled(reword == nil)
        .accessibilityIdentifier("log-menu-reword")
    }

    /// メッセージに課題番号があれば「課題を開く」。番号が複数なら番号ごとに出す。
    @ViewBuilder
    private var issueButtons: some View {
        let openable = issues.filter { $0.url != nil }
        if !openable.isEmpty {
            Divider()
            ForEach(openable, id: \.id) { issue in
                Button(openable.count == 1 ? tr("課題を開く（\(issue.id)）") : tr("課題 \(issue.id) を開く")) { model.openIssue(issue) }
                    .accessibilityIdentifier("log-menu-open-issue-\(issue.id)")
            }
        }
    }

    /// 2 つ選んで比べる。ショートカットメニューを開いた行が選択中か印の行なら、その 2 つを、そうでなければ選択中の行と比べる。
    @ViewBuilder
    private var compareButtons: some View {
        let pair = pairForComparison
        Button("選んだ 2 つを比較") {
            if let pair { model.onCompare(pair.base, pair.target) }
        }
        .disabled(pair == nil)
        .help("1 つを選び、もう 1 つを ⌘ クリックで選ぶと比べられます。")
        .accessibilityIdentifier("log-menu-compare-two")
        if model.markedHash == commit.hash {
            Button("比較の相手から外す") { model.clearMark() }
                .accessibilityIdentifier("log-menu-unmark")
        } else if model.selectedHash != commit.hash {
            Button("比較の相手に選ぶ") { model.mark(hash: commit.hash) }
                .accessibilityIdentifier("log-menu-mark")
        }
    }

    private var pairForComparison: (base: String, target: String)? {
        if commit.hash == model.selectedHash || commit.hash == model.markedHash {
            return model.markedComparison
        }
        // 選択中でも印でもない行をショートカットメニューを開いたときは、選択中の行と比べる。
        guard let selected = model.selectedHash,
              let selectedIndex = model.rows.firstIndex(where: { $0.id == selected }),
              let index = model.rows.firstIndex(where: { $0.id == commit.hash })
        else { return nil }
        return LogDisplay.comparisonOrder((selected, selectedIndex), (commit.hash, index))
    }

    private func actionButton(_ action: LogAction) -> some View {
        Button(action.title) { model.perform(action, on: commit) }
            .disabled(!action.isAvailable(for: commit))
            .accessibilityIdentifier("log-menu-" + action.rawValue)
    }
}

/// 絞り込みの帯: 作者、期間、マージを隠す、最初の親だけ。
struct LogFilterBar: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Text("作者")
                    .foregroundStyle(.secondary)
                TextField("名前かメールアドレス", text: authorBinding)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 160)
                    .accessibilityIdentifier("log-filter-author")
            }

            dayField(title: tr("開始日"), day: model.filter.startDay, identifier: "log-filter-start") { model.setStartDay($0) }
            dayField(title: tr("終了日"), day: model.filter.endDay, identifier: "log-filter-end") { model.setEndDay($0) }

            Toggle("マージを隠す", isOn: Binding(get: { model.filter.hidesMerges }, set: { model.setHidesMerges($0) }))
                .toggleStyle(.checkbox)
                .help("マージコミットを一覧に出しません（--no-merges）。")
                .accessibilityIdentifier("log-filter-hide-merges")
            Toggle("最初の親だけ", isOn: Binding(get: { model.filter.firstParentOnly }, set: { model.setFirstParentOnly($0) }))
                .toggleStyle(.checkbox)
                .help("マージで取り込んだブランチ側のコミットを辿りません（--first-parent）。")
                .accessibilityIdentifier("log-filter-first-parent")

            Spacer(minLength: 8)

            Button("条件をクリア") { model.clearFilter() }
                .disabled(!model.filter.isActive)
                .accessibilityIdentifier("log-filter-clear")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Theme.panel)
    }

    private var authorBinding: Binding<String> {
        Binding(get: { model.filter.author }, set: { model.updateFilterAuthor($0) })
    }

    /// 日付の欄。チェックを外しているあいだは絞り込まない。
    private func dayField(
        title: String, day: Date?, identifier: String, set: @escaping (Date?) -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Toggle(title, isOn: Binding(get: { day != nil }, set: { set($0 ? Date() : nil) }))
                .toggleStyle(.checkbox)
                .accessibilityIdentifier(identifier + "-toggle")
            DatePicker(title, selection: Binding(get: { day ?? Date() }, set: { set($0) }), displayedComponents: [.date])
                .labelsHidden()
                .fixedSize()
                .disabled(day == nil)
                .accessibilityIdentifier(identifier)
        }
    }
}

/// 下段: 左にコミットの詳細と変更ファイル、右に選んだファイルの差分。
struct LogBottomPane: View {
    @Bindable var model: LogWindowModel

    var body: some View {
        HSplitView {
            // HSplitView の最初の割り方は、idealWidth を使うとは資料に書かれていない。実機の画面一覧では、Commit 画面・
            // リビジョングラフは半々、この画面（VSplitView の中）は左が minWidth（240）になっていた。確かに守られるのは
            // minWidth だけなので、詳細の値（40 桁のハッシュなど）が 2 行までで省略されずに収まる幅を最小幅にする
            // （300 = 値の欄 196 + 見出し 72 + 間 8 + 余白 24。右の最小幅 320 と合わせても窓の最小幅 640 に収まる）。
            LogCommitDetailView(model: model)
                .frame(minWidth: 300, idealWidth: 340, maxWidth: 420)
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
            .frame(minWidth: 320, maxWidth: .infinity)
        }
    }
}
