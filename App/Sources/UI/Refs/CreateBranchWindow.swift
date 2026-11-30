import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// 一覧から選ぶ候補（参照の完全な名前と、画面に出す短い名前）。
struct RefChoice: Identifiable, Hashable {
    let id: String
    let label: String
}

/// Create Branch 画面の状態。
@Observable
final class CreateBranchWindowModel {
    enum Source: String, CaseIterable, Identifiable {
        case head = "現在の HEAD" // l10n-ignore（識別用。画面には title を出す）
        case branch = "ブランチ" // l10n-ignore（識別用。画面には title を出す）
        case tag = "タグ" // l10n-ignore（識別用。画面には title を出す）

        var id: String { rawValue }

        /// 画面に出す名前。
        var title: String {
            switch self {
            case .head: return tr("現在の HEAD")
            case .branch: return tr("ブランチ")
            case .tag: return tr("タグ", context: "1 つ")
            }
        }
    }

    var name = ""
    var source: Source = .head
    var branchRef = ""
    var tagRef = ""
    var switchAfterCreate = true

    private(set) var localNames: [String] = []
    private(set) var branchChoices: [RefChoice] = []
    private(set) var tagChoices: [RefChoice] = []
    private(set) var currentBranch: String?
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var hint: String?

    let root: String
    private let runner: GitRunner
    private let operations: RepositoryOperations
    private let history: HistoryOperations
    private let queue: RepositoryQueue

    init(root: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.runner = runner
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.history = HistoryOperations(root: root, runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    /// 名前のだめな理由。まだ何も入力していないときは出さない。
    var nameProblem: String? {
        guard !name.isEmpty else { return nil }
        return RefNameValidator.problem(trimmedName, kind: .branch, existing: localNames)?.message
    }

    /// 作成元（git に渡す名前）。現在の HEAD なら nil。
    var startPoint: String? {
        switch source {
        case .head: return nil
        case .branch: return branchRef.isEmpty ? nil : branchRef
        case .tag: return tagRef.isEmpty ? nil : tagRef
        }
    }

    var canCreate: Bool {
        guard !isWorking, !isLoading, !name.isEmpty, nameProblem == nil else { return false }
        return source == .head || startPoint != nil
    }

    @MainActor
    func load() async {
        isLoading = true
        errorText = nil
        do {
            let list = try await LogService(runner: runner).branches(root: root)
            let tags = try await history.tags()
            currentBranch = list.current
            localNames = list.local.map(\.name)
            branchChoices = list.local.map { RefChoice(id: $0.fullName, label: $0.name) }
                + list.remote.map { RefChoice(id: $0.fullName, label: $0.name) }
            tagChoices = tags.map { RefChoice(id: "refs/tags/" + $0.name, label: $0.name) }
            if !branchChoices.contains(where: { $0.id == branchRef }) {
                let current = list.local.first(where: { $0.isCurrent })?.fullName
                branchRef = current ?? branchChoices.first?.id ?? ""
            }
            if !tagChoices.contains(where: { $0.id == tagRef }) { tagRef = tagChoices.first?.id ?? "" }
        } catch {
            errorText = CommitWindowModel.describe(error)
        }
        isLoading = false
    }

    /// - Returns: 作れたら true。
    @MainActor
    func create() async -> Bool {
        guard canCreate else { return false }
        isWorking = true
        errorText = nil
        hint = nil
        defer { isWorking = false }
        let operations = self.operations
        let newName = trimmedName
        let start = startPoint
        let switchTo = switchAfterCreate
        do {
            try await queue.write(root: root) {
                try await operations.createBranch(name: newName, from: start, switchTo: switchTo)
            }
            return true
        } catch {
            errorText = CommitWindowModel.describe(error)
            if switchTo, error is GitError, await refsRepositoryHasLocalChanges(root: root, runner: runner) {
                hint = tr("未コミットの変更があるため切り替えられなかった可能性があります。先に Stash か Commit をしてください。")
            }
            return false
        }
    }
}

struct CreateBranchWindowView: View {
    @Bindable var model: CreateBranchWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            RefDialogHeader(
                title: "Create Branch — \(model.repositoryName)",
                explanation: tr("新しいブランチを作ります。上流（追跡先）は設定しません。")
            )
            Divider()
            CreateBranchFields(model: model)
            Spacer(minLength: 0)
            if let errorText = model.errorText {
                Divider()
                RefErrorBox(text: errorText, hint: model.hint)
            }
            Divider()
            footer
        }
        .task { await model.load() }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            BranchPill(name: model.currentBranch)
            Spacer()
            if model.isWorking {
                ProgressView().controlSize(.small)
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("create-branch-close")
            Button("Create") { create() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canCreate)
                .accessibilityIdentifier("create-branch-button")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func create() {
        Task {
            guard await model.create() else { return }
            onClose()
        }
    }
}

private struct CreateBranchFields: View {
    @Bindable var model: CreateBranchWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                RefFieldLabel(text: tr("ブランチ名"))
                TextField("例: feature/cart-badge", text: $model.name)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .accessibilityIdentifier("create-branch-name")
                RefValidationText(text: model.nameProblem)
            }
            VStack(alignment: .leading, spacing: 6) {
                RefFieldLabel(text: tr("作成元"))
                Picker("作成元", selection: $model.source) {
                    ForEach(CreateBranchWindowModel.Source.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("create-branch-source")
                sourcePicker
            }
            Toggle("作成後に切り替える", isOn: $model.switchAfterCreate)
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("create-branch-switch")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var sourcePicker: some View {
        switch model.source {
        case .head:
            Text("いま展開しているコミットから作ります。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        case .branch:
            RefChoicePicker(title: tr("ブランチ"), choices: model.branchChoices, selection: $model.branchRef)
        case .tag:
            RefChoicePicker(title: tr("タグ"), choices: model.tagChoices, selection: $model.tagRef)
        }
    }
}

/// 候補の一覧から 1 つ選ぶ。候補が無いときはその旨を出す。
struct RefChoicePicker: View {
    let title: String
    let choices: [RefChoice]
    @Binding var selection: String

    var body: some View {
        if choices.isEmpty {
            Text(tr("\(title)がありません。"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        } else {
            Picker(title, selection: $selection) {
                ForEach(choices) { choice in
                    Text(choice.label).tag(choice.id)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 360)
        }
    }
}

/// 入力欄の上の小さな見出し。
struct RefFieldLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
    }
}
