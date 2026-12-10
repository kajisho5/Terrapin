import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// 掃除の対象の選び方（画面の選択肢）。
enum CleanupChoice: String, CaseIterable, Identifiable {
    case untracked
    case ignoredOnly
    case both

    var id: String { rawValue }

    var label: String {
        switch self {
        case .untracked: return tr("未追跡のファイルだけ")
        case .ignoredOnly: return tr("無視されたファイルだけ（ビルドの生成物など）")
        case .both: return tr("未追跡と無視されたファイルの両方")
        }
    }

    var target: CleanupTarget {
        switch self {
        case .untracked: return .untracked
        case .ignoredOnly: return .ignoredOnly
        case .both: return .untrackedAndIgnored
        }
    }
}

/// Cleanup 画面の状態。選択を変えるたびに、消える予定の一覧を作り直す。
@Observable
final class CleanupWindowModel {
    var choice: CleanupChoice = .untracked
    var includeDirectories = false
    /// サブモジュールの中も対象にする（TortoiseGit の「Submodules」）。既定は含めない。
    var includeSubmodules = false
    private(set) var entries: [CleanupEntry] = []
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var noticeText: String?

    let root: String
    private let service: CleanupService
    private let queue: RepositoryQueue
    private var generation = 0

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.service = CleanupService(runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var options: CleanupOptions {
        CleanupOptions(target: choice.target, includeDirectories: includeDirectories, includeSubmodules: includeSubmodules)
    }
    var canRun: Bool { !isWorking && !isLoading && !entries.isEmpty }

    @MainActor
    func reload() async {
        generation += 1
        let current = generation
        isLoading = true
        errorText = nil
        do {
            let list = try await service.preview(root: root, options: options)
            // 読み込み中に選択が変わっていたら、古い結果で上書きしない。
            if current == generation { entries = list }
        } catch {
            if current == generation {
                entries = []
                errorText = DailyErrorText.describe(error)
            }
        }
        if current == generation { isLoading = false }
    }

    /// 一覧のものをゴミ箱に入れる。呼ぶ前に確認を出すこと。
    @MainActor
    func moveToTrash() async {
        guard canRun else { return }
        isWorking = true
        errorText = nil
        noticeText = nil
        let urls = entries.map { URL(fileURLWithPath: (root as NSString).appendingPathComponent($0.path)) }
        do {
            let failures: [String] = try await queue.write(root: root) {
                var failed: [String] = []
                for url in urls {
                    do {
                        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    } catch {
                        failed.append(url.lastPathComponent + ": " + error.localizedDescription)
                    }
                }
                return failed
            }
            noticeText = tr("\(count: urls.count - failures.count) 個をゴミ箱に入れました。")
            if !failures.isEmpty {
                errorText = tr("ゴミ箱に入れられなかったもの:\n") + failures.joined(separator: "\n")
            }
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isWorking = false
        await reload()
    }

    /// 一覧のものを完全に削除する（取り消せない）。呼ぶ前に確認を出すこと。
    @MainActor
    func deletePermanently() async {
        guard canRun else { return }
        isWorking = true
        errorText = nil
        noticeText = nil
        let service = self.service
        let options = self.options
        let root = self.root
        do {
            let removed: [CleanupEntry] = try await queue.write(root: root) {
                try await service.execute(root: root, options: options)
            }
            noticeText = tr("\(count: removed.count) 個を完全に削除しました。")
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isWorking = false
        await reload()
    }
}

struct CleanupWindowView: View {
    @Bindable var model: CleanupWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(
                title: "Cleanup — \(model.repositoryName)",
                subtitle: tr("Git が管理していないファイルを片付けます。リポジトリ全体が対象です。")
            )
            Divider()
            options
            Divider()
            entryList
            if model.noticeText != nil || model.errorText != nil {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    if let noticeText = model.noticeText {
                        Text(noticeText)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.green)
                            .accessibilityIdentifier("cleanup-notice")
                    }
                    if let errorText = model.errorText {
                        DailyErrorBox(text: errorText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            Divider()
            footer
        }
        .task { await model.reload() }
        .onChange(of: model.choice) { Task { await model.reload() } }
        .onChange(of: model.includeDirectories) { Task { await model.reload() } }
        .onChange(of: model.includeSubmodules) { Task { await model.reload() } }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("対象", selection: $model.choice) {
                ForEach(CleanupChoice.allCases) { choice in
                    Text(choice.label).tag(choice)
                }
            }
            .pickerStyle(.radioGroup)
            Toggle("フォルダも対象にする（-d）", isOn: $model.includeDirectories)
                .accessibilityIdentifier("cleanup-include-directories")
            Toggle("サブモジュールの中も対象にする", isOn: $model.includeSubmodules)
                .accessibilityIdentifier("cleanup-include-submodules")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var entryList: some View {
        if model.isLoading && model.entries.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.entries.isEmpty {
            Text("片付けるものはありません。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                Text(tr("消える予定のもの（\(model.entries.count) 個）"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                List {
                    ForEach(model.entries, id: \.path) { entry in
                        HStack(spacing: 8) {
                            Image(systemName: entry.isDirectory ? "folder" : "doc")
                                .foregroundStyle(.secondary)
                            DailyPathText(path: entry.path, isDirectory: entry.isDirectory)
                            Spacer(minLength: 6)
                        }
                        .frame(height: 22)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("完全に削除する...") { confirmDelete() }
                .disabled(!model.canRun)
                .accessibilityIdentifier("cleanup-delete-button")
            Spacer()
            if model.isWorking || model.isLoading { ProgressView().controlSize(.small) }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
            Button("ゴミ箱に入れる...") { confirmTrash() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canRun)
                .accessibilityIdentifier("cleanup-trash-button")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func confirmTrash() {
        let count = model.entries.count
        // サブモジュールの中も対象にしたときは、サブモジュールの中まで消えることを書く（#47）。
        let message = model.includeSubmodules
            ? tr("一覧のファイルとフォルダを、サブモジュールの中のものも含めてゴミ箱に移します。ゴミ箱から元に戻せます。")
            : tr("一覧のファイルとフォルダをゴミ箱に移します。ゴミ箱から元に戻せます。")
        let ok = DailyAlert.confirm(
            title: tr("\(count: count) 個をゴミ箱に入れますか？"),
            message: message,
            actionTitle: tr("ゴミ箱に入れる"),
            isDestructive: false
        )
        guard ok else { return }
        Task { await model.moveToTrash() }
    }

    private func confirmDelete() {
        let count = model.entries.count
        let message = model.includeSubmodules
            ? tr("一覧のファイルとフォルダを、サブモジュールの中のものも含めてゴミ箱を通さずに削除します。この操作は取り消せません。")
            : tr("一覧のファイルとフォルダをゴミ箱を通さずに削除します。この操作は取り消せません。")
        let ok = DailyAlert.confirm(
            title: tr("\(count: count) 個を完全に削除しますか？"),
            message: message,
            actionTitle: tr("完全に削除する")
        )
        guard ok else { return }
        Task { await model.deletePermanently() }
    }
}
