import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Add to .gitignore 画面の状態。選んだ項目ごとに、足すパターンの候補を出す。
@Observable
final class IgnoreWindowModel {
    struct Target: Equatable {
        let path: String            // リポジトリの最上位からの相対パス
        let isDirectory: Bool
    }

    struct Option: Identifiable, Equatable {
        let id: String
        let pattern: String
        let summary: String
    }

    struct Group: Identifiable, Equatable {
        let id: String
        let title: String
        let options: [Option]
    }

    let groups: [Group]
    private(set) var checked: Set<String> = []
    private(set) var isWorking = false
    private(set) var errorText: String?
    private(set) var resultText: String?
    private(set) var didAdd = false

    let root: String
    private let operations: RepositoryOperations
    private let queue: RepositoryQueue

    init(root: String, targets: [Target], runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.operations = RepositoryOperations(runner: runner, root: root)
        self.queue = queue
        var built: [Group] = []
        var initial = Set<String>()
        for (number, target) in targets.enumerated() {
            let candidates = IgnorePatterns.candidates(forRelativePath: target.path, isDirectory: target.isDirectory)
            guard !candidates.isEmpty else { continue }
            var options: [Option] = []
            for (position, candidate) in candidates.enumerated() {
                options.append(Option(id: "\(number):\(position)", pattern: candidate.pattern, summary: candidate.summary))
            }
            if let first = options.first { initial.insert(first.id) }
            built.append(Group(id: "\(number)", title: target.path + (target.isDirectory ? "/" : ""), options: options))
        }
        self.groups = built
        self.checked = initial
    }

    var repositoryName: String { (root as NSString).lastPathComponent }

    /// 足すパターン（同じものは 1 つにまとめ、並びは画面の順）。
    var selectedPatterns: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for group in groups {
            for option in group.options where checked.contains(option.id) {
                if seen.insert(option.pattern).inserted { result.append(option.pattern) }
            }
        }
        return result
    }

    var canAdd: Bool { !isWorking && !didAdd && !selectedPatterns.isEmpty }

    func isChecked(_ id: String) -> Bool { checked.contains(id) }

    func setChecked(_ id: String, _ value: Bool) {
        if value { checked.insert(id) } else { checked.remove(id) }
    }

    @MainActor
    func add() async {
        guard canAdd else { return }
        isWorking = true
        errorText = nil
        resultText = nil
        let patterns = selectedPatterns
        let operations = self.operations
        do {
            let results: [Bool] = try await queue.write(root: root) {
                var added: [Bool] = []
                for pattern in patterns {
                    added.append(try await operations.addToGitignore(pattern: pattern))
                }
                return added
            }
            let addedCount = results.filter { $0 }.count
            let existed = results.count - addedCount
            didAdd = true
            var text = tr("\(count: addedCount) 行を .gitignore に追加しました。")
            if existed > 0 { text += tr("（\(count: existed) 行はすでに書かれていました）") }
            text += tr("\nすでに追跡しているファイルは、.gitignore に書いても追跡されたままです。")
            resultText = text
        } catch {
            errorText = DailyErrorText.describe(error)
        }
        isWorking = false
    }
}

struct IgnoreWindowView: View {
    @Bindable var model: IgnoreWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(
                title: "Add to .gitignore — \(model.repositoryName)",
                subtitle: tr("追加するパターンを選んでください。リポジトリの最上位の .gitignore に足します。")
            )
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(model.groups) { group in
                        IgnoreGroupView(model: model, group: group)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if let resultText = model.resultText {
                    Text(resultText)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ignore-result")
                }
                if let errorText = model.errorText {
                    DailyErrorBox(text: errorText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, model.resultText == nil && model.errorText == nil ? 0 : 8)
            DailyFooterBar {
                if model.isWorking { ProgressView().controlSize(.small) }
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button(tr("\(count: model.selectedPatterns.count) 個のパターンを追加")) { Task { await model.add() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canAdd)
                    .accessibilityIdentifier("ignore-add-button")
            }
        }
    }
}

private struct IgnoreGroupView: View {
    @Bindable var model: IgnoreWindowModel
    let group: IgnoreWindowModel.Group

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(group.title)
                .font(Theme.monospaced)
                .fontWeight(.semibold)
                .lineLimit(1)
                .truncationMode(.middle)
            ForEach(group.options) { option in
                Toggle(isOn: Binding(
                    get: { model.isChecked(option.id) },
                    set: { model.setChecked(option.id, $0) }
                )) {
                    HStack(spacing: 10) {
                        Text(option.pattern)
                            .font(Theme.monospaced)
                            .frame(minWidth: 140, alignment: .leading)
                        Text(option.summary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("ignore-option-\(option.pattern)")
            }
        }
    }
}
