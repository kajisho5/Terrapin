import SwiftUI
import TerrapinCore

/// 画像ファイルの変更前・変更後を読み込んで見比べる。差分画面と Commit 画面の右側で使う。
///
/// `load` は `key` が変わるたびに呼び直す。読めなかったときは理由をそのまま出す。
struct ImageDiffLoaderView: View {
    /// 読み直しのきっかけ（ファイルのパスや、読み込みの回数など）。
    let key: String
    let beforeLabel: String
    let afterLabel: String
    let load: @MainActor () async throws -> ImageDiffPair

    @State private var state: LoadState = .loading

    private enum LoadState {
        case loading
        case loaded(ImageDiffPair)
        case failed(String)
    }

    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                    .accessibilityIdentifier("diff-image-loading")
            case .failed(let text):
                ErrorTextView(text: text)
                    .background(Color(nsColor: .textBackgroundColor))
                    .accessibilityIdentifier("diff-image-error")
            case .loaded(let pair):
                ImageDiffPairView(pair: pair, beforeLabel: beforeLabel, afterLabel: afterLabel)
                    .id(key)
            }
        }
        .task(id: key) {
            state = .loading
            do {
                let pair = try await load()
                guard !Task.isCancelled else { return }
                state = .loaded(pair)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed(Self.describe(error))
            }
        }
    }

    static func describe(_ error: Error) -> String {
        if let error = error as? ImageDiffError { return ImageDiffDisplay.message(for: error) }
        if let error = error as? GitError {
            return error.stderr.isEmpty ? tr("git の実行に失敗しました（終了コード \(error.exitCode)）。") : error.stderr
        }
        return String(describing: error)
    }
}

/// 取り出した画像 1 組を見せる。
///
/// 両側とも画像か「無し」なら `ImageDiffView` に任せる。片側でも LFS のポインタや大きすぎるファイルがあると、
/// `ImageDiffView` ではその側が「無し」（追加・削除）に見えてしまうため、左右に並べてその側に理由を出す。
struct ImageDiffPairView: View {
    let pair: ImageDiffPair
    let beforeLabel: String
    let afterLabel: String

    var body: some View {
        if ImageDiffDisplay.hasUnavailableSide(pair) {
            UnavailableImageDiffView(pair: pair, beforeLabel: beforeLabel, afterLabel: afterLabel)
        } else {
            ImageDiffView(
                before: pair.before.imageData, after: pair.after.imageData,
                beforeLabel: beforeLabel, afterLabel: afterLabel
            )
        }
    }
}

/// 片側（または両側）を画像として読み込まなかったときの、左右に並べた表示。
private struct UnavailableImageDiffView: View {
    let pair: ImageDiffPair
    let beforeLabel: String
    let afterLabel: String

    @State private var beforeContent: ImageSideContent = .loading
    @State private var afterContent: ImageSideContent = .loading

    var body: some View {
        HStack(spacing: 0) {
            UnavailableSidePane(title: beforeLabel, side: pair.before, content: beforeContent, idPrefix: "diff-image-before")
            Divider()
            UnavailableSidePane(title: afterLabel, side: pair.after, content: afterContent, idPrefix: "diff-image-after")
        }
        .background(Color(nsColor: .textBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diff-image-unavailable")
        .task {
            let decoded = await ImageDiffDecoder.decodeBoth(before: pair.before.imageData, after: pair.after.imageData)
            beforeContent = decoded.before
            afterContent = decoded.after
        }
    }
}

private struct UnavailableSidePane: View {
    let title: String
    let side: ImageDiffSide
    let content: ImageSideContent
    let idPrefix: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let image = content.image {
                    Text(image.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.panel)
            Divider()
            sideContent(side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(idPrefix)-pane")
    }

    @ViewBuilder
    private func sideContent(_ side: ImageDiffSide) -> some View {
        if let note = ImageDiffDisplay.unavailableNote(side) {
            message(note)
                .accessibilityIdentifier("\(idPrefix)-note")
        } else if side == .absent {
            message(tr("この側にはファイルがありません。"))
                .accessibilityIdentifier("\(idPrefix)-absent")
        } else {
            switch content {
            case .loading:
                ProgressView().controlSize(.small)
            case .image(let image):
                // 原寸を超えて引き伸ばさず、領域に収まるよう縮める。
                Image(decorative: image.cgImage, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: CGFloat(image.width), maxHeight: CGFloat(image.height))
                    .padding(12)
                    .accessibilityIdentifier("\(idPrefix)-image")
            case .failure(let reason):
                message(reason)
                    .accessibilityIdentifier("\(idPrefix)-error")
            case .absent:
                message(tr("この側にはファイルがありません。"))
                    .accessibilityIdentifier("\(idPrefix)-absent")
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .textSelection(.enabled)
            .padding(16)
            .frame(maxWidth: 360)
    }
}
