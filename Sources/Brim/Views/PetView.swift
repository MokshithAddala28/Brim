import SwiftUI

/// What Brick, the notch pet, is up to.
enum PetMood: String, CaseIterable {
    case idle, music, focus, cheer, charging, busy, sleepy
}

extension NotchViewModel {
    /// The most important thing going on wins: a finished timer beats everything.
    func petMood(at now: Date = Date()) -> PetMood {
        if let m = petTestMood { return m }
        if pomodoro.justFinished != nil { return .cheer }
        if pomodoro.isRunning && pomodoro.phase == .focus { return .focus }
        if battery.flash { return .charging }
        if system.cpu > 0.8 { return .busy }
        if nowPlaying.isPlaying { return .music }
        let lowBattery = (battery.percent ?? 100) <= 15 && !battery.isPluggedIn
        if lowBattery || Calendar.current.component(.hour, from: now) < 5 { return .sleepy }
        return .idle
    }
}

/// Brick in the closed notch's left wing, facing the camera.
struct NotchPet: View {
    @ObservedObject var vm: NotchViewModel
    /// The CPU reading isn't passed on by the view model, so watch it here.
    @ObservedObject var system: SystemMonitor
    var height: CGFloat

    var body: some View {
        let mood = vm.petMood()
        let accent = (vm.pomodoro.justFinished ?? .focus).color
        TimelineView(PetSchedule(mood: mood)) { ctx in
            PetCanvas(mood: mood, t: ctx.date.timeIntervalSinceReferenceDate, accent: accent)
        }
        .frame(width: height * PetCanvas.aspect, height: height)
        .accessibilityElement()
        .accessibilityLabel("Brick, your notch pet, is \(mood.description)")
    }
}

extension PetMood {
    var description: String {
        switch self {
        case .idle: return "hanging out"
        case .music: return "dancing to your music"
        case .focus: return "focusing with you"
        case .cheer: return "celebrating"
        case .charging: return "enjoying the charger"
        case .busy: return "running to keep up"
        case .sleepy: return "sleepy"
        }
    }
}

/// When Brick needs redrawing. He's on screen all day, so calm moods redraw slowly,
/// and when idle only during a blink, glance, ear twitch or tail swish: between
/// those nothing changes and nothing is drawn.
struct PetSchedule: TimelineSchedule {
    var mood: PetMood

    var fps: Double {
        switch mood {
        case .idle: return 20
        case .focus: return 4
        case .sleepy: return 8
        case .music, .cheer, .busy, .charging: return 20
        }
    }

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        let step = 1 / fps
        var t = (start.timeIntervalSinceReferenceDate / step).rounded(.up) * step
        var first = true
        return AnyIterator {
            if first { first = false; return Date(timeIntervalSinceReferenceDate: t) }
            repeat { t += step } while mood == .idle && !PetCanvas.idleMoving(t) && !PetCanvas.idleMoving(t - step)
            return Date(timeIntervalSinceReferenceDate: t)
        }
    }
}

/// One frame of Brick: line art on black, drawn in a 60 x 34 box (the right
/// end is room for notes, z's and sparkles between Brick and the camera).
struct PetCanvas: View {
    var mood: PetMood
    var t: Double
    var accent: Color = .orange

    static let box = CGSize(width: 60, height: 34)
    static var aspect: CGFloat { box.width / box.height }

    var body: some View {
        Canvas { g, size in
            let s = size.height / Self.box.height
            g.scaleBy(x: s, y: s)
            draw(&g)
        }
    }

    private enum Eyes { case dash, happy, closed, wide, focused }

    private static func frac(_ x: Double) -> Double { x - x.rounded(.down) }
    private static func blinking(_ t: Double) -> Bool { frac(t / 5.3) < 0.035 }
    private static func twitching(_ t: Double) -> Bool { frac(t / 7.1) < 0.05 }
    private static func swishing(_ t: Double) -> Bool { frac(t / 6.2) < 0.18 }
    private static func glanceChanging(_ t: Double) -> Bool { frac(t / 4.3) < 0.012 }
    /// Idle Brick only moves during these moments (see `PetSchedule`).
    static func idleMoving(_ t: Double) -> Bool { blinking(t) || twitching(t) || swishing(t) || glanceChanging(t) }

    private func draw(_ g: inout GraphicsContext) {
        let white = GraphicsContext.Shading.color(.white)
        let line = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
        let tau = Double.pi * 2
        let breathe = sin(t * tau / 3.2)

        // How each mood moves.
        var hop = 0.0, headDy = breathe * 0.35, tail = sin(t * 1.3) * 0.18
        var legs = 0.0, jitter = 0.0, earTwitch = 0.0
        var eyes = Eyes.dash, glance = 0.0, blink = false
        switch mood {
        case .idle:
            // Still between moments, so it costs nothing to show (see PetSchedule).
            headDy = 0
            let beat = (t / 4.3).rounded(.down)
            glance = [0, 0, 1, 0, -1, 0, 1][Int(beat.truncatingRemainder(dividingBy: 7))]
            blink = Self.blinking(t)
            earTwitch = Self.twitching(t) ? -0.35 : 0
            tail = Self.swishing(t) ? sin(Self.frac(t / 6.2) / 0.18 * tau) * 0.3 : 0
        case .music:
            let b = sin(t * tau * 2)              // 120 bpm
            headDy = abs(b) * 1.4
            tail = b * 0.45
            eyes = .happy
        case .focus:
            headDy = 0
            tail = sin(t * 0.8) * 0.08
            eyes = .focused
        case .cheer:
            hop = -abs(sin(t * tau * 1.4)) * 2.6
            tail = sin(t * tau * 2.8) * 0.5
            eyes = .happy
        case .charging:
            tail = sin(t * tau * 1.2) * 0.35
            eyes = .happy
        case .busy:
            legs = sin(t * tau * 5)
            jitter = sin(t * tau * 9) * 0.35
            tail = 0.55 + sin(t * tau * 5) * 0.15
            eyes = .wide
        case .sleepy:
            headDy = 1.6 + sin(t * tau / 4.5) * 0.6
            tail = -0.1
            eyes = .closed
        }

        var p = g
        p.translateBy(x: jitter, y: hop)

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

        // Legs: back pair and front pair, each with a little foot. They run when busy,
        // and tuck up mid-hop.
        let tuck = hop < -1.2 ? 1.2 : 0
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
        for (i, cx) in [31.5, 42.5].enumerated() {
            var e = h
            e.translateBy(x: cx, y: 6)
            if i == 0 { e.rotate(by: .radians(earTwitch)) }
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
            let x0 = x + glance, x1 = x0 + 4, mid = x0 + 2, y = 12.5
            switch eyes {
            case .dash, .focused:
                if blink {
                    face.move(to: CGPoint(x: mid - 0.3, y: y)); face.addLine(to: CGPoint(x: mid + 0.3, y: y))
                } else {
                    face.move(to: CGPoint(x: x0, y: y)); face.addLine(to: CGPoint(x: x1, y: y))
                }
            case .happy:
                face.move(to: CGPoint(x: x0, y: y + 1)); face.addLine(to: CGPoint(x: mid, y: y - 1)); face.addLine(to: CGPoint(x: x1, y: y + 1))
            case .closed:
                face.move(to: CGPoint(x: x0, y: y - 0.5)); face.addQuadCurve(to: CGPoint(x: x1, y: y - 0.5), control: CGPoint(x: mid, y: y + 1.8))
            case .wide:
                face.addEllipse(in: CGRect(x: mid - 1.4, y: y - 1.4, width: 2.8, height: 2.8))
            }
        }
        if eyes == .focused {   // determined brows, sloping in
            face.move(to: CGPoint(x: 31, y: 9.8)); face.addLine(to: CGPoint(x: 35, y: 10.9))
            face.move(to: CGPoint(x: 39, y: 10.9)); face.addLine(to: CGPoint(x: 43, y: 9.8))
        }
        // Mouth.
        switch mood {
        case .cheer:
            face.move(to: CGPoint(x: 35.4, y: 16))
            face.addArc(center: CGPoint(x: 37, y: 16), radius: 1.6, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
            face.closeSubpath()
        case .busy:
            face.move(to: CGPoint(x: 35, y: 16.8))
            face.addCurve(to: CGPoint(x: 39.4, y: 16.8), control1: CGPoint(x: 36.4, y: 15.4), control2: CGPoint(x: 38, y: 18.2))
        case .sleepy:
            face.addEllipse(in: CGRect(x: 36.2, y: 15.6, width: 1.6, height: 1.8))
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
        case .sleepy:
            for k in 0..<3 {
                let f = (t / 3.6 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                var z = g
                z.opacity = sin(f * .pi)
                z.draw(Text("z").font(.system(size: 4 + f * 4, weight: .heavy, design: .rounded)).foregroundColor(.white),
                       at: CGPoint(x: 50 + f * 6, y: 14 - f * 11))
            }
        case .cheer:
            for (k, c) in [CGPoint(x: 52, y: 6), CGPoint(x: 56, y: 17), CGPoint(x: 5, y: 4)].enumerated() {
                let pulse = 0.5 + 0.5 * sin(t * tau * 1.4 + Double(k) * 2)
                sparkle(&g, at: CGPoint(x: c.x, y: c.y + hop * 0.4), size: 1.5 + pulse * 2, color: k == 1 ? .white : accent)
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
        case .focus:
            // A little thinking dot that fills up, like a progress light.
            let f = (t / 2).truncatingRemainder(dividingBy: 1)
            var d = g
            d.opacity = 0.35 + 0.65 * f
            d.fill(Path(ellipseIn: CGRect(x: 51, y: 7, width: 2.4, height: 2.4)), with: .color(accent))
        case .idle:
            break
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

    private func sparkle(_ g: inout GraphicsContext, at c: CGPoint, size r: Double, color: Color) {
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: c)
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: c)
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: c)
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: c)
        g.fill(p, with: .color(color))
    }
}
