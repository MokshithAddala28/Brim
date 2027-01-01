import SwiftUI

// What moves all the time, as Core Animation layers: macOS's graphics side moves them by itself, smoothly,
// while Brim sleeps. SwiftUI would have Brim draw every single frame.

extension NSColor {
    /// A SwiftUI colour as it looks in the notch, which is always dark, whatever the Mac is set to.
    static func ink(_ c: Color) -> NSColor {
        let live = NSColor(c)
        var out = live
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance { out = live.usingColorSpace(.sRGB) ?? live }
        return out
    }
}

/// A view made of layers, sharp on every screen.
class LayerView: NSView {
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.masksToBounds = false }
    required init?(coder: NSCoder) { fatalError("not from a nib") }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    var sharpness: CGFloat { window?.backingScaleFactor ?? 2 }
    /// Lay everything out again: the size or the screen changed.
    func rebuild() {}
    private var built: (CGSize, CGFloat) = (.zero, 0)
    override func layout() {
        super.layout()
        if built != (bounds.size, sharpness) { built = (bounds.size, sharpness); still { rebuild() } }
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsLayout = true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); needsLayout = true }
    /// Changes without macOS's own little fades.
    func still(_ change: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit()
    }
    /// The same spring as SwiftUI's with this response and damping.
    static func spring(_ key: String, _ response: Double, _ damping: Double) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: key)
        a.mass = 1; a.stiffness = pow(2 * .pi / response, 2); a.damping = 4 * .pi * damping / response
        a.duration = a.settlingDuration
        a.fillMode = .backwards // or the end shows for a frame before it starts
        return a
    }
}

// MARK: - Ring

/// A ring that fills clockwise from the top. It sweeps up from nothing when it appears.
struct Ring: View {
    /// 0...1, or nil for an empty track.
    var value: Double?
    var color: Color
    var lineWidth: CGFloat
    /// A steady glide, for clocks; a spring otherwise.
    var steady = false

    var body: some View {
        // The line is centred on the circle's edge, so half of it is outside.
        RingLayers(value: value, color: .ink(color), lineWidth: lineWidth, steady: steady).padding(-lineWidth / 2)
    }

    private struct RingLayers: NSViewRepresentable {
        var value: Double?
        var color: NSColor
        var lineWidth: CGFloat
        var steady: Bool
        func makeNSView(context: Context) -> RingView { RingView() }
        func updateNSView(_ v: RingView, context: Context) { v.show(value, color, lineWidth, steady: steady) }
    }
}

final class RingView: LayerView {
    private let track = CAShapeLayer(), arc = CAShapeLayer()
    private var value: Double?
    private var swept = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        for l in [track, arc] { l.fillColor = nil; layer?.addSublayer(l) }
        arc.lineCap = .round
        arc.strokeEnd = 0.001
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func rebuild() {
        for l in [track, arc] {
            l.frame = bounds; l.contentsScale = sharpness
            let p = CGMutablePath()
            p.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: max(0, (min(bounds.width, bounds.height) - l.lineWidth) / 2),
                     startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: false)
            l.path = p
        }
        if !swept, window != nil, bounds.width > 0 { swept = true; go(from: 0.001, steady: false) }
    }

    func show(_ v: Double?, _ color: NSColor, _ width: CGFloat, steady: Bool) {
        still {
            track.strokeColor = color.withAlphaComponent(color.alphaComponent * 0.2).cgColor
            arc.strokeColor = color.cgColor
            arc.opacity = v == nil ? 0 : 1
            if arc.lineWidth != width { track.lineWidth = width; arc.lineWidth = width; needsLayout = true }
        }
        guard v != value else { return }
        value = v
        if swept { go(from: arc.presentation()?.strokeEnd ?? arc.strokeEnd, steady: steady) }
    }

    private func go(from: CGFloat, steady: Bool) {
        let to = CGFloat(max(0.001, min(1, value ?? 0)))
        still { arc.strokeEnd = to }
        arc.removeAllAnimations()
        guard abs(to - from) > 0.0005, !Motion.calm || steady else { return }
        let a: CABasicAnimation = steady ? CABasicAnimation(keyPath: "strokeEnd") : Self.spring("strokeEnd", 0.5, 0.78)
        if steady { a.duration = 0.5; a.timingFunction = CAMediaTimingFunction(name: .linear); a.fillMode = .backwards }
        a.fromValue = from; a.toValue = to
        arc.add(a, forKey: "go")
    }
}

// MARK: - Rolling digits

/// Text whose digits roll over when they change.
struct RollingText: View {
    var text: String
    var size: CGFloat
    var color: Color = .white
    var smallest: CGFloat = 1

    var body: some View {
        let font = Self.font(size), up = ceil(CTFontGetAscent(font)), down = ceil(CTFontGetDescent(font))
        // The real text keeps its place in the layout and for VoiceOver; the layers over it are what you see.
        Text(text)
            .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundColor(.clear).lineLimit(1).minimumScaleFactor(smallest)
            .overlay(alignment: Alignment(horizontal: .center, vertical: .firstTextBaseline)) {
                Digits(text: text, font: font, color: .ink(color), up: up)
                    .frame(height: up + down)
                    .alignmentGuide(.firstTextBaseline) { _ in up }
                    .accessibilityHidden(true)
            }
    }

    private static var fonts: [CGFloat: CTFont] = [:]
    private static func font(_ size: CGFloat) -> CTFont {
        if let f = fonts[size] { return f }
        let d = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold).fontDescriptor
        let f = NSFont(descriptor: d.withDesign(.rounded) ?? d, size: size) ?? NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        fonts[size] = f
        return f
    }

    private struct Digits: NSViewRepresentable {
        var text: String
        var font: CTFont
        var color: NSColor
        var up: CGFloat
        func makeNSView(context: Context) -> DigitsView { DigitsView() }
        func updateNSView(_ v: DigitsView, context: Context) { v.show(text, font, color, up) }
    }
}

final class DigitsView: LayerView {
    private struct Slot { let layer: CALayer; let glyph: CGGlyph }
    /// By place from the right, so 10:00 to 9:59 keeps its colon.
    private var slots: [Int: Slot] = [:]
    private var shown: (text: String, font: CTFont, color: NSColor, up: CGFloat)?

    /// For the self-test: what's on screen, and how many layers it takes.
    var state: (text: String, layers: Int) { (shown?.text ?? "", layer?.sublayers?.count ?? 0) }

    func show(_ text: String, _ font: CTFont, _ color: NSColor, _ up: CGFloat) {
        if let s = shown, s.text == text, s.font === font, s.color == color, s.up == up { return }
        let fresh = shown.map { $0.font !== font || $0.color != color } ?? true
        shown = (text, font, color, up)
        if bounds.width > 0 { set(rolling: !fresh) }
    }

    override func rebuild() {
        // A wider or narrower text comes with a new size: only a new screen needs everything drawn again.
        if let l = slots.values.first?.layer, l.contentsScale == sharpness { place(moving: false) } else { set(rolling: false) }
    }

    private func set(rolling: Bool) {
        guard let s = shown else { return }
        let line = glyphs(s.text, s.font), roll = rolling && !Motion.calm && window != nil
        if !rolling { still { slots.values.forEach { $0.layer.removeFromSuperlayer() } }; slots = [:] }
        let h = CTFontGetSize(s.font)
        for (place, old) in slots where line.first(where: { $0.place == place })?.glyph != old.glyph {
            slots[place] = nil
            guard roll else { still { old.layer.removeFromSuperlayer() }; continue }
            leave(old.layer, by: h * 0.45)
        }
        for g in line where slots[g.place] == nil {
            let l = draw(g.glyph, g.font, s.color, up: s.up)
            still { layer?.addSublayer(l) }
            slots[g.place] = Slot(layer: l, glyph: g.glyph)
            if roll { arrive(l, from: -h * 0.45) }
        }
        place(moving: roll)
    }

    /// Puts every glyph where the line wants it, shrunk if there's less room.
    private func place(moving: Bool) {
        guard let s = shown else { return }
        let line = glyphs(s.text, s.font), wide = line.last.map { $0.x + $0.wide } ?? 0
        let k = wide > bounds.width + 1 ? bounds.width / wide : 1, left = (bounds.width - wide * k) / 2
        still {
            for g in line {
                guard let l = slots[g.place]?.layer else { continue }
                let to = CGPoint(x: ((left + g.x * k) * sharpness).rounded() / sharpness, y: s.up)
                if moving, l.position != to, l.position != .zero, abs(l.position.x - to.x) > 0.5 {
                    let a = Self.spring("position", 0.34, 0.86)
                    a.fromValue = l.presentation()?.position ?? l.position; a.toValue = to
                    l.add(a, forKey: "place")
                }
                l.position = to
                l.transform = CATransform3DMakeScale(k, k, 1)
            }
        }
    }

    private func arrive(_ l: CALayer, from: CGFloat) {
        let y = Self.spring("transform.translation.y", 0.34, 0.86), o = CABasicAnimation(keyPath: "opacity")
        y.fromValue = from; y.toValue = 0
        o.fromValue = 0; o.toValue = 1; o.duration = 0.2; o.fillMode = .backwards
        let z = Self.spring("transform.scale", 0.34, 0.86)
        z.fromValue = 0.6; z.toValue = l.value(forKeyPath: "transform.scale")
        l.add(y, forKey: "roll"); l.add(o, forKey: "fade"); l.add(z, forKey: "grow")
    }

    private func leave(_ l: CALayer, by: CGFloat) {
        CATransaction.begin()
        CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        CATransaction.setDisableActions(true)
        let y = Self.spring("transform.translation.y", 0.34, 0.86), o = CABasicAnimation(keyPath: "opacity")
        y.fromValue = 0; y.toValue = by; y.duration = 0.2
        o.fromValue = 1; o.toValue = 0; o.duration = 0.16; o.fillMode = .backwards
        l.opacity = 0
        l.add(y, forKey: "roll"); l.add(o, forKey: "fade")
        CATransaction.commit()
    }

    private struct Glyph { var place: Int; var glyph: CGGlyph; var font: CTFont; var x: CGFloat; var wide: CGFloat }

    /// The glyphs as macOS sets them (the colon between digits sits higher than elsewhere, for one).
    private func glyphs(_ text: String, _ font: CTFont) -> [Glyph] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        var all: [Glyph] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let n = CTRunGetGlyphCount(run), r = CFRange(location: 0, length: n)
            var g = [CGGlyph](repeating: 0, count: n), p = [CGPoint](repeating: .zero, count: n), w = [CGSize](repeating: .zero, count: n)
            CTRunGetGlyphs(run, r, &g); CTRunGetPositions(run, r, &p); CTRunGetAdvances(run, r, &w)
            let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName].map { $0 as! CTFont } ?? font
            for i in 0..<n { all.append(Glyph(place: 0, glyph: g[i], font: used, x: p[i].x, wide: w[i].width)) }
        }
        for i in all.indices { all[i].place = all.count - 1 - i }
        return all
    }

    /// One glyph on a layer whose position is the glyph's own origin.
    private func draw(_ glyph: CGGlyph, _ font: CTFont, _ color: NSColor, up: CGFloat) -> CALayer {
        let k = sharpness, size = CTFontGetSize(font), pad: CGFloat = 2
        var g = glyph, at = CGPoint(x: pad, y: size * 0.5), adv = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &g, &adv, 1)
        let box = CGSize(width: ceil(adv.width) + 2 * pad, height: ceil(size * 1.6))
        let l = CALayer()
        l.contentsScale = k
        l.bounds = CGRect(origin: .zero, size: box)
        l.anchorPoint = CGPoint(x: pad / box.width, y: 1 - at.y / box.height)
        if let c = CGContext(data: nil, width: Int(box.width * k), height: Int(box.height * k), bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            c.scaleBy(x: k, y: k)
            c.setFillColor(color.usingColorSpace(.sRGB)?.cgColor ?? color.cgColor)
            CTFontDrawGlyphs(font, &g, &at, 1, c)
            l.contents = c.makeImage()
        }
        return l
    }
}
