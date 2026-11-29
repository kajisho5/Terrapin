import Foundation

/// リビジョングラフの拡大縮小の段階。図の間隔（行の高さと列の幅）と文字の大きさに同じ倍率を掛ける。
public struct RevisionGraphZoom: Equatable, Hashable, Sendable {
    /// 選べる倍率（小さい順）。真ん中の 1.0 が既定。
    public static let scales: [Double] = [0.75, 0.9, 1.0, 1.25, 1.5]
    public static let standard = RevisionGraphZoom(level: 2)

    /// `scales` の位置。
    public let level: Int

    /// - Parameter level: `scales` の位置。範囲の外は端の段階にそろえる。
    public init(level: Int) {
        self.level = min(max(level, 0), Self.scales.count - 1)
    }

    public var scale: Double { Self.scales[level] }

    public var canZoomIn: Bool { level < Self.scales.count - 1 }
    public var canZoomOut: Bool { level > 0 }

    /// 1 段大きく。いちばん大きければそのまま。
    public func zoomedIn() -> RevisionGraphZoom { RevisionGraphZoom(level: level + 1) }
    /// 1 段小さく。いちばん小さければそのまま。
    public func zoomedOut() -> RevisionGraphZoom { RevisionGraphZoom(level: level - 1) }

    /// 画面に出す倍率（「100%」）。
    public var percentText: String {
        "\(Int((scale * 100).rounded()))%"
    }
}
