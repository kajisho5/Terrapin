import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Browse All Refs（参照ブラウザ）の状態。
@Observable
final class RefBrowserModel {
    enum RowKind: Equatable {
        case local
        case remote
        case tag
    }

    struct Row: Identifiable, Equatable {
        let id: String              // 参照の完全な名前（refs/heads/main など）
        let kind: RowKind
        let name: String            // 短い名前（main、origin/main、v1.0）
        let hash: String
        let upstream: String?
        let isCurrent: Bool
        let isAnnotatedTag: Bool
        /// リモートのブランチの、リモート名（左の一覧の分け方に使う）。
        let remoteGroup: String?
    }

    struct Category: Identifiable, Hashable {
        let id: String              // "local"、"remote:origin"、"tags"
        let title: String
        let symbol: String
        let count: Int
    }

    enum DeleteResult {
        case deleted
        case needsForce
        case failed
    }

    private(set) var localRows: [Row] = []
    private(set) var remoteRows: [Row] = []
    private(set) var tagRows: [Row] = []
    private(set) var remoteNames: [String] = []
    private(set) var currentBranch: String?
    private(set) var aheadBehind: [String: HistoryOperations.AheadBehind] = [:]
    private(set) var aheadBehindErrors: [String: String] = [:]
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var hint: String?
    var categoryID: String? = "local"
    var selection: String?
    var filter = ""

    let root: String
    private let runner: GitRunner
    private let operations: RepositoryOperations
    private let history: HistoryOperations
    private let queue: RepositoryQueue
    private var requestedAheadBehind: Set<String> = []

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.runner = runner
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.history = HistoryOperations(root: root, runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var categories: [Category] {
        var result = [Category(id: "local", title: tr("ローカルブランチ"), symbol: "arrow.triangle.branch", count: localRows.count)]
        for group in remoteGroups {
            let count = remoteRows.filter { $0.remoteGroup == group }.count
            result.append(Category(id: "remote:" + group, title: group, symbol: "network", count: count))
        }
        result.append(Category(id: "tags", title: tr("タグ"), symbol: "tag", count: tagRows.count))
        return result
    }

    /// リモートのブランチの分け方。登録済みのリモートの順に、登録の無いもの（消したリモートの残り）は後ろに。
    var remoteGroups: [String] {
        var groups = remoteNames
        for row in remoteRows {
            if let group = row.remoteGroup, !groups.contains(group) { groups.append(group) }
        }
        return groups
    }

    var selectedCategoryKind: RowKind {
        guard let categoryID else { return .local }
        if categoryID == "tags" { return .tag }
        return categoryID.hasPrefix("remote:") ? .remote : .local
    }

    var visibleRows: [Row] {
        let rows: [Row]
        switch selectedCategoryKind {
        case .local:
            rows = localRows
        case .tag:
            rows = tagRows
        case .remote:
            let group = String((categoryID ?? "").dropFirst("remote:".count))
            rows = remoteRows.filter { $0.remoteGroup == group }
        }
        return RefNames.filtered(rows, by: filter, name: { $0.name })
    }

    /// 上流に選べる候補（リモートのブランチの短い名前）。
    var upstreamCandidates: [String] { remoteRows.map(\.name) }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        errorText = nil
        hint = nil
        await reload()
    }

    /// 一覧を読み直す。表示中のエラーは、読み直しが失敗したときだけ書き換える。
    @MainActor
    private func reload() async {
        isLoading = true
        do {
            let list = try await LogService(runner: runner).branches(root: root)
            let tags = try await history.tags()
            let remotes = try await history.remotes().map(\.name)
            remoteNames = remotes
            currentBranch = list.current
            localRows = list.local.map {
                Row(
                    id: $0.fullName, kind: .local, name: $0.name, hash: $0.commitHash, upstream: $0.upstream,
                    isCurrent: $0.isCurrent, isAnnotatedTag: false, remoteGroup: nil
                )
            }
            remoteRows = list.remote.map { branch in
                let group = RefNames.splitRemoteBranch(branch.name, remotes: remotes)?.remote
                    ?? String(branch.name.split(separator: "/").first ?? Substring(branch.name))
                return Row(
                    id: branch.fullName, kind: .remote, name: branch.name, hash: branch.commitHash, upstream: nil,
                    isCurrent: false, isAnnotatedTag: false, remoteGroup: group
                )
            }
            tagRows = tags.map {
                Row(
                    id: "refs/tags/" + $0.name, kind: .tag, name: $0.name, hash: $0.targetHash, upstream: nil,
                    isCurrent: false, isAnnotatedTag: $0.isAnnotated, remoteGroup: nil
                )
            }
            aheadBehind = [:]
            aheadBehindErrors = [:]
            requestedAheadBehind = []
            if let categoryID, !categories.contains(where: { $0.id == categoryID }) { self.categoryID = "local" }
        } catch {
            errorText = CommitWindowModel.describe(error)
        }
        isLoading = false
    }

    /// 見えた行の、上流との差を読みにいく（1 行につき 1 回）。
    func requestAheadBehind(for row: Row) {
        guard row.kind == .local, row.upstream != nil, !requestedAheadBehind.contains(row.name) else { return }
        requestedAheadBehind.insert(row.name)
        let history = self.history
        let name = row.name
        Task { @MainActor [weak self] in
            do {
                // 上流は完全な名前で読む（`refs/heads/<名前>@{upstream}` は git が解決できない。Issue #107）。
                guard let value = try await history.aheadBehindUpstream(ofBranch: name) else { return }
                self?.aheadBehind[name] = value
            } catch {
                // 上流が消えている（fetch --prune のあとなど）ことが多い。行に印を付け、詳細は行の説明に出す。
                self?.aheadBehindErrors[name] = CommitWindowModel.describe(error)
            }
        }
    }

    // MARK: - 操作

    @MainActor
    func switchTo(_ row: Row) async {
        let operations = self.operations
        let ok = await perform {
            switch row.kind {
            case .local:
                try await operations.switchBranch(name: row.name)
            case .remote:
                _ = try await operations.createTrackingBranch(remoteBranch: row.name, localName: nil, switchTo: true)
            case .tag:
                try await operations.switchDetached(to: row.id)
            }
        }
        if !ok, await refsRepositoryHasLocalChanges(root: root, runner: runner) {
            hint = tr("未コミットの変更があるため切り替えられなかった可能性があります。先に Stash か Commit をしてください。")
        }
    }

    /// 新しい名前のだめな理由。使えるなら nil。
    func renameProblem(_ row: Row, to newName: String) -> String? {
        let others = localRows.map(\.name).filter { $0 != row.name }
        return RefNameValidator.problem(newName, kind: .branch, existing: others)?.message
    }

    @MainActor
    func rename(_ row: Row, to newName: String) async {
        if let problem = renameProblem(row, to: newName) {
            errorText = problem
            return
        }
        let history = self.history
        _ = await perform { try await history.renameBranch(row.name, to: newName) }
    }

    @MainActor
    func deleteBranch(_ row: Row, force: Bool) async -> DeleteResult {
        isWorking = true
        errorText = nil
        hint = nil
        let history = self.history
        var result = DeleteResult.deleted
        // 直前の操作を取り消せるように、先端と上流の設定を控える（Undo Last Operation）。
        let recorder = OperationRecorder.forApp(root: root, runner: runner)
        do {
            try await queue.write(root: root) {
                try await recorder.record(.branchDelete(name: row.name)) { try await history.deleteBranch(row.name, force: force) }
            }
        } catch let error as HistoryError {
            if case .branchNotFullyMerged = error {
                result = .needsForce
            } else {
                errorText = CommitWindowModel.describe(error)
                result = .failed
            }
        } catch {
            errorText = CommitWindowModel.describe(error)
            result = .failed
        }
        isWorking = false
        await reload()
        return result
    }

    @MainActor
    func setUpstream(_ row: Row, upstream: String) async {
        let history = self.history
        _ = await perform { try await history.setUpstream(branch: row.name, upstream: upstream) }
    }

    @MainActor
    func unsetUpstream(_ row: Row) async {
        let history = self.history
        _ = await perform { try await history.unsetUpstream(branch: row.name) }
    }

    /// リモートのブランチの、リモート名とブランチ名。分けられなければ nil。
    func remoteParts(_ row: Row) -> RemoteBranchName? {
        RefNames.splitRemoteBranch(row.name, remotes: remoteNames)
    }

    @MainActor
    func deleteRemoteBranch(_ row: Row) async {
        guard let parts = remoteParts(row) else {
            errorText = tr("「\(row.name)」のリモートが登録されていないため、リモート側を削除できません。")
            return
        }
        let history = self.history
        // 相手のリポジトリを変える操作は取り消せない。「直前の操作」を正しく示すために控える。
        let recorder = OperationRecorder.forApp(root: root, runner: runner)
        _ = await perform {
            try await recorder.record(.remoteDelete(name: row.name)) {
                try await history.deleteRemoteBranch(parts.branch, remote: parts.remote)
            }
        }
    }

    @MainActor
    func pushTag(_ row: Row, remote: String) async {
        let history = self.history
        let recorder = OperationRecorder.forApp(root: root, runner: runner)
        _ = await perform { try await recorder.record(.push) { try await history.pushTag(name: row.name, remote: remote) } }
    }

    @MainActor
    func deleteTag(_ row: Row) async {
        let history = self.history
        _ = await perform { try await history.deleteTag(name: row.name) }
    }

    @MainActor
    func deleteRemoteTag(_ row: Row, remote: String) async {
        let history = self.history
        let recorder = OperationRecorder.forApp(root: root, runner: runner)
        _ = await perform {
            try await recorder.record(.remoteDelete(name: row.name)) {
                try await history.deleteRemoteTag(name: row.name, remote: remote)
            }
        }
    }

    /// 書き込みを順番待ちに通して実行し、終わったら一覧を読み直す。
    /// - Returns: 成功したら true。失敗の内容は `errorText` に入れる。
    @MainActor
    private func perform(_ operation: @escaping @Sendable () async throws -> Void) async -> Bool {
        isWorking = true
        errorText = nil
        hint = nil
        var succeeded = true
        do {
            try await queue.write(root: root) { try await operation() }
        } catch {
            errorText = CommitWindowModel.describe(error)
            succeeded = false
        }
        isWorking = false
        await reload()
        return succeeded
    }
}

struct RefBrowserView: View {
    @Bindable var model: RefBrowserModel
    /// 「履歴を開く」で、参照の完全な名前（refs/heads/main など）を知らせる。
    let onShowLog: (String) -> Void
    /// 「HEAD との差分を見る」で、比べる元（選んだ参照の完全な名前）と比べる先（HEAD）を知らせる。
    let onCompare: (_ base: String, _ target: String) -> Void
    /// タグの「Push...」で、そのタグを送る Push 画面を開く（引数はタグの短い名前）。
    /// nil なら、リモートを選んですぐに送る（Push 画面は開かない）。
    var onPushTag: ((String) -> Void)? = nil
    /// 上の帯の「Clean Up Branches...」で、取り込み済みのブランチの掃除の画面を開く。nil ならボタンを出さない。
    var onCleanup: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            RefBrowserTopBar(model: model, onCleanup: onCleanup)
            Divider()
            HSplitView {
                RefCategoryList(model: model)
                    .frame(minWidth: 170, idealWidth: 210, maxWidth: 300)
                RefRowList(model: model, onShowLog: onShowLog, onCompare: onCompare, onPushTag: onPushTag)
                    .frame(minWidth: 420, maxWidth: .infinity)
            }
            if let errorText = model.errorText {
                Divider()
                RefErrorBox(text: errorText, hint: model.hint)
            }
        }
        .task { await model.load() }
    }
}

private struct RefBrowserTopBar: View {
    @Bindable var model: RefBrowserModel
    let onCleanup: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            BranchPill(name: model.currentBranch)
            TextField("名前で絞り込み", text: $model.filter)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
            Spacer(minLength: 8)
            if model.isWorking || model.isLoading {
                ProgressView().controlSize(.small)
            }
            if let onCleanup {
                Button("Clean Up Branches...") { onCleanup() }
                    .help("取り込み済みの手元のブランチを、選んでまとめて削除します。")
                    .accessibilityIdentifier("ref-browser-cleanup")
            }
            Button {
                Task { await model.load() }
            } label: {
                Label("再読み込み", systemImage: "arrow.clockwise")
            }
            .disabled(model.isWorking)
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }
}

private struct RefCategoryList: View {
    @Bindable var model: RefBrowserModel

    var body: some View {
        List(selection: $model.categoryID) {
            ForEach(model.categories) { category in
                HStack(spacing: 8) {
                    Image(systemName: category.symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    Text(category.title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityIdentifier("ref-category-\(category.id)")
                    Spacer(minLength: 4)
                    Text("\(category.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(height: 22)
            }
        }
        .listStyle(.plain)
        .background(Theme.panel)
    }
}

private struct RefRowList: View {
    @Bindable var model: RefBrowserModel
    let onShowLog: (String) -> Void
    let onCompare: (String, String) -> Void
    let onPushTag: ((String) -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            RefColumnHeader(kind: model.selectedCategoryKind)
            Divider()
            if model.isLoading && model.localRows.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.visibleRows.isEmpty {
                Text("表示するものはありません。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $model.selection) {
                    ForEach(model.visibleRows) { row in
                        RefRowView(row: row, aheadBehind: model.aheadBehind[row.name], aheadBehindError: model.aheadBehindErrors[row.name])
                            .onAppear { model.requestAheadBehind(for: row) }
                            .contextMenu {
                                RefRowMenu(model: model, row: row, onShowLog: onShowLog, onCompare: onCompare, onPushTag: onPushTag)
                            }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}

private enum RefColumns {
    static let hash: CGFloat = 80
    static let upstream: CGFloat = 170
    static let difference: CGFloat = 80
}

private struct RefColumnHeader: View {
    let kind: RefBrowserModel.RowKind

    var body: some View {
        HStack(spacing: 8) {
            Text("名前").frame(maxWidth: .infinity, alignment: .leading)
            Text("コミット").frame(width: RefColumns.hash, alignment: .leading)
            switch kind {
            case .local:
                Text("上流").frame(width: RefColumns.upstream, alignment: .leading)
                Text("差").frame(width: RefColumns.difference, alignment: .leading)
            case .remote:
                EmptyView()
            case .tag:
                Text("種類").frame(width: RefColumns.upstream, alignment: .leading)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 26)
        .background(Theme.panel)
    }
}

private struct RefRowView: View {
    let row: RefBrowserModel.Row
    let aheadBehind: HistoryOperations.AheadBehind?
    let aheadBehindError: String?

    var body: some View {
        HStack(spacing: 8) {
            nameLabel.frame(maxWidth: .infinity, alignment: .leading)
            Text(RefNames.shortHash(row.hash))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: RefColumns.hash, alignment: .leading)
            switch row.kind {
            case .local:
                Text(row.upstream ?? "—")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(row.upstream == nil ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: RefColumns.upstream, alignment: .leading)
                differenceLabel.frame(width: RefColumns.difference, alignment: .leading)
            case .remote:
                EmptyView()
            case .tag:
                Text(row.isAnnotatedTag ? tr("注釈つき") : tr("軽量"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: RefColumns.upstream, alignment: .leading)
            }
        }
        .frame(height: 22)
    }

    private var nameLabel: some View {
        HStack(spacing: 6) {
            if row.isCurrent {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                    .help("現在のブランチ")
            }
            Text(row.name)
                .font(Theme.monospaced)
                .fontWeight(row.isCurrent ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(row.name)
                .accessibilityIdentifier("ref-row-\(row.name)")
        }
    }

    @ViewBuilder
    private var differenceLabel: some View {
        if row.upstream == nil {
            Text("")
        } else if let aheadBehind {
            Text(RefNames.aheadBehindText(ahead: aheadBehind.ahead, behind: aheadBehind.behind))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        } else if let aheadBehindError {
            Text("取得できません")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .help(aheadBehindError)
        } else {
            Text("…")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }
}

/// 行のショートカットメニューの中身。取り消せない操作は確認してから実行する。
private struct RefRowMenu: View {
    let model: RefBrowserModel
    let row: RefBrowserModel.Row
    let onShowLog: (String) -> Void
    let onCompare: (String, String) -> Void
    let onPushTag: ((String) -> Void)?

    var body: some View {
        switch row.kind {
        case .local: localItems
        case .remote: remoteItems
        case .tag: tagItems
        }
        Divider()
        Button("履歴を開く") { onShowLog(row.id) }
        // 選んだ参照から見た、いまの HEAD までの変更。現在のブランチ自身とは差が無いので選べない。
        Button("HEAD との差分を見る") { onCompare(row.id, "HEAD") }
            .disabled(row.isCurrent)
        Button("名前をコピー") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(row.name, forType: .string)
        }
    }

    @ViewBuilder
    private var localItems: some View {
        Button("Switch") { Task { await model.switchTo(row) } }
            .disabled(row.isCurrent)
        Button("名前を変更...") { rename() }
        Button("削除...") { deleteBranch() }
            .disabled(row.isCurrent)
        Divider()
        Button("上流を設定...") { setUpstream() }
            .disabled(model.upstreamCandidates.isEmpty)
        Button("上流の設定を解除") { Task { await model.unsetUpstream(row) } }
            .disabled(row.upstream == nil)
    }

    @ViewBuilder
    private var remoteItems: some View {
        Button("Switch（追跡ブランチを作る）") { Task { await model.switchTo(row) } }
        Divider()
        Button("リモート側を削除...") { deleteRemoteBranch() }
    }

    @ViewBuilder
    private var tagItems: some View {
        Button("Switch（detached HEAD）") { Task { await model.switchTo(row) } }
        Divider()
        Button("Push...") { pushTag() }
            .disabled(model.remoteNames.isEmpty)
        Button("削除...") { deleteTag() }
        Button("リモート側を削除...") { deleteRemoteTag() }
            .disabled(model.remoteNames.isEmpty)
    }

    // MARK: - 確認と入力

    private func rename() {
        guard let newName = RefPrompts.askText(
            title: tr("ブランチ「\(row.name)」の名前を変更"),
            message: tr("新しい名前を入力してください。"),
            initial: row.name, actionTitle: tr("変更", context: "ボタン")
        ), newName != row.name else { return }
        Task { await model.rename(row, to: newName) }
    }

    private func deleteBranch() {
        guard RefPrompts.confirm(
            title: tr("ブランチ「\(row.name)」を削除しますか？"),
            message: tr("手元のブランチを削除します。リモート側のブランチは残ります。"),
            actionTitle: tr("削除")
        ) else { return }
        let model = self.model
        let row = self.row
        Task { @MainActor in
            let result = await model.deleteBranch(row, force: false)
            guard result == .needsForce else { return }
            let force = RefPrompts.confirm(
                title: tr("「\(row.name)」はマージされていません。強制的に削除しますか？"),
                message: tr("このブランチにしかないコミットがあります。削除すると、それらのコミットを辿りにくくなります。この操作は取り消せません。"),
                actionTitle: tr("強制的に削除")
            )
            if force { _ = await model.deleteBranch(row, force: true) }
        }
    }

    private func setUpstream() {
        let candidates = model.upstreamCandidates
        let guess = row.upstream ?? candidates.first { $0.hasSuffix("/" + row.name) }
        guard let upstream = RefPrompts.choose(
            title: tr("「\(row.name)」の上流を設定"),
            message: tr("追跡するリモートのブランチを選んでください。"),
            options: candidates, initial: guess, actionTitle: tr("設定")
        ) else { return }
        Task { await model.setUpstream(row, upstream: upstream) }
    }

    private func deleteRemoteBranch() {
        guard let parts = model.remoteParts(row) else {
            Task { await model.deleteRemoteBranch(row) }   // 登録の無いリモート。理由を画面に出す。
            return
        }
        guard RefPrompts.confirm(
            title: tr("リモート「\(parts.remote)」のブランチ「\(parts.branch)」を削除しますか？"),
            message: tr("サーバー上のブランチを削除します。他の人もこのブランチを使っている場合、その人たちからも見えなくなります。この操作は取り消せません。"),
            actionTitle: tr("リモート側を削除")
        ) else { return }
        Task { await model.deleteRemoteBranch(row) }
    }

    private func chooseRemote(title: String, actionTitle: String) -> String? {
        let names = model.remoteNames
        if names.count == 1 { return names[0] }
        return RefPrompts.choose(
            title: title, message: tr("リモートを選んでください。"),
            options: names, initial: names.contains("origin") ? "origin" : names.first, actionTitle: actionTitle
        )
    }

    private func pushTag() {
        if let onPushTag {
            onPushTag(row.name)
            return
        }
        guard let remote = chooseRemote(title: tr("タグ「\(row.name)」を Push"), actionTitle: "Push") else { return }
        Task { await model.pushTag(row, remote: remote) }
    }

    private func deleteTag() {
        guard RefPrompts.confirm(
            title: tr("タグ「\(row.name)」を削除しますか？"),
            message: tr("手元のタグを削除します。リモートに送ったタグは残ります。"),
            actionTitle: tr("削除")
        ) else { return }
        Task { await model.deleteTag(row) }
    }

    private func deleteRemoteTag() {
        guard let remote = chooseRemote(title: tr("リモートのタグ「\(row.name)」を削除"), actionTitle: tr("次へ")) else { return }
        guard RefPrompts.confirm(
            title: tr("リモート「\(remote)」のタグ「\(row.name)」を削除しますか？"),
            message: tr("サーバー上のタグを削除します。他の人の手元にあるタグは消えません。この操作は取り消せません。"),
            actionTitle: tr("リモート側を削除")
        ) else { return }
        Task { await model.deleteRemoteTag(row, remote: remote) }
    }
}
