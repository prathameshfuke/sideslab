import SwiftUI

enum Side: String, CaseIterable {
    case left, top, right, bottom

    var isVertical: Bool { self == .left || self == .right }

    var alignment: Alignment {
        switch self {
        case .left: return .leading
        case .right: return .trailing
        case .top: return .top
        case .bottom: return .bottom
        }
    }
}

/// A notch that grows out of one edge of its rect, with corners that flow into the edge.
struct NotchShape: Shape {
    var side: Side
    var progress: CGFloat
    var length: CGFloat
    var depth: CGFloat

    static let ear: CGFloat = 16

    func path(in rect: CGRect) -> Path {
        let p = max(0, progress)
        guard p > 0.001 else { return Path() }
        let d = depth * p
        let l = length * (0.35 + 0.65 * min(1, p)) / 2
        let e = min(Self.ear, d / 2)
        let r = min(26, d / 2, l)

        // u runs along the edge from its middle, w runs inward from the edge.
        func at(_ u: CGFloat, _ w: CGFloat) -> CGPoint {
            switch side {
            case .left: return CGPoint(x: rect.minX + w, y: rect.midY + u)
            case .right: return CGPoint(x: rect.maxX - w, y: rect.midY + u)
            case .top: return CGPoint(x: rect.midX + u, y: rect.minY + w)
            case .bottom: return CGPoint(x: rect.midX + u, y: rect.maxY - w)
            }
        }

        var path = Path()
        path.move(to: at(-l - e, 0))
        path.addQuadCurve(to: at(-l, e), control: at(-l, 0))
        path.addLine(to: at(-l, d - r))
        path.addQuadCurve(to: at(-l + r, d), control: at(-l, d))
        path.addLine(to: at(l - r, d))
        path.addQuadCurve(to: at(l, d - r), control: at(l, d))
        path.addLine(to: at(l, e))
        path.addQuadCurve(to: at(l + e, 0), control: at(l, 0))
        path.closeSubpath()
        return path
    }
}
