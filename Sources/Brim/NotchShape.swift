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
        // A bounce can pass below zero, and CGRect's own height would call that positive.
        guard rect.size.width > 0, rect.size.height > 0 else { return Path() }
        if topRadius < 0 { return floating(rect) }
        let w = rect.width, h = rect.height
        let tr = min(topRadius, w / 4, h / 2)
        let br = min(bottomRadius, h / 2, (w - 2 * tr) / 2)
        // The flare gets what height the bottom corner leaves, and the other way round.
        let t = Corner(tr, room: h - br), b = Corner(br, room: min(h - t.length, (w - 2 * tr) / 2))
        let left = rect.minX + tr, right = rect.maxX - tr
        var p = Path()
        // The flare keeps to its own width along the screen's edge, and eases into the side.
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addCurve(to: CGPoint(x: left, y: rect.minY + t.length),
                   control1: CGPoint(x: rect.minX + tr * 0.6, y: rect.minY), control2: CGPoint(x: left, y: rect.minY + t.control))
        p.addLine(to: CGPoint(x: left, y: rect.maxY - b.length))
        p.addCurve(to: CGPoint(x: left + b.length, y: rect.maxY),
                   control1: CGPoint(x: left, y: rect.maxY - b.control), control2: CGPoint(x: left + b.control, y: rect.maxY))
        p.addLine(to: CGPoint(x: right - b.length, y: rect.maxY))
        p.addCurve(to: CGPoint(x: right, y: rect.maxY - b.length),
                   control1: CGPoint(x: right - b.control, y: rect.maxY), control2: CGPoint(x: right, y: rect.maxY - b.control))
        p.addLine(to: CGPoint(x: right, y: rect.minY + t.length))
        p.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                   control1: CGPoint(x: right, y: rect.minY + t.control), control2: CGPoint(x: rect.maxX - tr * 0.6, y: rect.minY))
        p.closeSubpath()
        return p
    }

    /// A corner that eases into its curve like the ones on macOS's own windows, instead of starting it at once.
    /// Where there's no room for that (a short pill) it's a plain quarter circle, with everything in between.
    private struct Corner {
        /// How far from the corner the curve begins, and where its handle sits.
        let length: CGFloat, control: CGFloat
        init(_ radius: CGFloat, room: CGFloat) {
            let ease = radius > 0 ? min(1.4, max(1, room / radius)) : 1
            length = radius * ease
            // Chosen so the curve passes through the middle of the quarter circle with this radius.
            control = length * (1 - (4 - 2.3431 / ease) / 3)
        }
    }

    private func floating(_ r: CGRect) -> Path {
        let w = max(0, r.width), h = max(0, r.height), most = min(w, h) / 2
        let top = min(-topRadius, most), bottom = min(bottomRadius, most)
        let t = Corner(top, room: min(h - bottom, w / 2)), b = Corner(bottom, room: min(h - t.length, w / 2))
        var p = Path()
        p.move(to: CGPoint(x: r.minX + t.length, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - t.length, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + t.length),
                   control1: CGPoint(x: r.maxX - t.control, y: r.minY), control2: CGPoint(x: r.maxX, y: r.minY + t.control))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - b.length))
        p.addCurve(to: CGPoint(x: r.maxX - b.length, y: r.maxY),
                   control1: CGPoint(x: r.maxX, y: r.maxY - b.control), control2: CGPoint(x: r.maxX - b.control, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + b.length, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.minX, y: r.maxY - b.length),
                   control1: CGPoint(x: r.minX + b.control, y: r.maxY), control2: CGPoint(x: r.minX, y: r.maxY - b.control))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + t.length))
        p.addCurve(to: CGPoint(x: r.minX + t.length, y: r.minY),
                   control1: CGPoint(x: r.minX, y: r.minY + t.control), control2: CGPoint(x: r.minX + t.control, y: r.minY))
        p.closeSubpath()
        return p
    }
}
