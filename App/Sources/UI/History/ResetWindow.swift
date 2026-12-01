import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// Reset のモード（画面の選択肢）。
enum ResetChoice: String, CaseIterable, Identifiable {
    case soft
    case mixed
    case hard
    case keep

    var id: String { rawValue }

    var mode: HistoryOperations.ResetMode {
        switch self {
        case .soft: return .soft
        case .mixed: return .mixed
        case .hard: return .hard
        case .keep: return .keep
        }
    }

    var title: String { HistoryDisplay.resetTitle(mode) }
    var explanation: String { HistoryDisplay.resetExplanation(mode) }
}

/// Reset 画面の状態。
@Observable
final class ResetWindowModel {
    let root: String
    /// 対象のコミットの完全なハッシュ。
    let hash: String
    private(set) var subject: String?
    private(set) var currentBranch: String?
    private(set) var isRunning = false
    private(set) var completedText: String?
    private(set) var errorText: String?
    var choice: ResetChoice = .mixed

    private let logService: LogService
    private let operations: HistoryOperations
    private let queue: RepositoryQueue
    /// 直前の操作を取り消せるように、前後の位置を控える（Undo Last Operation）。
    private let recorder: OperationRecorder

    init(root: String, runner: GitRunner, queue: RepositoryQueue, hash: String, subject: String?) {
        self.root = root
        self.hash = hash
        self.subject = subject
        self.logService = LogService(runner: runner)
        self.operations = HistoryOperations(root: root, runner: runner)
        self.queue = queue
        self.recorder = .forApp(root: root, runner: runner)
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var shortHash: String { HistoryDisplay.shortHash(hash) }

    @MainActor
    func load() async {
        errorText = nil
        do {
            currentBranch = try await logService.currentBranch(root: root)
            if subject == nil {
                let found = try await logService.commits(root: root, query: LogQuery(scope: .ref(hash), maxCount: 1))
                subject = found.first?.subject
            }
        } catch {
            errorText = HistoryText.describe(error)
        }
    }

    /// Reset を実行する。Hard は呼ぶ前に必ず確認を出すこと。
    @MainActor
    func run() async {
        guard !isRunning else { return }
        isRunning = true
        errorText = nil
        completedText = nil
        let operations = self.operations
        let target = hash
        let mode = choice.mode
        let title = choice.title
        let recorder = self.recorder
        do {
            try await queue.write(root: root) {
                try await recorder.record(.reset(mode)) { try await operations.reset(to: target, mode: mode) }
            }
            completedText = tr("Reset（\(title)）が完了しました。")
        } catch {
            errorText = HistoryText.describe(error)
        }
        isRunning = false
    }
}

struct ResetWindowView: View {
    @Bindable var model: ResetWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HistoryHeader(
                title: "Reset — \(model.repositoryName)",
                subtitle: tr("現在のブランチ（\(model.currentBranch ?? "detached HEAD")）の先端を、選んだコミットへ動かします。")
            )
            Divider()
            ScrollView {
                ResetForm(model: model)
                    .padding(14)
            }
            Divider()
            footer
        }
        .task { await model.load() }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Spacer()
            if model.isRunning {
                ProgressView().controlSize(.small)
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
            Button(tr("Reset（\(model.choice.title)）")) { confirmAndRun() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model.isRunning || model.completedText != nil)
                .accessibilityIdentifier("reset-run")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func confirmAndRun() {
        if model.choice == .hard {
            let confirmed = HistoryAlerts.confirm(
                message: tr("Hard reset を実行しますか？"),
                informative: tr("\(model.shortHash) へ戻します。コミットされていない変更（索引と作業ツリーの、追跡しているファイルの変更）が失われます。この操作は取り消せません。"),
                confirmTitle: "Hard reset"
            )
            guard confirmed else { return }
        }
        Task { await model.run() }
    }
}

private struct ResetForm: View {
    @Bindable var model: ResetWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HistorySectionTitle(text: tr("対象のコミット"))
            HStack(spacing: 8) {
                Text(model.shortHash)
                    .font(Theme.monospaced)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text(model.subject ?? "")
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.separator, lineWidth: 1))

            HistorySectionTitle(text: tr("モード"))
            ForEach(ResetChoice.allCases) { choice in
                ResetChoiceRow(choice: choice, isSelected: model.choice == choice) {
                    model.choice = choice
                }
            }
            if model.choice == .hard {
                Label("コミットされていない変更が失われ、取り消せません。", systemImage: "exclamationmark.octagon.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
            }
            if let completed = model.completedText {
                HistoryDoneText(text: completed)
                    .accessibilityIdentifier("reset-done")
            }
            if let errorText = model.errorText {
                HistoryErrorBox(text: errorText)
                    .accessibilityIdentifier("reset-error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// モードの 1 行（ラジオボタンの見た目）。
private struct ResetChoiceRow: View {
    let choice: ResetChoice
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title)
                        .fontWeight(.semibold)
                    Text(choice.explanation)
                        .font(.system(size: 11))
                        .foregroundStyle(choice == .hard ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("reset-choice-\(choice.rawValue)")
    }
}
