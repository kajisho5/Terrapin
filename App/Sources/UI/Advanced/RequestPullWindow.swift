import AppKit
import Observation
import SwiftUI
import TerrapinCore

/// プルリクエストの依頼文（`git request-pull`）を作る画面の状態。画面に関わる変更はメインスレッドで行う。
@Observable
final class RequestPullWindowModel {
    enum Phase: Equatable {
        case idle
        case running
        case failed(String)
    }

    var start = ""
    var url = ""
    var end = ""

    private(set) var defaults: RequestPullDefaults?
    private(set) var isLoading = false
    private(set) var loadError: String?
    private(set) var phase: Phase = .idle
    /// 作った依頼文。まだ作っていなければ空。
    private(set) var text = ""
    private(set) var noticeText: String?

    let root: String
    private let service: RequestPullService

    init(root: String, runner: GitRunner) {
        self.root = root
        self.service = RequestPullService(runner: runner, root: root)
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var remotes: [HistoryOperations.Remote] { defaults?.remotes ?? [] }

    private static func trimmed(_ value: String) -> String { value.trimmingCharacters(in: .whitespaces) }

    /// 実行前に分かる入力の不足。無ければ nil。
    var inputProblem: String? {
        if Self.trimmed(start).isEmpty { return tr("開始点を入れてください。") }
        if Self.trimmed(url).isEmpty { return tr("取り込む側が読むリポジトリの URL を入れてください。") }
        if Self.trimmed(end).isEmpty { return tr("終点を入れてください。") }
        return nil
    }

    var canGenerate: Bool { phase != .running && !isLoading && inputProblem == nil }

    /// 開始点の既定がどこから来たかの説明。
    var startHint: String {
        guard let defaults else { return "" }
        if let upstream = defaults.upstream {
            if defaults.mergeBase != nil { return tr("既定は上流（\(upstream)）とのマージベースです。") }
            return tr("上流（\(upstream)）と共通の祖先が無いため、開始点を入れてください。")
        }
        return tr("現在のブランチに上流が無いため、開始点（取り込む側がすでに持っているコミットやタグ）を入れてください。")
    }

    @MainActor
    func load() async {
        isLoading = true
        loadError = nil
        do {
            let loaded = try await service.loadDefaults()
            defaults = loaded
            if start.isEmpty { start = loaded.defaultStart }
            if end.isEmpty { end = loaded.defaultEnd }
            if url.isEmpty, let remote = loaded.defaultRemote { url = remote.fetchURL }
        } catch {
            loadError = AdvancedText.describe(error)
        }
        isLoading = false
    }

    func chooseRemote(_ remote: HistoryOperations.Remote) {
        url = remote.fetchURL
    }

    @MainActor
    func generate() async {
        guard canGenerate else { return }
        phase = .running
        noticeText = nil
        do {
            text = try await service.generate(start: start, url: url, end: end)
            phase = .idle
        } catch {
            text = ""
            phase = .failed(AdvancedText.describe(error))
        }
    }

    func copy() {
        ToolsActions.copy(text)
        noticeText = tr("依頼文をコピーしました。")
    }

    @MainActor
    func save() {
        do {
            if let path = try AdvancedText.save(text, suggestedName: RequestPullDefaults.suggestedFileName(end: end)) {
                noticeText = tr("保存しました: \(path)")
            }
        } catch {
            noticeText = tr("保存できませんでした: \(error.localizedDescription)")
        }
    }
}

struct RequestPullWindowView: View {
    @Bindable var model: RequestPullWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ToolsHeader(
                title: "Request Pull — \(model.repositoryName)",
                subtitle: tr("公開済みのブランチを取り込んでもらうための依頼文（変更の要約と取得先）を作ります。")
            )
            Divider()
            RequestPullForm(model: model)
            Divider()
            RequestPullResult(model: model)
            Divider()
            RequestPullFooter(model: model, onClose: onClose)
        }
        .task { await model.load() }
    }
}

private struct RequestPullForm: View {
    @Bindable var model: RequestPullWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdvancedFieldRow(tr("開始点")) {
                VStack(alignment: .leading, spacing: 3) {
                    TextField("取り込む側がすでに持っているコミット・タグ", text: $model.start)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                        .accessibilityIdentifier("request-pull-start")
                    if !model.startHint.isEmpty { AdvancedHint(text: model.startHint) }
                }
            }
            AdvancedFieldRow("URL") {
                HStack(spacing: 6) {
                    TextField("取り込む側が読むリポジトリの URL", text: $model.url)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                        .accessibilityIdentifier("request-pull-url")
                    Menu("リモートから選ぶ") {
                        ForEach(model.remotes, id: \.name) { remote in
                            Button("\(remote.name)  \(remote.fetchURL)") { model.chooseRemote(remote) }
                        }
                    }
                    .fixedSize()
                    .disabled(model.remotes.isEmpty)
                    .accessibilityIdentifier("request-pull-remote-menu")
                }
            }
            AdvancedFieldRow(tr("終点")) {
                VStack(alignment: .leading, spacing: 3) {
                    TextField("HEAD", text: $model.end)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.monospaced)
                        .accessibilityIdentifier("request-pull-end")
                    AdvancedHint(text: tr("終点は上の URL にすでに Push してある必要があります。"))
                }
            }
            if let loadError = model.loadError {
                ToolsErrorBox(text: loadError)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct RequestPullResult: View {
    @Bindable var model: RequestPullWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .failed(let text) = model.phase {
                ToolsErrorBox(text: text)
                    .accessibilityIdentifier("request-pull-error")
            }
            if model.text.isEmpty {
                if model.phase == .running {
                    ProgressView().controlSize(.small)
                } else {
                    Text("作った依頼文がここに表示されます。")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    Text(model.text)
                        .font(Theme.monospaced)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("request-pull-text")
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct RequestPullFooter: View {
    @Bindable var model: RequestPullWindowModel
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let notice = model.noticeText {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("request-pull-notice")
            } else if let problem = model.inputProblem, !model.isLoading {
                AdvancedWarning(text: problem)
            }
            Spacer()
            if !model.text.isEmpty {
                Button("コピー") { model.copy() }
                    .accessibilityIdentifier("request-pull-copy")
                Button("ファイルに保存…") { model.save() }
                    .accessibilityIdentifier("request-pull-save")
            }
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
            Button("依頼文を作る") { Task { await model.generate() } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canGenerate)
                .accessibilityIdentifier("request-pull-generate")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}
