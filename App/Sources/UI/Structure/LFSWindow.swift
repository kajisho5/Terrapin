import AppKit
import Observation
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// Git LFS 画面の状態。
@Observable
final class LFSWindowModel {
    enum Tab: String, CaseIterable, Identifiable {
        case files = "ファイル" // l10n-ignore（識別用。画面には title を出す）
        case patterns = "追跡パターン" // l10n-ignore（識別用。画面には title を出す）
        case locks = "Lock"

        var id: String { rawValue }

        /// 画面に出す名前。
        var title: String {
            switch self {
            case .files: return tr("ファイル")
            case .patterns: return tr("追跡パターン")
            case .locks: return rawValue
            }
        }
    }

    struct FileRow: Identifiable, Equatable {
        let id: String              // リポジトリの最上位からの相対パス
        let file: LFSFile
    }

    struct PatternRow: Identifiable, Equatable {
        let id: Int
        let pattern: LFSTrackedPattern
    }

    struct LockRow: Identifiable, Equatable {
        let id: String              // ロックの ID
        let lock: LFSLock
    }

    /// nil のあいだは確認中。
    private(set) var availability: LFSAvailability?
    private(set) var files: [FileRow] = []
    private(set) var patterns: [PatternRow] = []
    private(set) var locks: [LockRow] = []
    /// ロックの一覧を一度でも読みにいったか（サーバーに問い合わせるので、開いたときには読まない）。
    private(set) var locksLoaded = false
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var runningText: String?
    private(set) var errorText: String?
    private(set) var hint: String?
    var tab: Tab = .files
    var fileSelection: String?
    var lockSelection: String?
    var newPattern = ""
    var lockPath = ""

    let root: String
    private let service: LFSService
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.service = LFSService(runner: runner, root: root)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var isAvailable: Bool { availability?.isAvailable ?? false }

    var versionText: String {
        if case .available(let version)? = availability { return version }
        return ""
    }

    var unavailableReason: String {
        if case .unavailable(let reason)? = availability { return reason }
        return ""
    }

    var pointerCount: Int { files.filter { !$0.file.isCheckedOut }.count }

    // MARK: - 読み込み

    @MainActor
    func load() async {
        errorText = nil
        hint = nil
        isLoading = true
        do {
            availability = try await service.availability()
        } catch {
            errorText = StructureText.describe(error)
        }
        isLoading = false
        if isAvailable { await reload() }
    }

    @MainActor
    private func reload() async {
        isLoading = true
        do {
            files = try await service.files().map { FileRow(id: $0.path, file: $0) }
            let list = try await service.trackedPatterns()
            patterns = list.enumerated().map { PatternRow(id: $0.offset, pattern: $0.element) }
            if let fileSelection, !files.contains(where: { $0.id == fileSelection }) { self.fileSelection = nil }
        } catch {
            errorText = StructureText.describe(error)
        }
        isLoading = false
    }

    /// ロックの一覧をサーバーに問い合わせる。失敗したら git の出力をそのまま見せる。
    @MainActor
    func loadLocks() async {
        isWorking = true
        runningText = tr("Lock の一覧を問い合わせ中")
        errorText = nil
        hint = nil
        await readLocks()
        isWorking = false
        runningText = nil
    }

    @MainActor
    private func readLocks() async {
        do {
            locks = try await service.locks().map { LockRow(id: $0.id, lock: $0) }
            locksLoaded = true
            if let lockSelection, !locks.contains(where: { $0.id == lockSelection }) { self.lockSelection = nil }
        } catch {
            errorText = StructureText.describe(error)
        }
    }

    // MARK: - 操作

    @MainActor
    func track() async {
        let pattern = newPattern.trimmingCharacters(in: .whitespaces)
        guard !pattern.isEmpty else { return }
        let service = self.service
        let ok = await perform(running: tr("追跡パターンを追加中")) { try await service.track(pattern: pattern) }
        if ok {
            newPattern = ""
            hint = tr(".gitattributes に「\(pattern)」を追加しました。Commit 画面で .gitattributes をコミットしてください。")
        }
    }

    /// - Parameter paths: 空なら全部。
    @MainActor
    func pull(paths: [String]) async {
        let service = self.service
        let text = paths.isEmpty ? tr("すべての実体を取得中（時間がかかることがあります）") : tr("実体を取得中")
        _ = await perform(running: text) { try await service.pull(paths: paths) }
    }

    @MainActor
    func lock(path: String) async {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let service = self.service
        let ok = await performLockOperation(running: tr("Lock を取得中")) { try await service.lock(path: trimmed) }
        if ok {
            lockPath = ""
        } else {
            await adviseAfterFailure { LFSLockAdvice.afterFailedLock(path: trimmed, verified: $0) }
        }
    }

    @MainActor
    func unlock(path: String, force: Bool) async {
        let service = self.service
        let ok = await performLockOperation(running: tr("Lock を解除中")) { try await service.unlock(path: path, force: force) }
        if !ok && !force {
            await adviseAfterFailure { LFSLockAdvice.afterFailedUnlock(path: path, verified: $0) }
        }
    }

    /// Lock・解除に失敗したあと、誰の Lock かをサーバーに問い合わせ直して案内を出す。
    /// 問い合わせ自体が失敗したときは案内を出さない（失敗の理由は、元の操作の git の出力として表示済み）。
    @MainActor
    private func adviseAfterFailure(_ advice: (LFSVerifiedLocks) -> String?) async {
        guard let verified = try? await service.verifiedLocks() else { return }
        hint = advice(verified)
    }

    /// 書き込みを順番待ちに通して実行し、終わったら一覧を読み直す。
    @MainActor
    private func perform(running: String, _ operation: @escaping @Sendable () async throws -> Void) async -> Bool {
        isWorking = true
        runningText = running
        errorText = nil
        hint = nil
        var succeeded = true
        do {
            try await queue.write(root: root) { try await operation() }
        } catch {
            errorText = StructureText.describe(error)
            succeeded = false
        }
        isWorking = false
        runningText = nil
        await reload()
        return succeeded
    }

    /// ロックの操作。git lfs がファイルの書き込み可否を変えることがあるので順番待ちに通し、
    /// 成功したらロックの一覧を読み直す。失敗したら git の出力をそのまま見せる（サーバーが対応していないなど）。
    @MainActor
    private func performLockOperation(running: String, _ operation: @escaping @Sendable () async throws -> Void) async -> Bool {
        isWorking = true
        runningText = running
        errorText = nil
        hint = nil
        var succeeded = true
        do {
            try await queue.write(root: root) { try await operation() }
        } catch {
            errorText = StructureText.describe(error)
            succeeded = false
        }
        if succeeded { await readLocks() }
        isWorking = false
        runningText = nil
        return succeeded
    }
}

struct LFSWindowView: View {
    @Bindable var model: LFSWindowModel

    var body: some View {
        VStack(spacing: 0) {
            LFSTopBar(model: model)
            Divider()
            if model.availability == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.isAvailable {
                LFSTabContent(model: model)
            } else {
                LFSUnavailableView(model: model)
            }
            StructureMessageBar(errorText: model.errorText, hint: model.hint)
        }
        .task { await model.load() }
    }
}

private struct LFSTopBar: View {
    @Bindable var model: LFSWindowModel

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Git LFS — \(model.repositoryName)")
                    .font(.system(size: 14, weight: .semibold))
                Text(model.versionText.isEmpty ? tr("大きなファイルを別の場所に置いて管理する仕組みです。") : model.versionText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let running = model.runningText {
                StructureRunningLabel(text: running)
            } else if model.isLoading {
                ProgressView().controlSize(.small)
            }
            if model.isAvailable {
                Picker("表示", selection: $model.tab) {
                    ForEach(LFSWindowModel.Tab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("lfs-tab")
            }
            Button {
                Task { await model.load() }
            } label: {
                Label("再読み込み", systemImage: "arrow.clockwise")
            }
            .disabled(model.isWorking)
            .accessibilityIdentifier("lfs-reload")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct LFSUnavailableView: View {
    let model: LFSWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Git LFS が使えません", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.orange)
                .accessibilityIdentifier("lfs-unavailable")
            Text("この Mac に Git LFS が入っていないか、動いていません。Homebrew を使っている場合は、ターミナルで次のコマンドを実行して入れてから、「再読み込み」を押してください。")
                .fixedSize(horizontal: false, vertical: true)
            Text("brew install git-lfs")
                .font(Theme.monospaced)
                .textSelection(.enabled)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel))
            if !model.unavailableReason.isEmpty {
                Text("git の出力:")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                ScrollView {
                    Text(model.unavailableReason)
                        .font(Theme.monospaced)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 90)
            }
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct LFSTabContent: View {
    @Bindable var model: LFSWindowModel

    var body: some View {
        switch model.tab {
        case .files: LFSFilesPane(model: model)
        case .patterns: LFSPatternsPane(model: model)
        case .locks: LFSLocksPane(model: model)
        }
    }
}

// MARK: - ファイル

private enum LFSColumns {
    static let size: CGFloat = 90
    static let state: CGFloat = 110
    static let owner: CGFloat = 140
    static let date: CGFloat = 170
}

private struct LFSFilesPane: View {
    @Bindable var model: LFSWindowModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(tr("\(model.files.count) ファイル（ポインタのまま \(model.pointerCount)）"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("lfs-file-count")
                Spacer()
                Button("選んだファイルの実体を取得") {
                    guard let path = model.fileSelection else { return }
                    Task { await model.pull(paths: [path]) }
                }
                .disabled(model.isWorking || model.fileSelection == nil)
                Button("すべて取得（git lfs pull）") {
                    Task { await model.pull(paths: []) }
                }
                .disabled(model.isWorking || model.files.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Theme.panel)
            Divider()
            LFSFileHeader()
            Divider()
            if model.files.isEmpty {
                Text(model.isLoading ? "" : tr("LFS で管理されているファイルはありません。"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $model.fileSelection) {
                    ForEach(model.files) { row in
                        LFSFileRowView(file: row.file)
                            .contextMenu {
                                LFSFileMenu(model: model, row: row)
                            }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}

private struct LFSFileHeader: View {
    var body: some View {
        HStack(spacing: 8) {
            StructureColumnTitle(text: tr("パス"))
            StructureColumnTitle(text: tr("サイズ"), width: LFSColumns.size)
            StructureColumnTitle(text: tr("作業ツリー"), width: LFSColumns.state)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 26)
        .background(Theme.panel)
    }
}

private struct LFSFileRowView: View {
    let file: LFSFile

    var body: some View {
        HStack(spacing: 8) {
            Text(file.path)
                .font(Theme.monospaced)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(file.path)
                .accessibilityIdentifier("lfs-file-row-\(file.path)")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(StructureText.size(file.size))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: LFSColumns.size, alignment: .leading)
            stateMark
                .frame(width: LFSColumns.state, alignment: .leading)
        }
        .frame(height: 22)
    }

    @ViewBuilder
    private var stateMark: some View {
        if file.isCheckedOut {
            StructureMark(text: tr("実体あり"), color: Theme.badgeColor(.clean))
        } else {
            StructureMark(text: tr("ポインタのまま"), color: Theme.badgeColor(.modified))
                .help(pointerHelp)
        }
    }

    private var pointerHelp: String {
        file.isDownloaded ? tr("実体は取得済みで、作業ツリーに反映されていません。") : tr("実体はまだ取得されていません。")
    }
}

private struct LFSFileMenu: View {
    let model: LFSWindowModel
    let row: LFSWindowModel.FileRow

    var body: some View {
        Button("実体を取得") { Task { await model.pull(paths: [row.id]) } }
            .disabled(model.isWorking || row.file.isCheckedOut)
        Button("Lock") { Task { await model.lock(path: row.id) } }
            .disabled(model.isWorking)
        Divider()
        Button("Finder で表示") {
            StructurePrompts.reveal(URL(fileURLWithPath: model.root).appendingPathComponent(row.id).path)
        }
        Button("パスをコピー") { StructurePrompts.copy(row.id) }
    }
}

// MARK: - 追跡パターン

private struct LFSPatternsPane: View {
    @Bindable var model: LFSWindowModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("例: *.psd、assets/**/*.png", text: $model.newPattern)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .accessibilityIdentifier("lfs-pattern-field")
                Button("追跡パターンを追加") { Task { await model.track() } }
                    .disabled(model.isWorking || model.newPattern.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("lfs-track-button")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Theme.panel)
            Divider()
            if model.patterns.isEmpty {
                Text(model.isLoading ? "" : tr("追跡パターンはありません。"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(model.patterns) { row in
                        LFSPatternRowView(pattern: row.pattern)
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}

private struct LFSPatternRowView: View {
    let pattern: LFSTrackedPattern

    var body: some View {
        HStack(spacing: 8) {
            Text(pattern.pattern)
                .font(Theme.monospaced)
                .lineLimit(1)
                .textSelection(.enabled)
                .accessibilityIdentifier("lfs-pattern-row-\(pattern.pattern)")
            if pattern.isExcluded {
                StructureMark(text: tr("除外"), color: Theme.badgeColor(.untracked))
            }
            Spacer(minLength: 8)
            Text(pattern.source)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(height: 22)
    }
}

// MARK: - ロック

private struct LFSLocksPane: View {
    @Bindable var model: LFSWindowModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Lock するファイル（リポジトリの中の相対パス）", text: $model.lockPath)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .accessibilityIdentifier("lfs-lock-path-field")
                Button("Lock") { Task { await model.lock(path: model.lockPath) } }
                    .disabled(model.isWorking || model.lockPath.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("lfs-lock-button")
                Button("一覧を読み込む") { Task { await model.loadLocks() } }
                    .disabled(model.isWorking)
                    .accessibilityIdentifier("lfs-locks-load")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Theme.panel)
            Divider()
            LFSLockHeader()
            Divider()
            if !model.locksLoaded {
                Text("Lock はサーバーで管理されます。「一覧を読み込む」で問い合わせます。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.locks.isEmpty {
                Text("Lock されているファイルはありません。")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("lfs-locks-empty")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $model.lockSelection) {
                    ForEach(model.locks) { row in
                        LFSLockRowView(lock: row.lock)
                            .contextMenu {
                                LFSLockMenu(model: model, row: row)
                            }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}

private struct LFSLockHeader: View {
    var body: some View {
        HStack(spacing: 8) {
            StructureColumnTitle(text: tr("パス"))
            StructureColumnTitle(text: tr("持ち主"), width: LFSColumns.owner)
            StructureColumnTitle(text: tr("Lock した日時"), width: LFSColumns.date)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 26)
        .background(Theme.panel)
    }
}

private struct LFSLockRowView: View {
    let lock: LFSLock

    var body: some View {
        HStack(spacing: 8) {
            Text(lock.path)
                .font(Theme.monospaced)
                .lineLimit(1)
                .truncationMode(.middle)
                .help("ID: \(lock.id)")
                .accessibilityIdentifier("lfs-lock-row-\(lock.path)")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(lock.ownerName ?? "—")
                .font(.system(size: 11))
                .lineLimit(1)
                .accessibilityIdentifier("lfs-lock-owner-\(lock.path)")
                .frame(width: LFSColumns.owner, alignment: .leading)
            Text(lock.lockedAt ?? "—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: LFSColumns.date, alignment: .leading)
        }
        .frame(height: 22)
    }
}

private struct LFSLockMenu: View {
    let model: LFSWindowModel
    let row: LFSWindowModel.LockRow

    var body: some View {
        Button("解除") { Task { await model.unlock(path: row.lock.path, force: false) } }
            .disabled(model.isWorking)
        Button("強制的に解除...") { forceUnlock() }
            .disabled(model.isWorking)
        Divider()
        Button("パスをコピー") { StructurePrompts.copy(row.lock.path) }
    }

    private func forceUnlock() {
        let owner = row.lock.ownerName ?? tr("不明")
        guard RefPrompts.confirm(
            title: tr("「\(row.lock.path)」の Lock を強制的に解除しますか？"),
            message: tr("持ち主（\(owner)）が編集中の場合、その人の作業とぶつかることがあります。"),
            actionTitle: tr("強制的に解除")
        ) else { return }
        let model = self.model
        let path = row.lock.path
        Task { await model.unlock(path: path, force: true) }
    }
}
