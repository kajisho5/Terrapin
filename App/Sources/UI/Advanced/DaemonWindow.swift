import AppKit
import Observation
import SwiftUI
import SystemConfiguration
import TerrapinCore

/// Daemon（`git daemon`）の画面の状態。画面に関わる変更はメインスレッドで行う。
///
/// 動いている git-daemon は `GitDaemonRegistry.shared` に載るので、アプリの終了時は
/// `GitDaemonRegistry.shared.stopAll()` でまとめて止められる。窓を閉じたときは `stop()` を呼ぶ。
@Observable
final class DaemonWindowModel {
    enum Phase: Equatable {
        case idle
        case running
        /// 利用者が止めた。
        case stopped
        /// 止める前に終わった（ポートが使用中など）。値は終了コード。
        case exited(Int32)
        case failed(String)
    }

    private enum Event: Sendable {
        case output(GitOutputLine)
        case exited(Int32)
    }

    var portText = String(DaemonOptions.defaultPort)
    /// true のときだけ、同じネットワークのほかのコンピュータからも繋がる。
    var exposeToNetwork = false
    var allowPush = false
    /// ネットワークに公開するときに URL に出す、このコンピュータの名前。
    var hostName = ""

    private(set) var availability: DaemonAvailability?
    private(set) var loadError: String?
    private(set) var output = AdvancedOutputBuffer()
    private(set) var phase: Phase = .idle
    /// 起動したときの指定（動いている間の URL の表示に使う）。
    private(set) var runningOptions: DaemonOptions?
    private(set) var noticeText: String?

    let root: String
    private let runner: GitRunner
    @ObservationIgnored private var process: GitDaemonProcess?
    @ObservationIgnored private var stopRequested = false

    init(root: String, runner: GitRunner) {
        self.root = root
        self.runner = runner
    }

    deinit {
        // 窓が閉じられて画面の状態ごと捨てられるときも、子プロセスは残さない。
        process?.stop(timeout: 1)
    }

    var repositoryName: String { (root as NSString).lastPathComponent }
    var isRunning: Bool { phase == .running }

    /// 入力から組み立てた指定。ポートが数字でないときは nil。
    var options: DaemonOptions? {
        guard let port = Int(portText.trimmingCharacters(in: .whitespaces)) else { return nil }
        return DaemonOptions(repositoryRoot: root, port: port, exposeToNetwork: exposeToNetwork, allowPush: allowPush)
    }

    var optionsProblem: String? {
        guard let options else { return tr("ポートは数字で入れてください。") }
        return options.problem
    }

    var canStart: Bool {
        !isRunning && optionsProblem == nil && (availability?.isAvailable ?? false)
    }

    /// 接続に使う URL。動いている間は起動したときの指定で出す。
    var connectionURL: String? {
        guard let options = runningOptions ?? options, options.problem == nil else { return nil }
        return DaemonOptions.connectionURL(options, host: hostName)
    }

    /// 実行する内容（画面に見せる用）。
    var commandLine: String? {
        guard let options, let arguments = try? DaemonOptions.arguments(options) else { return nil }
        return "git " + arguments.joined(separator: " ")
    }

    @MainActor
    func load() async {
        loadError = nil
        do {
            availability = try await GitDaemonSupport.availability(runner: runner)
        } catch {
            loadError = AdvancedText.describe(error)
        }
        if hostName.isEmpty { hostName = Self.bonjourHostName() ?? "" }
    }

    /// このコンピュータの Bonjour 名（システム設定の「共有」の「ローカルホスト名」）に `.local` を付けたもの。
    ///
    /// `ProcessInfo.processInfo.hostName` は名前を DNS で引き直す。CI の Mac のように名前が `.local` で終わると、
    /// その解決はローカルネットワークの操作になり、窓を開いただけで macOS 15 以降の
    /// 「ローカルネットワーク上のデバイスを探す」許可ダイアログが出てしまう（TN3179 の DNS operations）。
    /// ここでは設定の値を読むだけで、名前の解決（通信）はしない。
    static func bonjourHostName() -> String? {
        guard let name = SCDynamicStoreCopyLocalHostName(nil) as String?, !name.isEmpty else { return nil }
        return name + ".local"
    }

    @MainActor
    func start() {
        guard canStart, let options, case .available(let program)? = availability else { return }
        let created: GitDaemonProcess
        do {
            created = try GitDaemonProcess(runner: runner, programPath: program, options: options)
        } catch {
            phase = .failed(AdvancedText.describe(error))
            return
        }
        output.clear()
        noticeText = nil
        stopRequested = false
        if let commandLine { output.note("$ " + commandLine) }

        // 出力は裏のスレッドから届く。届いた順を保ったまま、メインスレッドで画面に足す。
        let (stream, continuation) = AsyncStream<Event>.makeStream()
        Task { @MainActor [weak self] in
            for await event in stream {
                guard let self else { return }
                switch event {
                case .output(let line):
                    self.output.append(line)
                case .exited(let code):
                    self.finish(code: code)
                }
            }
        }
        do {
            try created.start(
                onOutput: { continuation.yield(.output($0)) },
                onExit: { code in
                    continuation.yield(.exited(code))
                    continuation.finish()
                }
            )
        } catch {
            continuation.finish()
            phase = .failed(AdvancedText.describe(error))
            return
        }
        process = created
        runningOptions = options
        phase = .running
    }

    @MainActor
    private func finish(code: Int32) {
        process = nil
        runningOptions = nil
        phase = stopRequested ? .stopped : .exited(code)
    }

    /// 止める。終了は `onExit` 経由で画面に反映される。止め終わるまで裏で待つ。
    @MainActor
    func stop() {
        guard let process else { return }
        stopRequested = true
        Task { @MainActor [weak self] in
            // 止め終わるまでの待ちで画面を止めないよう、待つのは裏で行う。
            let stopped = await Task.detached { process.stop(timeout: 3) }.value
            if !stopped {
                self?.noticeText = tr("git daemon の終了を確認できませんでした。アクティビティモニタで git-daemon が残っていないか確認してください。")
            }
        }
    }

    /// 窓を閉じるときに呼ぶ。終わるまで待つ（最大で数秒）。窓の閉じる通知（メインスレッド）から呼ばれる。
    func stopAndWait() {
        guard let process else { return }
        stopRequested = true
        process.stop(timeout: 3)
    }

    func copyURL() {
        guard let connectionURL else { return }
        ToolsActions.copy(connectionURL)
        noticeText = tr("URL をコピーしました。")
    }
}

struct DaemonWindowView: View {
    @Bindable var model: DaemonWindowModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            DaemonOptionsPane(model: model)
            Divider()
            DaemonURLBar(model: model)
            Divider()
            AdvancedOutputView(lines: model.output.lines, placeholder: tr("起動すると、ここに git daemon の記録（接続の受け付けなど）が表示されます。"))
                .accessibilityIdentifier("daemon-output")
            Divider()
            footer
        }
        .task { await model.load() }
        .onDisappear { model.stopAndWait() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Daemon — \(model.repositoryName)")
                    .font(.system(size: 14, weight: .semibold))
                Text("このリポジトリを git:// で読めるようにします。認証はありません。窓を閉じると止まります。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            DaemonStatusLabel(phase: model.phase)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let notice = model.noticeText {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else if !model.isRunning, let problem = model.optionsProblem {
                AdvancedWarning(text: problem)
            }
            Spacer()
            Button("閉じる") { onClose() }
                .keyboardShortcut(.cancelAction)
            if model.isRunning {
                Button("停止") { model.stop() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("daemon-stop")
            } else {
                Button("起動") { startConfirmingNetwork() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canStart)
                    .accessibilityIdentifier("daemon-start")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    /// ネットワークに公開するときは、起動の直前にもう一度確かめる。
    private func startConfirmingNetwork() {
        if model.exposeToNetwork {
            guard ToolsActions.confirm(
                title: tr("ネットワークに公開して起動しますか？"),
                message: tr("同じネットワークにいる誰でも、認証なしでこのリポジトリの中身（すべてのブランチとタグ）を取得できるようになります。")
                    + (model.allowPush ? tr("書き込み（Push）も受け付けるため、誰でもこのリポジトリを書き換えられます。") : ""),
                button: tr("公開して起動")
            ) else { return }
        }
        model.start()
    }
}

private struct DaemonStatusLabel: View {
    let phase: DaemonWindowModel.Phase

    var body: some View {
        Group {
            switch phase {
            case .idle:
                EmptyView()
            case .running:
                Label("待ち受け中", systemImage: "dot.radiowaves.left.and.right").foregroundStyle(.green)
            case .stopped:
                Label("停止しました", systemImage: "stop.circle.fill").foregroundStyle(.secondary)
            case .exited(let code):
                Label(tr("終了しました（終了コード \(code)）"), systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            case .failed:
                Label("起動できませんでした", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
        }
        .font(.system(size: 12))
        .accessibilityIdentifier("daemon-status")
    }
}

private struct DaemonOptionsPane: View {
    @Bindable var model: DaemonWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .missing(let execPath)? = model.availability {
                AdvancedWarning(text: tr("この git には git daemon がありません（\(execPath) に git-daemon が見つかりません）。設定で別の git を選んでください。"))
            }
            if let loadError = model.loadError {
                ToolsErrorBox(text: loadError)
            }
            if case .failed(let text) = model.phase {
                ToolsErrorBox(text: text)
            }
            AdvancedFieldRow(tr("ポート")) {
                TextField(String(DaemonOptions.defaultPort), text: $model.portText)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.monospaced)
                    .frame(width: 90)
                    .accessibilityIdentifier("daemon-port")
                Spacer(minLength: 0)
            }
            AdvancedFieldRow(tr("公開範囲")) {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("ネットワークに公開する（同じネットワークの誰でも読めるようにする）", isOn: networkBinding)
                        .accessibilityIdentifier("daemon-expose-network")
                    AdvancedHint(text: model.exposeToNetwork
                        ? tr("すべてのネットワークインターフェースで待ち受けます。")
                        : tr("このコンピュータの中（127.0.0.1）だけで待ち受けます。ほかのコンピュータからは繋がりません。"))
                    if model.exposeToNetwork {
                        HStack(spacing: 6) {
                            Text("URL に出す名前").font(.system(size: 11))
                            TextField("このコンピュータの名前または IP アドレス", text: $model.hostName)
                                .textFieldStyle(.roundedBorder)
                                .font(Theme.monospaced)
                                .accessibilityIdentifier("daemon-host")
                        }
                    }
                }
            }
            AdvancedFieldRow(tr("書き込み")) {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Push を受け付ける（receive-pack）", isOn: pushBinding)
                        .accessibilityIdentifier("daemon-allow-push")
                    if model.allowPush {
                        AdvancedWarning(text: tr("繋がった人は誰でも、認証なしでこのリポジトリにブランチやタグを書き込めます。"))
                    }
                }
            }
        }
        .disabled(model.isRunning)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// ネットワークへの公開は、入れるときに確認する。
    private var networkBinding: Binding<Bool> {
        Binding(
            get: { model.exposeToNetwork },
            set: { newValue in
                if newValue {
                    guard ToolsActions.confirm(
                        title: tr("ネットワークに公開しますか？"),
                        message: tr("同じネットワークにいる誰でも、認証なしでこのリポジトリの中身を取得できるようになります。カフェや会社など、知らない人もいるネットワークでは使わないでください。"),
                        button: tr("公開する")
                    ) else { return }
                }
                model.exposeToNetwork = newValue
            }
        )
    }

    /// 書き込みの受け付けは、入れるときに確認する。
    private var pushBinding: Binding<Bool> {
        Binding(
            get: { model.allowPush },
            set: { newValue in
                if newValue {
                    guard ToolsActions.confirm(
                        title: tr("Push を受け付けますか？"),
                        message: tr("繋がった人は誰でも、認証なしでこのリポジトリにブランチやタグを書き込めるようになります（既存のブランチの書き換えも含みます）。信頼できる相手とだけ使ってください。"),
                        button: tr("受け付ける")
                    ) else { return }
                }
                model.allowPush = newValue
            }
        )
    }
}

private struct DaemonURLBar: View {
    @Bindable var model: DaemonWindowModel

    var body: some View {
        HStack(spacing: 8) {
            Text("接続用の URL")
                .font(.system(size: 12, weight: .semibold))
            Text(model.connectionURL ?? "—")
                .font(Theme.monospaced)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityIdentifier("daemon-url")
            Spacer(minLength: 8)
            Button("コピー") { model.copyURL() }
                .disabled(model.connectionURL == nil)
                .accessibilityIdentifier("daemon-copy-url")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.panel)
    }
}
