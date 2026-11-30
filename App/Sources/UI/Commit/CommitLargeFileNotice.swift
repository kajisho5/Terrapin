import SwiftUI
import TerrapinCore

/// Commit 画面の下の欄の上に、Git LFS で追跡していない大きなファイルを選んでいるときの注意を出す（Issue #33）。
/// 判定は `LargeFileCheck`。注意だけで、コミットは止めない。
struct CommitLargeFileNotice: ViewModifier {
    let model: CommitWindowModel
    @State private var found: [LargeFile] = []

    /// 調べる対象（チェックしたファイル。フォルダは中身が分からないので除く）。変わったら調べ直す。
    private var candidates: [String] {
        model.files.filter { $0.isChecked && !$0.isDirectory }.map(\.id)
    }

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !found.isEmpty {
                notice
            }
            content
        }
        .task(id: candidates) {
            let paths = candidates
            do {
                let result = try await LargeFileCheck.find(paths: paths, root: model.root, runner: model.runner)
                guard !Task.isCancelled else { return }
                found = result
            } catch {
                // 調べられなかったときは注意を出さない（コミットの邪魔はしない）。理由はログに残す。
                guard !Task.isCancelled else { return }
                Log.host.error("large file check failed: \(String(describing: error), privacy: .public)")
                found = []
            }
        }
    }

    private var notice: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Git LFS で追跡していない大きなファイル（\(StructureText.size(LargeFileCheck.defaultThreshold)) 超）を選んでいます。リポジトリが重くなり、リモートに送れないことがあります。"))
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
                Text(found.map { tr("\($0.path)（\(StructureText.size($0.size))）") }.joined(separator: tr("、")))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("commit-large-file-warning")
    }
}
