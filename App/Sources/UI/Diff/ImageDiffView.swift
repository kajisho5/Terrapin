import AppKit
import ImageIO
import SwiftUI

/// 画像の変更前・変更後を見比べる部品（TortoiseIDiff 相当）。
///
/// - 片方が nil のときは 1 枚だけ表示し、「追加」「削除」と示す。
/// - 渡したバイト列が画像として読めないときは、その理由を表示する。
/// - 表示するデータを差し替えるときは、データが変われば自動で読み直す（大きさと先頭・末尾の
///   バイトで変化を見るため、同じ大きさで中間だけが違うデータへの差し替えは、呼ぶ側で `.id(_:)` を付けて作り直す）。
struct ImageDiffView: View {
    let before: Data?
    let after: Data?
    let beforeLabel: String
    let afterLabel: String

    @State private var beforeContent: ImageSideContent = .loading
    @State private var afterContent: ImageSideContent = .loading
    @State private var displayMode: ImageDiffDisplayMode = .sideBySide
    @State private var zoom: ImageDiffZoom = .fit
    @State private var overlayOpacity: Double = 0.5
    @State private var swipePosition: CGFloat = 0.5

    init(before: Data?, after: Data?, beforeLabel: String, afterLabel: String) {
        self.before = before
        self.after = after
        self.beforeLabel = beforeLabel
        self.afterLabel = afterLabel
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if canBlend && displayMode == .overlay { opacityBar }
            if canBlend && displayMode == .swipe { swipeHint }
            content
        }
        .background(Color(nsColor: .textBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("image-diff-view")
        .task(id: loadKey) {
            let decoded = await ImageDiffDecoder.decodeBoth(before: before, after: after)
            beforeContent = decoded.before
            afterContent = decoded.after
        }
    }

    // MARK: - 状態

    private struct LoadKey: Hashable {
        let beforeCount: Int?
        let afterCount: Int?
        let beforeEdges: Data?
        let afterEdges: Data?
    }

    private var loadKey: LoadKey {
        func edges(_ data: Data?) -> Data? {
            guard let data else { return nil }
            return data.prefix(32) + data.suffix(32)
        }
        return LoadKey(
            beforeCount: before?.count, afterCount: after?.count,
            beforeEdges: edges(before), afterEdges: edges(after)
        )
    }

    private var beforeImage: DecodedImage? { beforeContent.image }
    private var afterImage: DecodedImage? { afterContent.image }

    /// 重ねる・スワイプは、両方が画像として読めるときだけ使える。
    private var canBlend: Bool { beforeImage != nil && afterImage != nil }

    /// 倍率を決めるための、表示する画像すべてを入れる大きさ。
    private var unionSize: CGSize {
        let images = [beforeImage, afterImage].compactMap { $0 }
        return CGSize(
            width: CGFloat(images.map(\.width).max() ?? 0),
            height: CGFloat(images.map(\.height).max() ?? 0)
        )
    }

    private var isBothPresent: Bool { before != nil && after != nil }

    // MARK: - ツールバー

    private var toolbar: some View {
        HStack(spacing: 12) {
            if isBothPresent {
                Picker("表示", selection: $displayMode) {
                    ForEach(ImageDiffDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 280)
                .disabled(!canBlend && beforeContent.isFinished && afterContent.isFinished)
                .accessibilityIdentifier("image-diff-mode-picker")
            }
            Spacer(minLength: 0)
            zoomControls
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.panel)
    }

    private var zoomControls: some View {
        HStack(spacing: 6) {
            Button {
                zoom = zoom.stepped(up: false)
            } label: {
                Image(systemName: "minus")
            }
            .help("縮小")
            .accessibilityLabel("縮小")
            .accessibilityIdentifier("image-diff-zoom-out")

            Picker("倍率", selection: $zoom) {
                ForEach(ImageDiffZoom.choices(including: zoom), id: \.self) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .labelsHidden()
            .frame(width: 130)
            .accessibilityIdentifier("image-diff-zoom-picker")

            Button {
                zoom = zoom.stepped(up: true)
            } label: {
                Image(systemName: "plus")
            }
            .help("拡大")
            .accessibilityLabel("拡大")
            .accessibilityIdentifier("image-diff-zoom-in")
        }
    }

    private var opacityBar: some View {
        HStack(spacing: 8) {
            Text("変更前")
            Slider(value: $overlayOpacity, in: 0...1)
                .accessibilityLabel("変更後の不透明度")
                .accessibilityValue("\(Int((overlayOpacity * 100).rounded()))%")
                .accessibilityIdentifier("image-diff-opacity-slider")
            Text("変更後")
            Text("\(Int((overlayOpacity * 100).rounded()))%")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var swipeHint: some View {
        HStack(spacing: 8) {
            Text("仕切りの左側が変更前、右側が変更後です。画像の上をドラッグして動かします。")
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: - 本体

    @ViewBuilder
    private var content: some View {
        if before == nil && after == nil {
            Text("比較する画像がありません。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("image-diff-empty")
        } else if beforeContent.isLoading || afterContent.isLoading {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("image-diff-loading")
        } else if before == nil {
            singlePane(title: afterLabel, content: afterContent, badge: .added, idPrefix: "image-diff-after")
        } else if after == nil {
            singlePane(title: beforeLabel, content: beforeContent, badge: .removed, idPrefix: "image-diff-before")
        } else if canBlend && displayMode == .overlay, let beforeImage, let afterImage {
            blendPane { scale in
                ZStack {
                    ScaledImage(image: beforeImage, scale: scale)
                    ScaledImage(image: afterImage, scale: scale).opacity(overlayOpacity)
                }
                .frame(width: unionSize.width * scale, height: unionSize.height * scale)
                .accessibilityIdentifier("image-diff-overlay-canvas")
            }
        } else if canBlend && displayMode == .swipe, let beforeImage, let afterImage {
            blendPane { scale in
                swipeCanvas(before: beforeImage, after: afterImage, scale: scale)
            }
        } else {
            sideBySide
        }
    }

    private var sideBySide: some View {
        VStack(spacing: 0) {
            if !canBlend {
                Text("片方を画像として読めないため、重ねる・スワイプは使えません。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Theme.panel)
                    .overlay(alignment: .bottom) { Divider() }
                    .accessibilityIdentifier("image-diff-blend-unavailable")
            }
            HStack(spacing: 0) {
                ImagePane(
                    title: beforeLabel, content: beforeContent, badge: nil, zoom: zoom,
                    unionSize: unionSize, idPrefix: "image-diff-before"
                )
                Divider()
                ImagePane(
                    title: afterLabel, content: afterContent, badge: nil, zoom: zoom,
                    unionSize: unionSize, idPrefix: "image-diff-after"
                )
            }
        }
    }

    private func singlePane(
        title: String, content: ImageSideContent, badge: ImageDiffBadge, idPrefix: String
    ) -> some View {
        ImagePane(
            title: title, content: content, badge: badge, zoom: zoom,
            unionSize: unionSize, idPrefix: idPrefix
        )
    }

    /// 重ねる・スワイプで使う、見出し 1 つ＋スクロール付きの表示領域。
    private func blendPane<CanvasContent: View>(@ViewBuilder canvas: @escaping (CGFloat) -> CanvasContent) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                SideInfoLabel(title: beforeLabel, content: beforeContent, idPrefix: "image-diff-before")
                Spacer(minLength: 0)
                SideInfoLabel(title: afterLabel, content: afterContent, idPrefix: "image-diff-after")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            ImageViewport(zoom: zoom, unionSize: unionSize, canvas: canvas)
        }
    }

    private func swipeCanvas(before: DecodedImage, after: DecodedImage, scale: CGFloat) -> some View {
        let width = unionSize.width * scale
        let height = unionSize.height * scale
        return ZStack(alignment: .leading) {
            ScaledImage(image: before, scale: scale)
                .frame(width: width, height: height)
            ScaledImage(image: after, scale: scale)
                .frame(width: width, height: height)
                .mask(alignment: .trailing) {
                    Rectangle().frame(width: width * (1 - swipePosition), height: height)
                        .frame(width: width, height: height, alignment: .trailing)
                }
            Rectangle()
                .fill(Color.accentColor)
                .frame(width: 2, height: height)
                .offset(x: width * swipePosition - 1)
                .allowsHitTesting(false)
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { value in
                guard width > 0 else { return }
                swipePosition = min(max(value.location.x / width, 0), 1)
            }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("仕切りの位置")
        .accessibilityValue("\(Int((swipePosition * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: swipePosition = min(swipePosition + 0.1, 1)
            case .decrement: swipePosition = max(swipePosition - 0.1, 0)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("image-diff-swipe-canvas")
    }
}

// MARK: - 表示の種類・倍率・バッジ

enum ImageDiffDisplayMode: String, CaseIterable, Identifiable {
    case sideBySide
    case overlay
    case swipe

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sideBySide: return tr("左右に並べる")
        case .overlay: return tr("重ねる")
        case .swipe: return tr("スワイプ")
        }
    }
}

enum ImageDiffZoom: Hashable {
    /// 表示領域に収まる倍率（拡大はしない）。
    case fit
    case factor(CGFloat)

    private static let presets: [CGFloat] = [0.25, 0.5, 1, 2, 4]
    private static let steps: [CGFloat] = [0.1, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 8]

    var title: String {
        switch self {
        case .fit: return tr("画面に合わせる")
        case .factor(let value): return "\(Int((value * 100).rounded()))%"
        }
    }

    /// 選択肢。いまの倍率が一覧に無い（−／＋で動かした）ときは、それも並べる。
    static func choices(including current: ImageDiffZoom) -> [ImageDiffZoom] {
        var result: [ImageDiffZoom] = [.fit] + presets.map { .factor($0) }
        if !result.contains(current) { result.append(current) }
        return result
    }

    /// −／＋で 1 段階動かす。「画面に合わせる」からは 100% を基準にする。
    func stepped(up: Bool) -> ImageDiffZoom {
        let current: CGFloat
        switch self {
        case .fit: current = 1
        case .factor(let value): current = value
        }
        if up, let next = Self.steps.first(where: { $0 > current + 0.001 }) { return .factor(next) }
        if !up, let previous = Self.steps.last(where: { $0 < current - 0.001 }) { return .factor(previous) }
        return .factor(current)
    }

    func scale(available: CGSize, content: CGSize) -> CGFloat {
        switch self {
        case .factor(let value): return value
        case .fit:
            guard content.width > 0, content.height > 0 else { return 1 }
            let margin: CGFloat = 24
            let widthScale = max(available.width - margin, 1) / content.width
            let heightScale = max(available.height - margin, 1) / content.height
            return min(1, widthScale, heightScale)
        }
    }
}

enum ImageDiffBadge {
    case added
    case removed

    var title: String {
        switch self {
        case .added: return tr("追加", context: "状態")
        case .removed: return tr("削除", context: "状態")
        }
    }
}

// MARK: - 部品

/// 見出し（ラベル・追加/削除・大きさ）と、スクロールできる画像の領域。
private struct ImagePane: View {
    let title: String
    let content: ImageSideContent
    let badge: ImageDiffBadge?
    let zoom: ImageDiffZoom
    let unionSize: CGSize
    let idPrefix: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SideInfoLabel(title: title, content: content, idPrefix: idPrefix)
                if let badge {
                    Text(badge.title)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .foregroundStyle(badge == .added ? Theme.addedText : Theme.removedText)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(badge == .added ? Theme.addedBackground : Theme.removedBackground)
                        )
                        .accessibilityIdentifier(badge == .added ? "image-diff-badge-added" : "image-diff-badge-removed")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            ImageViewport(zoom: zoom, unionSize: unionSize) { scale in
                switch content {
                case .image(let image):
                    ScaledImage(image: image, scale: scale)
                case .failure(let reason):
                    Text(reason)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(16)
                        .frame(maxWidth: 360)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 4))
                        .accessibilityIdentifier("\(idPrefix)-error")
                case .loading:
                    ProgressView().controlSize(.small)
                case .absent:
                    EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(idPrefix)-pane")
    }
}

/// 「ラベル　幅×高さ　バイト数」の 1 行。
private struct SideInfoLabel: View {
    let title: String
    let content: ImageSideContent
    let idPrefix: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityIdentifier("\(idPrefix)-label")
            if let image = content.image {
                Text(image.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityIdentifier("\(idPrefix)-info")
            }
        }
    }
}

/// 市松模様の上にスクロール領域を置き、中身を中央に寄せる。
private struct ImageViewport<CanvasContent: View>: View {
    let zoom: ImageDiffZoom
    let unionSize: CGSize
    @ViewBuilder let canvas: (CGFloat) -> CanvasContent

    var body: some View {
        GeometryReader { geometry in
            let scale = zoom.scale(available: geometry.size, content: unionSize)
            ScrollView([.horizontal, .vertical]) {
                canvas(scale)
                    .padding(12)
                    .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
            }
        }
        .background(CheckerboardBackground())
    }
}

/// 透過が分かる市松模様。
private struct CheckerboardBackground: View {
    private let cell: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(nsColor: .textBackgroundColor)))
            var squares = Path()
            let rows = Int((size.height / cell).rounded(.up))
            let columns = Int((size.width / cell).rounded(.up))
            for row in 0..<max(rows, 0) {
                for column in 0..<max(columns, 0) where (row + column) % 2 == 0 {
                    squares.addRect(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
                }
            }
            context.fill(squares, with: .color(Color.primary.opacity(0.08)))
        }
        .accessibilityHidden(true)
        .accessibilityIdentifier("image-diff-checkerboard")
    }
}

/// 画素をそのまま（1 画素 = 倍率 × 1 ポイント）並べる画像。拡大が大きいときは画素を補間しない。
private struct ScaledImage: View {
    let image: DecodedImage
    let scale: CGFloat

    var body: some View {
        Image(decorative: image.cgImage, scale: 1)
            .resizable()
            .interpolation(scale >= 2 ? .none : .high)
            .frame(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            .overlay(Rectangle().strokeBorder(Theme.separator, lineWidth: 1))
    }
}

// MARK: - 読み込み

/// 読み込んだ画像。
struct DecodedImage: @unchecked Sendable {
    let cgImage: CGImage
    let width: Int
    let height: Int
    let byteCount: Int

    /// 例: `320 × 240 px　12.3 KB`
    var summary: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
        return tr("\(width) × \(height) px　\(size)")
    }
}

enum ImageSideContent {
    case loading
    /// その側にファイルが無い（追加・削除）。
    case absent
    case image(DecodedImage)
    case failure(String)

    var image: DecodedImage? {
        if case .image(let image) = self { return image }
        return nil
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var isFinished: Bool { !isLoading }
}

private struct DecodedPair: @unchecked Sendable {
    let before: ImageSideContent
    let after: ImageSideContent
}

enum ImageDiffDecoder {
    static func decodeBoth(before: Data?, after: Data?) async -> (before: ImageSideContent, after: ImageSideContent) {
        let result = await Task.detached(priority: .userInitiated) {
            DecodedPair(before: decode(before), after: decode(after))
        }.value
        return (result.before, result.after)
    }

    /// 向きの情報（EXIF）を反映した画素で返す。nil（その側にファイルが無い）は `.absent`。
    static func decode(_ data: Data?) -> ImageSideContent {
        guard let data else { return .absent }
        if data.isEmpty { return .failure(tr("ファイルが空のため、画像として読み込めません。")) }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return .failure(tr("画像として読み込めません。形式がこの Mac で未対応か、データが壊れています。"))
        }
        guard CGImageSourceGetCount(source) > 0 else {
            return .failure(tr("画像のデータが含まれていません。"))
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int,
              let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int,
              pixelWidth > 0, pixelHeight > 0 else {
            return .failure(tr("画像の大きさを読み取れません。データが壊れている可能性があります。"))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(pixelWidth, pixelHeight),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return .failure(tr("画像を展開できません。データが途中で切れているか、壊れている可能性があります。"))
        }
        return .image(DecodedImage(
            cgImage: cgImage, width: cgImage.width, height: cgImage.height, byteCount: data.count
        ))
    }
}
