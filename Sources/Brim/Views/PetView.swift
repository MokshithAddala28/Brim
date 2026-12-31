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
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
            PetCanvas(mood: mood, t: ctx.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: height * PetCanvas.aspect, height: height)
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

/// One frame of Brick: line art on black, drawn in a 60 x 34 box (the right
/// end is room for notes and the bolt between Brick and the camera).
struct PetCanvas: View {
    var mood: PetMood
    var t: Double

    static let box = CGSize(width: 60, height: 34)
    static var aspect: CGFloat { box.width / box.height }

    var body: some View {
        Canvas { g, size in
            let s = size.height / Self.box.height
            g.scaleBy(x: s, y: s)
            draw(&g)
        }
    }

    private enum Eyes { case happy, wide }

    private func draw(_ g: inout GraphicsContext) {
        let white = GraphicsContext.Shading.color(.white)
        let line = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
        let tau = Double.pi * 2

        // How each mood moves.
        var headDy = sin(t * tau / 3.2) * 0.35, tail = 0.0
        var legs = 0.0, jitter = 0.0, hop = 0.0
        var eyes = Eyes.happy
        switch mood {
        case .music:
            let b = sin(t * tau * 2)              // 120 bpm
            headDy = abs(b) * 1.4
            tail = b * 0.45
        case .charging:
            tail = sin(t * tau * 1.2) * 0.35
        case .busy:
            legs = sin(t * tau * 5)
            jitter = sin(t * tau * 9) * 0.35
            tail = 0.55 + sin(t * tau * 5) * 0.15
            eyes = .wide
        case .proud:
            hop = abs(sin(t * tau * 1.1)) * 2.6
            tail = sin(t * tau * 2.2) * 0.5
            headDy = 0
        }

        var p = g
        p.translateBy(x: jitter, y: -hop)

        // Tail: curls up behind, with a brush tip.
        var tg = p
        tg.translateBy(x: 10, y: 19)
        tg.rotate(by: .radians(-tail))
        var tailPath = Path()
        tailPath.move(to: .zero)
        tailPath.addQuadCurve(to: CGPoint(x: -7, y: -8), control: CGPoint(x: -7, y: 0))
        for dx in [-2.0, 0, 2.0] {
            tailPath.move(to: CGPoint(x: -7, y: -8))
            tailPath.addLine(to: CGPoint(x: -7 + dx, y: -11))
        }
        tg.stroke(tailPath, with: white, style: line)

        // Legs: back pair and front pair, each with a little foot. They run when busy.
        let tuck = 0.0
        var legPath = Path()
        for (i, x) in [13.0, 17, 23, 27].enumerated() {
            let swing = legs * (i % 2 == 0 ? 1.6 : -1.6)
            legPath.move(to: CGPoint(x: x, y: 26))
            legPath.addLine(to: CGPoint(x: x + swing, y: 31 - tuck))
            legPath.addLine(to: CGPoint(x: x + swing + 1.6, y: 31 - tuck))
        }
        p.stroke(legPath, with: white, style: line)

        // Body with the X stripes from your drawing.
        let body = CGRect(x: 10, y: 17, width: 20, height: 9)
        p.fill(Path(body), with: .color(.black))
        p.stroke(Path(body), with: white, style: line)
        var stripes = Path()
        for x0 in [12.0, 19.0] {
            stripes.move(to: CGPoint(x: x0, y: 17)); stripes.addLine(to: CGPoint(x: x0 + 6, y: 26))
            stripes.move(to: CGPoint(x: x0 + 6, y: 17)); stripes.addLine(to: CGPoint(x: x0, y: 26))
        }
        p.stroke(stripes, with: white, style: StrokeStyle(lineWidth: 1.1, lineCap: .round))

        // Head, ears and face move together.
        var h = p
        h.translateBy(x: 0, y: headDy)
        for cx in [31.5, 42.5] {
            var e = h
            e.translateBy(x: cx, y: 6)
            var ear = Path()
            ear.addArc(center: .zero, radius: 3.2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            e.stroke(ear, with: white, style: line)
            var inner = Path()
            inner.addArc(center: CGPoint(x: 0, y: 0.4), radius: 1.4, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            e.stroke(inner, with: white, style: StrokeStyle(lineWidth: 1, lineCap: .round))
        }
        let head = Path(roundedRect: CGRect(x: 27, y: 6, width: 20, height: 15), cornerRadius: 1.2)
        h.fill(head, with: .color(.black))
        h.stroke(head, with: white, style: line)

        // Eyes.
        var face = Path()
        for x in [31.0, 39.0] {
            let x0 = x, x1 = x0 + 4, mid = x0 + 2, y = 12.5
            switch eyes {
            case .happy:
                face.move(to: CGPoint(x: x0, y: y + 1)); face.addLine(to: CGPoint(x: mid, y: y - 1)); face.addLine(to: CGPoint(x: x1, y: y + 1))
            case .wide:
                face.addEllipse(in: CGRect(x: mid - 1.4, y: y - 1.4, width: 2.8, height: 2.8))
            }
        }
        // Mouth.
        switch mood {
        case .proud:
            face.move(to: CGPoint(x: 35, y: 16)); face.addQuadCurve(to: CGPoint(x: 39, y: 16), control: CGPoint(x: 37, y: 19))
        case .busy:
            face.move(to: CGPoint(x: 35, y: 16.8))
            face.addCurve(to: CGPoint(x: 39.4, y: 16.8), control1: CGPoint(x: 36.4, y: 15.4), control2: CGPoint(x: 38, y: 18.2))
        default:
            face.move(to: CGPoint(x: 35.5, y: 16.6)); face.addLine(to: CGPoint(x: 38.5, y: 16.6))
        }
        h.stroke(face, with: white, style: line)

        // Extras floating between Brick and the camera.
        switch mood {
        case .music:
            for k in 0..<2 {
                let f = (t / 1.8 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
                note(&g, at: CGPoint(x: 51 + f * 4 + Double(k) * 2, y: 15 - f * 12), alpha: 1 - f)
            }
        case .charging:
            var b = g
            b.opacity = 0.6 + 0.4 * sin(t * tau)
            b.draw(Text(Image(systemName: "bolt.fill")).font(.system(size: 8)).foregroundColor(.yellow), at: CGPoint(x: 54, y: 11))
        case .busy:
            let f = (t / 0.9).truncatingRemainder(dividingBy: 1)
            var d = g
            d.opacity = 1 - f * 0.6
            var drop = Path()
            let c = CGPoint(x: 26, y: 8 + headDy + f * 8)
            drop.move(to: CGPoint(x: c.x, y: c.y - 2.2))
            drop.addQuadCurve(to: CGPoint(x: c.x, y: c.y + 1), control: CGPoint(x: c.x - 2.2, y: c.y + 1))
            drop.addQuadCurve(to: CGPoint(x: c.x, y: c.y - 2.2), control: CGPoint(x: c.x + 2.2, y: c.y + 1))
            d.fill(drop, with: .color(Color(red: 0.45, green: 0.8, blue: 1)))
        case .proud: // confetti
            let colors: [Color] = [.yellow, .pink, .mint, .orange, .cyan]
            for (k, color) in colors.enumerated() {
                let f = (t / 1.5 + Double(k) * 0.37).truncatingRemainder(dividingBy: 1)
                var c = g
                c.opacity = 1 - f * 0.7
                c.translateBy(x: 50.5 + Double(k * 7 % 9) + sin((f + Double(k)) * tau) * 0.8, y: 3 + f * 27)
                c.rotate(by: .radians(f * 5 + Double(k)))
                c.fill(Path(CGRect(x: -1.3, y: -0.8, width: 2.6, height: 1.6)), with: .color(color))
            }
        }
    }

    private func note(_ g: inout GraphicsContext, at c: CGPoint, alpha: Double) {
        var n = g
        n.opacity = alpha
        var p = Path()
        p.addEllipse(in: CGRect(x: c.x - 1.3, y: c.y - 1, width: 2.6, height: 2))
        n.fill(p, with: .color(.white))
        var stem = Path()
        stem.move(to: CGPoint(x: c.x + 1.2, y: c.y))
        stem.addLine(to: CGPoint(x: c.x + 1.2, y: c.y - 5))
        stem.addLine(to: CGPoint(x: c.x + 3, y: c.y - 3.6))
        n.stroke(stem, with: .color(.white), style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round))
    }
}
