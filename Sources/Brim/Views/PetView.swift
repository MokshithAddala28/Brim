import SwiftUI

/// What Brick, the notch pet, is up to.
enum PetMood: String, CaseIterable {
    case music, charging, busy, proud
}

extension NotchViewModel {
    /// Brick only comes out for music, the charger and a finished focus session; nil hides him.
    func petMood() -> PetMood? {
        guard settings.showPet else { return nil }
        if let m = petTestMood { return m }
        switch activity {
        case .charging: return .charging
        case .music: return system.cpu > 0.8 ? .busy : .music
        // A finished focus session deserves a little party.
        case .timerDone where pomodoro.justFinished == .focus: return .proud
        default: return nil
        }
    }
}

/// Brick in the closed notch's left wing, facing the camera.
struct NotchPet: View {
    @ObservedObject var vm: NotchViewModel
    /// The CPU reading isn't passed on by the view model, so watch it here.
    @ObservedObject var system: SystemMonitor
    var height: CGFloat

    var body: some View {
        let mood = vm.petMood() ?? .music
        Pet(mood: mood)
            .frame(width: height * Pet.aspect, height: height)
            .accessibilityElement()
            .accessibilityLabel("Brick, your notch pet, is \(mood.description)")
    }
}

extension PetMood {
    var description: String {
        switch self {
        case .music: return "dancing to your music"
        case .charging: return "enjoying the charger"
        case .busy: return "running to keep up"
        case .proud: return "celebrating your finished focus session"
        }
    }
}

/// Brick: line art on black, in a 60 x 34 box (the right end is room for notes and the bolt between Brick
/// and the camera). Made of layers that macOS keeps moving, so a dancing Brick costs Brim nothing.
struct Pet: NSViewRepresentable {
    var mood: PetMood

    static let box = CGSize(width: 60, height: 34)
    static var aspect: CGFloat { box.width / box.height }

    func makeNSView(context: Context) -> PetView { PetView() }
    func updateNSView(_ v: PetView, context: Context) { if v.mood != mood { v.mood = mood } }
}

final class PetView: LayerView {
    var mood: PetMood? { didSet { if bounds.height > 0 { still { rebuild() } } } }
    /// How one part moves: over and over, or as a pose at one moment.
    private var loops: [(layer: CALayer, key: String, every: Double, value: (Double) -> Any)] = []
    private var s: CGFloat = 1
    private static let tau = Double.pi * 2

    override func rebuild() {
        guard let mood, bounds.height > 0 else { return }
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        loops = []
        s = bounds.height / Pet.box.height
        if let root = layer { draw(mood, in: root) }
        pose(at: CACurrentMediaTime())
        for l in loops {
            // Enough steps for a smooth curve, joined by straight lines.
            let steps = max(12, Int(l.every * 40))
            let a = CAKeyframeAnimation(keyPath: l.key)
            a.values = (0...steps).map { l.value(l.every * Double($0) / Double(steps) * ($0 == steps ? 0.999999 : 1)) }
            a.duration = l.every
            a.repeatCount = .infinity
            a.calculationMode = .linear
            a.beginTime = 0.0001 // the same clock for every part, so they stay in step
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
            a.isRemovedOnCompletion = false
            l.layer.add(a, forKey: l.key)
        }
    }

    /// Where every part is at one moment.
    func pose(at t: Double) {
        still { for l in loops { l.layer.setValue(l.value(t.truncatingRemainder(dividingBy: l.every)), forKeyPath: l.key) } }
    }

    private func draw(_ mood: PetMood, in root: CALayer) {
        let tau = Self.tau
        let pet = group(in: root)

        // How each mood moves.
        let nod: (Double) -> Any = { [s] t in sin(t * tau / 3.2) * 0.35 * s }
        func wag(_ every: Double, _ f: @escaping (Double) -> Double) -> CALayer {
            let g = group(in: pet, at: CGPoint(x: 10, y: 19))
            loops.append((g, "transform.rotation.z", every, { -f($0) }))
            return g
        }
        let tail: CALayer
        switch mood {
        case .music: tail = wag(0.5) { sin($0 * tau * 2) * 0.45 } // 120 bpm
        case .charging: tail = wag(1 / 1.2) { sin($0 * tau * 1.2) * 0.35 }
        case .busy: tail = wag(0.2) { 0.55 + sin($0 * tau * 5) * 0.15 }
        case .proud: tail = wag(1 / 2.2) { sin($0 * tau * 2.2) * 0.5 }
        }
        if mood == .busy { loops.append((pet, "transform.translation.x", 1.0 / 9, { [s] in sin($0 * tau * 9) * 0.35 * s })) }
        if mood == .proud { loops.append((pet, "transform.translation.y", 1 / 2.2, { [s] in -abs(sin($0 * tau * 1.1)) * 2 * s })) }

        // Tail: curls up behind, with a brush tip.
        line(in: tail) { p in
            p.move(to: .zero)
            p.addQuadCurve(to: CGPoint(x: -7, y: -8), control: CGPoint(x: -7, y: 0))
            for dx in [-2.0, 0, 2.0] {
                p.move(to: CGPoint(x: -7, y: -8))
                p.addLine(to: CGPoint(x: -7 + dx, y: -11))
            }
        }

        // Legs: back pair and front pair, each with a little foot. They run when busy.
        func legs(_ run: Double) -> (inout Path) -> Void {
            { p in
                for (i, x) in [13.0, 17, 23, 27].enumerated() {
                    let swing = run * (i % 2 == 0 ? 1.6 : -1.6)
                    p.move(to: CGPoint(x: x, y: 26))
                    p.addLine(to: CGPoint(x: x + swing, y: 31))
                    p.addLine(to: CGPoint(x: x + swing + 1.6, y: 31))
                }
            }
        }
        let standing = line(in: pet, legs(0))
        if mood == .busy { loops.append((standing, "path", 0.2, { [weak self] in self?.path(legs(sin($0 * tau * 5))) as Any })) }

        // Body with the X stripes from your drawing.
        line(in: pet, fill: .black) { $0.addRect(CGRect(x: 10, y: 17, width: 20, height: 9)) }
        line(in: pet, width: 1.1, join: .miter) { p in
            for x0 in [12.0, 19.0] {
                p.move(to: CGPoint(x: x0, y: 17)); p.addLine(to: CGPoint(x: x0 + 6, y: 26))
                p.move(to: CGPoint(x: x0 + 6, y: 17)); p.addLine(to: CGPoint(x: x0, y: 26))
            }
        }

        // Head, ears and face move together.
        let head = group(in: pet)
        switch mood {
        case .music: loops.append((head, "transform.translation.y", 0.25, { [s] in abs(sin($0 * tau * 2)) * 1.4 * s }))
        case .charging, .busy: loops.append((head, "transform.translation.y", 3.2, nod))
        case .proud: break
        }
        for cx in [31.5, 42.5] {
            line(in: head) { $0.addArc(center: CGPoint(x: cx, y: 6), radius: 3.2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false) }
            line(in: head, width: 1, join: .miter) { $0.addArc(center: CGPoint(x: cx, y: 6.4), radius: 1.4, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false) }
        }
        line(in: head, fill: .black) { $0.addPath(Path(roundedRect: CGRect(x: 27, y: 6, width: 20, height: 15), cornerRadius: 1.2)) }
        line(in: head) { p in
            for x in [31.0, 39.0] {
                if mood == .busy { p.addEllipse(in: CGRect(x: x + 0.6, y: 11.1, width: 2.8, height: 2.8)); continue }
                p.move(to: CGPoint(x: x, y: 13.5)); p.addLine(to: CGPoint(x: x + 2, y: 11.5)); p.addLine(to: CGPoint(x: x + 4, y: 13.5))
            }
            switch mood {
            case .proud:
                p.move(to: CGPoint(x: 35, y: 16)); p.addQuadCurve(to: CGPoint(x: 39, y: 16), control: CGPoint(x: 37, y: 19))
            case .busy:
                p.move(to: CGPoint(x: 35, y: 16.8))
                p.addCurve(to: CGPoint(x: 39.4, y: 16.8), control1: CGPoint(x: 36.4, y: 15.4), control2: CGPoint(x: 38, y: 18.2))
            default:
                p.move(to: CGPoint(x: 35.5, y: 16.6)); p.addLine(to: CGPoint(x: 38.5, y: 16.6))
            }
        }

        // Extras floating between Brick and the camera.
        switch mood {
        case .music:
            for k in 0..<2 {
                let n = group(in: root, at: CGPoint(x: 51 + Double(k) * 2, y: 15))
                line(in: n, width: 0, fill: .white) { $0.addEllipse(in: CGRect(x: -1.3, y: -1, width: 2.6, height: 2)) }
                line(in: n, width: 0.9) { p in
                    p.move(to: CGPoint(x: 1.2, y: 0)); p.addLine(to: CGPoint(x: 1.2, y: -5)); p.addLine(to: CGPoint(x: 3, y: -3.6))
                }
                float(n, 1.8, Double(k) * 0.5) { f in (CGPoint(x: f * 4, y: -f * 12), 1 - f) }
            }
        case .charging:
            let yellow = NSImage.SymbolConfiguration(pointSize: 8 * s, weight: .regular).applying(.init(paletteColors: [NSColor.ink(.yellow)]))
            guard let bolt = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?.withSymbolConfiguration(yellow) else { break }
            let b = CALayer()
            b.contentsScale = sharpness
            b.contents = bolt.layerContents(forContentsScale: sharpness)
            b.bounds.size = bolt.size
            b.position = CGPoint(x: 54 * s, y: 10.6 * s)
            root.addSublayer(b)
            loops.append((b, "opacity", 1, { 0.6 + 0.4 * sin($0 * tau) }))
        case .busy:
            let d = group(in: root)
            line(in: d, width: 0, fill: NSColor(srgbRed: 0.45, green: 0.8, blue: 1, alpha: 1)) { p in
                p.move(to: CGPoint(x: 26, y: 5.8))
                p.addQuadCurve(to: CGPoint(x: 26, y: 9), control: CGPoint(x: 23.8, y: 9))
                p.addQuadCurve(to: CGPoint(x: 26, y: 5.8), control: CGPoint(x: 28.2, y: 9))
            }
            float(d, 0.9, 0) { f in (CGPoint(x: 0, y: f * 8), 1 - f * 0.6) }
        case .proud: // confetti
            for (k, color) in [Color.yellow, .pink, .mint, .orange, .cyan].enumerated() {
                let c = group(in: root, at: CGPoint(x: 50.5 + Double(k * 7 % 9), y: 3))
                line(in: c, width: 0, fill: .ink(color)) { $0.addRect(CGRect(x: -1.7, y: -1.1, width: 3.4, height: 2.2)) }
                float(c, 1.5, Double(k) * 0.37) { f in (CGPoint(x: sin((f + Double(k)) * tau) * 0.8, y: f * 27), 1 - f * 0.7) }
                loops.append((c, "transform.rotation.z", 1.5, { t in (t / 1.5 + Double(k) * 0.37).truncatingRemainder(dividingBy: 1) * 5 + Double(k) }))
            }
        }
    }

    /// Drifts along a way and fades, again and again.
    private func float(_ l: CALayer, _ every: Double, _ ahead: Double, _ way: @escaping (Double) -> (CGPoint, Double)) {
        func f(_ t: Double) -> Double { (t / every + ahead).truncatingRemainder(dividingBy: 1) }
        loops.append((l, "transform.translation.x", every, { [s] in way(f($0)).0.x * s }))
        loops.append((l, "transform.translation.y", every, { [s] in way(f($0)).0.y * s }))
        loops.append((l, "opacity", every, { way(f($0)).1 }))
    }

    /// Parts that move together, turning around `at`.
    private func group(in parent: CALayer, at p: CGPoint = .zero) -> CALayer {
        let l = CALayer()
        l.position = CGPoint(x: p.x * s, y: p.y * s)
        parent.addSublayer(l)
        return l
    }

    private func path(_ make: (inout Path) -> Void) -> CGPath {
        var p = Path(); make(&p)
        return p.applying(CGAffineTransform(scaleX: s, y: s)).cgPath
    }

    @discardableResult
    private func line(in parent: CALayer, width: CGFloat = 1.5, join: CAShapeLayerLineJoin = .round, fill: NSColor? = nil, _ make: (inout Path) -> Void) -> CAShapeLayer {
        let l = CAShapeLayer()
        l.contentsScale = sharpness
        l.path = path(make)
        l.lineWidth = width * s
        l.strokeColor = width > 0 ? .white : nil
        l.fillColor = fill?.cgColor
        l.lineCap = .round; l.lineJoin = join
        parent.addSublayer(l)
        return l
    }
}
