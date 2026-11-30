import AppKit
import Observation
import SwiftUI
import TerrapinCore
import TerrapinIPC

/// 「情報」画面の状態。1 つのファイル・フォルダについて Git が持っている情報を出し、索引の印と実行権を切り替える。
@Observable
final class InfoWindowModel {
    private(set) var info: FileInfo?
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorText: String?

    let root: String
    /// リポジトリの最上位からの相対パス。
    let path: String
    private let service: FileInfoService
    private let queue: RepositoryQueue

    init(root: String, path: String, runner: GitRunner, queue: RepositoryQueue) {
        self.root = root
        self.path = path
        self.service = FileInfoService(runner: runner)
        self.queue = queue
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var name: String { TrackedFileNames.name(of: path) }

    /// 索引の印・実行権を切り替えられるか（追跡中のファイルだけ）。
    var canEditIndex: Bool { !isWorking && !isLoading && info?.flags != nil }

    @MainActor
    func load() async {
        isLoading = true
        let service = self.service
        let root = self.root
        let path = self.path
        do {
            info = try await service.load(root: root, path: path)
            errorText = nil
        } catch {
            errorText = InfoErrorText.describe(error)
        }
        isLoading = false
    }

    @MainActor
    func setAssumeUnchanged(_ value: Bool) async {
        let service = self.service
        let root = self.root
        let path = self.path
        await write { try await service.setAssumeUnchanged(root: root, path: path, value) }
    }

    @MainActor
    func setSkipWorktree(_ value: Bool) async {
        let service = self.service
        let root = self.root
        let path = self.path
        await write { try await service.setSkipWorktree(root: root, path: path, value) }
    }

    @MainActor
    func setExecutable(_ value: Bool) async {
        let service = self.service
        let root = self.root
        let path = self.path
        await write { try await service.setExecutable(root: root, path: path, value) }
    }

    /// 索引を書き換える操作を順番待ちに通して実行し、読み直す。
    @MainActor
    private func write(_ operation: @escaping @Sendable () async throws -> Void) async {
        guard canEditIndex else { return }
        isWorking = true
        errorText = nil
        var failure: String?
        do {
            try await queue.write(root: root) { try await operation() }
        } catch {
            failure = InfoErrorText.describe(error)
        }
        isWorking = false
        await load()
        // 読み直しで消えないよう、書き込みの失敗は読み直しの後で出す。
        if let failure { errorText = failure }
    }
}

/// エラーを画面に出す文字列にする。
enum InfoErrorText {
    static func describe(_ error: Error) -> String {
        if let parse = error as? FileInfoParseError {
            return tr("git の出力を読み取れませんでした: \(parse.record)")
        }
        return DailyErrorText.describe(error)
    }
}

/// 画面に出す言葉。
enum InfoLabels {
    static func state(_ state: BadgeState) -> String {
        switch state {
        case .conflict: return tr("競合")
        case .modified: return tr("変更")
        case .added: return tr("追加", context: "状態")
        case .untracked: return tr("未追跡")
        case .clean: return tr("変更なし")
        case .ignored: return tr("無視")
        case .none: return tr("Git の対象外")
        }
    }

    static func mode(_ mode: FileInfo.IndexMode) -> String {
        switch mode {
        case .regular: return tr("100644（普通のファイル）")
        case .executable: return tr("100755（実行できるファイル）")
        case .symlink: return tr("120000（シンボリックリンク）")
        case .submodule: return tr("160000（サブモジュール）")
        case .other(let value): return value
        }
    }
}

struct InfoWindowView: View {
    @Bindable var model: InfoWindowModel
    /// このパスの履歴を開く。
    let onShowLog: (_ isFolder: Bool) -> Void
    /// Blame を開く（ファイルのとき）。
    let onShowBlame: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DailyHeader(title: tr("情報 — \(model.name)"), subtitle: "\(model.repositoryName) / \(model.path)")
            Divider()
            if let info = model.info {
                ScrollView {
                    InfoContent(model: model, info: info)
                        .padding(14)
                }
            } else if model.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer(minLength: 0)
            }
            if let errorText = model.errorText {
                Divider()
                DailyErrorBox(text: errorText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
            DailyFooterBar {
                if model.isWorking || (model.isLoading && model.info != nil) {
                    ProgressView().controlSize(.small)
                }
                Button("Finder で表示") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.root).appendingPathComponent(model.path)])
                }
                .accessibilityIdentifier("info-reveal")
                Button("履歴を見る") { onShowLog(model.info?.isDirectory ?? false) }
                    .disabled(model.info == nil)
                    .accessibilityIdentifier("info-log")
                if let info = model.info, !info.isDirectory {
                    Button("Blame") { onShowBlame() }
                        .disabled(!info.isTracked || info.mode == .submodule)
                        .accessibilityIdentifier("info-blame")
                }
                Button {
                    Task { await model.load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("更新")
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.isLoading || model.isWorking)
                .accessibilityIdentifier("info-reload")
                Button("閉じる") { onClose() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .task { await model.load() }
    }
}

/// 情報の本体。項目名と値を 2 列に並べる。
private struct InfoContent: View {
    @Bindable var model: InfoWindowModel
    let info: FileInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            InfoSection(title: tr("Git の状態")) {
                InfoRow(label: tr("パス")) {
                    Text(info.path + (info.isDirectory ? "/" : ""))
                        .font(Theme.monospaced)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("info-path")
                }
                InfoRow(label: tr("状態")) {
                    HStack(spacing: 6) {
                        StructureMark(text: InfoLabels.state(info.state), color: Theme.badgeColor(info.state))
                        if !info.kinds.isEmpty {
                            Text(info.kinds.map(\.rawValue).joined(separator: ", "))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("info-state")
                }
                InfoRow(label: tr("追跡")) {
                    Text(trackingText)
                        .accessibilityIdentifier("info-tracked")
                }
                InfoRow(label: "Git LFS") {
                    Text(lfsText)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("info-lfs")
                }
                if let rule = info.ignoreRule {
                    InfoRow(label: tr("無視の規則")) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.pattern)
                                .font(Theme.monospaced)
                            Text(tr("\(rule.source) の \(rule.line) 行目"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .textSelection(.enabled)
                        .accessibilityIdentifier("info-ignore-rule")
                    }
                }
            }

            InfoSection(title: tr("最後にこのパスを変えたコミット")) {
                if let commit = info.lastCommit {
                    InfoRow(label: tr("コミット")) {
                        Text(commit.hash)
                            .font(Theme.monospaced)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("info-commit-hash")
                    }
                    InfoRow(label: tr("作者")) {
                        Text("\(commit.authorName) <\(commit.authorEmail)>")
                            .textSelection(.enabled)
                    }
                    InfoRow(label: tr("日時")) {
                        Text(DailyFormat.dateText(commit.date))
                    }
                    InfoRow(label: tr("件名")) {
                        Text(commit.subject)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("info-commit-subject")
                    }
                } else {
                    Text("このパスを含むコミットはまだありません。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("info-no-commit")
                }
            }

            if let flags = info.flags {
                InfoSection(title: tr("索引")) {
                    if let mode = info.mode {
                        InfoRow(label: tr("モード")) {
                            Text(InfoLabels.mode(mode))
                                .font(Theme.monospaced)
                                .accessibilityIdentifier("info-mode")
                        }
                        InfoRow(label: tr("実行権")) {
                            Toggle("実行できるファイルとして記録する（--chmod=+x）", isOn: Binding(
                                get: { mode == .executable },
                                set: { value in Task { await model.setExecutable(value) } }
                            ))
                            .toggleStyle(.checkbox)
                            .disabled(!model.canEditIndex || !mode.canToggleExecutable)
                            .accessibilityIdentifier("info-executable")
                        }
                    }
                    InfoRow(label: tr("印")) {
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle("変更されていないものとして扱う（assume-unchanged）", isOn: Binding(
                                get: { flags.assumeUnchanged },
                                set: { value in Task { await model.setAssumeUnchanged(value) } }
                            ))
                            .toggleStyle(.checkbox)
                            .disabled(!model.canEditIndex)
                            .accessibilityIdentifier("info-assume-unchanged")
                            Toggle("作業ツリーの内容を見ない（skip-worktree）", isOn: Binding(
                                get: { flags.skipWorktree },
                                set: { value in Task { await model.setSkipWorktree(value) } }
                            ))
                            .toggleStyle(.checkbox)
                            .disabled(!model.canEditIndex)
                            .accessibilityIdentifier("info-skip-worktree")
                            Text("どちらも、印を付けている間はこのファイルの変更が一覧やコミットに出なくなります。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            InfoSection(title: tr(".gitattributes の属性")) {
                if info.attributes.isEmpty {
                    Text("指定されている属性はありません。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(info.attributes.enumerated()), id: \.offset) { _, attribute in
                            Text("\(attribute.name): \(attribute.value)")
                                .font(Theme.monospaced)
                                .textSelection(.enabled)
                        }
                    }
                    .accessibilityIdentifier("info-attributes")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var trackingText: String {
        if info.isDirectory {
            return info.isTracked ? tr("追跡中のファイルを含みます") : tr("追跡中のファイルはありません")
        }
        return info.isTracked ? tr("追跡中") : tr("追跡していません")
    }

    private var lfsText: String {
        if let pointer = info.lfsPointer {
            return tr("LFS のファイル（\(pointer.oidType):\(String(pointer.oid.prefix(12)))…、実体 \(StructureText.size(pointer.size))）")
        }
        if info.isLFSByAttribute {
            return tr("LFS の対象（.gitattributes の filter=lfs）")
        }
        return tr("LFS のファイルではありません")
    }
}

/// 見出しつきのまとまり。
private struct InfoSection<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                content
            }
            Divider()
        }
    }
}

/// 項目名と値の 1 行。
private struct InfoRow<Value: View>: View {
    let label: String
    let value: Value

    init(label: String, @ViewBuilder value: () -> Value) {
        self.label = label
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)
            value
                .font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
