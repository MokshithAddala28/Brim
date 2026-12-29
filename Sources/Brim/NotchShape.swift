import SwiftUI

/// A notch silhouette: flat top that flares out into the menu bar with concave
/// top corners, and rounded bottom corners.
struct NotchShape: Shape {
    /// Above zero the top flares out into the screen edge; below zero the top corners are round, for a floating pill.
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        if topRadius < 0 { return floating(rect) }
        let tr = min(topRadius, rect.width / 4)
        let br = min(bottomRadius, rect.height / 2, (rect.width - 2 * tr) / 2)
        // 0.552: cubic control distance that traces a quarter circle.
        let k: CGFloat = 0.552
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addCurve(to: CGPoint(x: rect.minX + tr, y: rect.minY + tr),
                   control1: CGPoint(x: rect.minX + tr * k, y: rect.minY),
                   control2: CGPoint(x: rect.minX + tr, y: rect.minY + tr * (1 - k)))
        p.addLine(to: CGPoint(x: rect.minX + tr, y: rect.maxY - br))
        p.addCurve(to: CGPoint(x: rect.minX + tr + br, y: rect.maxY),
                   control1: CGPoint(x: rect.minX + tr, y: rect.maxY - br * (1 - k)),
                   control2: CGPoint(x: rect.minX + tr + br * (1 - k), y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - tr - br, y: rect.maxY))
        p.addCurve(to: CGPoint(x: rect.maxX - tr, y: rect.maxY - br),
                   control1: CGPoint(x: rect.maxX - tr - br * (1 - k), y: rect.maxY),
                   control2: CGPoint(x: rect.maxX - tr, y: rect.maxY - br * (1 - k)))
        p.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY + tr))
        p.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                   control1: CGPoint(x: rect.maxX - tr, y: rect.minY + tr * (1 - k)),
                   control2: CGPoint(x: rect.maxX - tr * k, y: rect.minY))
        p.closeSubpath()
        return p
    }

    private func floating(_ r: CGRect) -> Path {
        let most = min(r.width, r.height) / 2
        let t = min(-topRadius, most), b = min(bottomRadius, most)
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.midY), radius: t)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.midX, y: r.maxY), radius: b)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.midY), radius: b)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.midX, y: r.minY), radius: t)
        p.closeSubpath()
        return p
    }
}
