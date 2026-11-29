import SwiftUI
import TerrapinIPC

/// 六角形（甲羅）のバッジ。Finder に出すものと同じ見た目を画面内でも使う。
struct BadgeIcon: View {
    let state: BadgeState
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            Hexagon()
                .fill(Theme.badgeColor(state))
            Hexagon()
                .stroke(Color.white, lineWidth: size * 0.09)
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .heavy))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(state.label)
    }

    private var symbol: String {
        switch state {
        case .conflict: return "exclamationmark"
        case .modified: return "pencil"
        case .added: return "plus"
        case .untracked: return "questionmark"
        case .clean: return "checkmark"
        case .ignored, .none: return "minus"
        }
    }
}

/// 頂点が上下にある六角形。
struct Hexagon: Shape {
    func path(in rect: CGRect) -> Path {
        let inset = rect.insetBy(dx: rect.width * 0.06, dy: rect.height * 0.06)
        let quarter = inset.height / 4
        var path = Path()
        path.move(to: CGPoint(x: inset.midX, y: inset.minY))
        path.addLine(to: CGPoint(x: inset.maxX, y: inset.minY + quarter))
        path.addLine(to: CGPoint(x: inset.maxX, y: inset.maxY - quarter))
        path.addLine(to: CGPoint(x: inset.midX, y: inset.maxY))
        path.addLine(to: CGPoint(x: inset.minX, y: inset.maxY - quarter))
        path.addLine(to: CGPoint(x: inset.minX, y: inset.minY + quarter))
        path.closeSubpath()
        return path
    }
}
