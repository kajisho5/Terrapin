import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// 「移動」画面の状態。追跡中のファイル・フォルダを、同じリポジトリの別のフォルダへ履歴を保ったまま移す（git mv）。
@Observable
final class MoveWindowModel {
    struct Item: Identifiable, Equatable {
        let id: String              // リポジトリの最上位からの相対パス
        let isDirectory: Bool
    }

    let items: [Item]
    /// 追跡中のファイルを含むフォルダ（最上位は含めない）。
    private(set) var folders: [String] = []
    private(set) var isLoadingFolders = true
    /// フォルダ一覧の絞り込み。
    var filter = ""
    /// 移動先のフォルダ（入力のまま）。最上位は空。
    var destination = ""
    /// 移動先を選んだ（入力した）か。最初は未選択にして、空＝最上位と区別する。
    var isDestinationChosen = false
    /// `existingNames` がどのフォルダのものか（読み終えていなければ nil）。
    private(set) var namesFolder: String?
    private(set) var existingNames: [String] = []
    private(set) var isWorking = false
    private(set) var errorText: String?

    let root: String
    private let service: TrackedFileService
    private let queue: RepositoryQueue
    private var namesGeneration = 0

    init(root: String, items: [Item], runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.items = items
        self.service = TrackedFileService(runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    /// 一覧に出すフォルダ。最上位（空文字列）を先頭に置く。
    var visibleFolders: [String] {
        let keyword = filter.trimmingCharacters(in: .whitespaces)
        let all = [""] + folders
        guard !keyword.isEmpty else { return all }
        return all.filter { !$0.isEmpty && $0.localizedCaseInsensitiveContains(keyword) }
    }

    /// 整えた移動先。入力が正しくなければ理由。
    var normalizedDestination: Result<String, ToolsInputError> {
        do {
            return .success(try TrackedFileNames.normalizeFolder(destination))
        } catch let error as ToolsInputError {
            return .failure(error)
        } catch {
            return .failure(ToolsInputError(String(describing: error)))
        }
    }

    /// 実行の前に知らせる問題（入力の誤り・名前の衝突）。
    var problems: [String] {
        guard isDestinationChosen else { return [] }
        switch normalizedDestination {
        case .failure(let error):
            return [error.message]
        case .success(let folder):
            guard namesFolder == folder else { return [] }
            return TrackedFileNames.moveProblems(sources: items.map(\.id), folder: folder, existingNames: existingNames)
                .map(\.message)
        }
    }

    /// 移動先のフォルダがまだ無いか（実行するとフォルダを作る）。
    var createsFolder: Bool {
        guard isDestinationChosen, case .success(let folder) = normalizedDestination, !folder.isEmpty else { return false }
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(
            atPath: (root as NSString).appendingPathComponent(folder), isDirectory: &isDirectory
        )
        return !exists
    }

    var canMove: Bool {
        guard !isWorking, !items.isEmpty, isDestinationChosen, case .success(let folder) = normalizedDestination else { return false }
        return namesFolder == folder && problems.isEmpty
    }

    /// 一覧から移動先を選ぶ。
    func choose(_ folder: String) {
        destination = folder
        isDestinationChosen = true
    }

    @MainActor
    func loadFolders() async {
        isLoadingFolders = true
        do {
            folders = try await service.trackedFolders(root: root)
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isLoadingFolders = false
    }

    /// 移動先のフォルダにある名前を読み直す（入力が変わるたびに呼ぶ）。
    @MainActor
    func refreshExistingNames() async {
        namesGeneration += 1
        let generation = namesGeneration
        guard case .success(let folder) = normalizedDestination else {
            namesFolder = nil
            return
        }
        do {
            let names = try await service.existingNames(root: root, folder: folder)
            // 読み込み中に入力が変わっていたら、古い結果で上書きしない。
            guard generation == namesGeneration else { return }
            existingNames = names
            namesFolder = folder
        } catch {
            guard generation == namesGeneration else { return }
            namesFolder = nil
            errorText = DailyErrorText.describe(error)
        }
    }

    /// - Returns: 成功したら true。
    @MainActor
    func move() async -> Bool {
        guard canMove, case .success(let folder) = normalizedDestination else { return false }
        isWorking = true
        errorText = nil
        // 画面を開いてから増えたものがあるかもしれないので、実行の直前に読み直して確かめる。
        await refreshExistingNames()
        guard errorText == nil, namesFolder == folder, problems.isEmpty else {
            isWorking = false
            return false
        }
        let service = self.service
        let root = self.root
        let sources = items.map(\.id)
        var succeeded = false
        do {
            try await queue.write(root: root) {
                try await service.move(root: root, sources: sources, toFolder: folder)
            }
            succeeded = true
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isWorking = false
        return succeeded
    }
}

struct MoveWindowView: View {
    @Bindable var model: MoveWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(
                title: tr("移動 — \(model.repositoryName)"),
                subtitle: tr("Git に記録されたまま、同じリポジトリの別のフォルダへ移します（git mv）。履歴はそのまま辿れます。")
            )
            Divider()
            HSplitView {
                MoveItemList(items: model.items)
                    .frame(minWidth: 200, idealWidth: 260, maxWidth: 360)
                MoveFolderPicker(model: model)
                    .frame(minWidth: 280, maxWidth: .infinity)
            }
            Divider()
            MoveStatusArea(model: model)
            DailyFooterBar {
                if model.isWorking { ProgressView().controlSize(.small) }
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("移動") { move() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canMove)
                    .accessibilityIdentifier("move-button")
            }
        }
        .task { await model.loadFolders() }
        .onChange(of: model.destination) {
            Task { await model.refreshExistingNames() }
        }
    }

    private func move() {
        guard model.canMove else { return }
        Task {
            if await model.move() { onClose() }
        }
    }
}

/// 移すものの一覧。
private struct MoveItemList: View {
    let items: [MoveWindowModel.Item]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tr("移すもの（\(items.count) 個）"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            List {
                ForEach(items) { item in
                    HStack(spacing: 8) {
                        Image(systemName: item.isDirectory ? "folder" : "doc")
                            .foregroundStyle(.secondary)
                        DailyPathText(path: item.id, isDirectory: item.isDirectory)
                        Spacer(minLength: 6)
                    }
                    .frame(height: 22)
                }
            }
            .listStyle(.plain)
            .accessibilityIdentifier("move-items")
        }
    }
}

/// 移動先のフォルダを一覧から選ぶか、入力する。
private struct MoveFolderPicker: View {
    @Bindable var model: MoveWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("移動先のフォルダ（リポジトリの最上位からの相対パス）")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("例: Sources/Views（空なら最上位）", text: Binding(
                    get: { model.destination },
                    set: { model.choose($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(Theme.monospaced)
                .accessibilityIdentifier("move-destination")
            }
            TextField("フォルダを絞り込み", text: $model.filter)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("move-folder-filter")
            if model.isLoadingFolders {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: Binding<String?>(
                    get: { model.isDestinationChosen ? (try? model.normalizedDestination.get()) : nil },
                    set: { folder in
                        if let folder { model.choose(folder) }
                    }
                )) {
                    ForEach(model.visibleFolders, id: \.self) { folder in
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                                .foregroundStyle(.secondary)
                            if folder.isEmpty {
                                Text("（最上位）")
                                    .foregroundStyle(.secondary)
                            } else {
                                DailyPathText(path: folder, isDirectory: true)
                            }
                            Spacer(minLength: 6)
                        }
                        .frame(height: 22)
                    }
                }
                .listStyle(.plain)
                .accessibilityIdentifier("move-folder-list")
            }
        }
        .padding(12)
    }
}

/// 移動先の確認と、問題・エラーの表示。
private struct MoveStatusArea: View {
    let model: MoveWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.isDestinationChosen {
                Text("移動先のフォルダを選ぶか、入力してください。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if case .success(let folder) = model.normalizedDestination {
                HStack(spacing: 6) {
                    Text("移動先:")
                        .foregroundStyle(.secondary)
                    Text(folder.isEmpty ? tr("（最上位）") : folder + "/")
                        .font(Theme.monospaced)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if model.createsFolder {
                        Text("新しいフォルダを作ります")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11))
                .accessibilityIdentifier("move-summary")
            }
            if !model.problems.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.problems, id: \.self) { problem in
                        Text(problem)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityIdentifier("move-problems")
            }
            if let errorText = model.errorText {
                DailyErrorBox(text: errorText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
