import AppKit
import SwiftUI

// The lock-screen layer is adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).

/// The notch on the lock screen: grows a little and says what's happening. macOS hides app
/// windows there, so it uses the private layer the system draws its own lock-screen items in.
/// If that ever goes away, nothing is shown. It never takes clicks or keys.
final class LockNotch: ObservableObject {
    static let shared = LockNotch()

    enum Message: Equatable {
        case looking, blink, closer, unlocking, notReady, newPassword, byHand, typeIt
        case gaveUp(practice: Bool), outcome(FaceUnlock.Outcome, practice: Bool)

        /// Only where you need to know or do something; looking and unlocking speak for themselves.
        var text: String? {
            switch self {
            case .looking, .unlocking, .outcome(.nobody, _): return nil
            case .blink: return "Blink"
            case .closer: return "Come a little closer"
            case .notReady: return "Finish setting up in Brim"
            case .newPassword: return "Enter your password, then update it in Brim"
            case .byHand, .typeIt: return "Enter your password"
            case .gaveUp(let practice): return practice ? "Practice paused until you unlock" : "Enter your password"
            case .outcome(.recognised, _): return "Would have unlocked"
            case .outcome(.stranger, _): return "Face not recognised"
            case .outcome(.photo, _): return "Looks like a photo"
            case .outcome(.unsure, let practice): return practice ? "Not sure it's you" : "Enter your password"
            }
        }

        /// nil: the face is shown instead.
        var symbol: String? {
            switch self {
            case .notReady: return "gearshape.fill"
            case .newPassword, .byHand, .typeIt, .gaveUp, .outcome(.unsure, _): return "lock.fill"
            default: return nil
            }
        }

        var mood: FaceGlyph.Mood {
            switch self {
            case .blink: return .blinking
            case .unlocking, .outcome(.recognised, _): return .happy
            case .outcome: return .sad
            default: return .looking
            }
        }

        /// macOS shakes its head at a wrong password, so this does too.
        var isRefusal: Bool {
            switch self {
            case .outcome(.stranger, _), .outcome(.photo, _), .gaveUp, .typeIt: return true
            default: return false
            }
        }

    }

    private static let size = NSSize(width: 520, height: 120)
    /// Stays set while closing, so the words fade out instead of disappearing.
    @Published private(set) var message: Message?
    @Published private(set) var isOpen = false
    @Published private(set) var shakes = 0
    /// When the face turned into a tick.
    @Published private(set) var successAt: Date?
    @Published private(set) var notch = CGSize(width: 200, height: 32)
    private var window: NSWindow?
    private var space: UInt64 = 0
    private lazy var sky = SkyLight()
    private var run = 0

    var canShow: Bool { sky != nil }

    /// Hides itself after `seconds`, if given.
    func show(_ m: Message, for seconds: TimeInterval? = nil) {
        guard LockState.isLocked else { hide(); return }
        if isOpen, message == m, seconds == nil { return }
        guard let w = prepare() else { return }
        run += 1
        let mine = run
        place(w)
        w.alphaValue = 1
        if isOpen { set(m) } else {
            // Start as the bare notch and grow out of it.
            message = m
            DispatchQueue.main.async {
                guard self.run == mine else { return }
                self.isOpen = true
                self.set(m)
            }
        }
        if let seconds {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { if self.run == mine { self.hide() } }
        }
    }

    private func set(_ m: Message) {
        if m.mood != .happy { successAt = nil } else if successAt == nil { successAt = Date() }
        message = m
        if m.isRefusal { shakes += 1 }
    }

    /// After an unlock: lets the tick finish over the desktop, which doesn't hold anything up.
    func hideWhenDone() {
        let left = successAt.map { FaceGlyph.successTime + 0.25 - Date().timeIntervalSince($0) } ?? 0
        guard isOpen, left > 0 else { hide(); return }
        run += 1
        let mine = run
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { if self.run == mine { self.hide() } }
    }

    /// Shrinks back into the notch, then takes the window away.
    func hide(animated: Bool = true) {
        run += 1
        let mine = run
        guard isOpen, animated else { remove(); return }
        isOpen = false
        DispatchQueue.main.asyncAfter(deadline: .now() + LockNotchView.closing) { if self.run == mine { self.remove() } }
    }

    private func remove() {
        if isOpen { isOpen = false }
        if message != nil { message = nil }
        successAt = nil
        window?.alphaValue = 0
        if space != 0 { sky?.hide(space) }
    }

    private func prepare() -> NSWindow? {
        guard let sky else { return nil }
        if space == 0 { space = sky.makeSpace(level: 400) }
        guard space != 0 else { return nil }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.ignoresMouseEvents = true
            w.hasShadow = false
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            w.level = .floating
            let host = NSHostingView(rootView: LockNotchView(lock: self))
            host.sizingOptions = []
            w.contentView = host
            w.alphaValue = 0
            w.orderFrontRegardless()
            sky.move(w.windowNumber, to: space)
            window = w
        }
        sky.show(space)
        return window
    }

    private func place(_ w: NSWindow) {
        guard let screen = NotchGeometry.preferredScreen() else { return }
        let g = NotchGeometry(screen: screen)
        if notch != g.notchSize { notch = g.notchSize }
        w.setFrame(NSRect(x: g.centerX - Self.size.width / 2, y: screen.frame.maxY - Self.size.height,
                          width: Self.size.width, height: Self.size.height), display: true)
    }

    /// Self-test: goes through the same private calls with an invisible window.
    func debugCheck() -> Bool {
        guard let w = prepare() else { return false }
        place(w)
        let ok = space != 0 && w.alphaValue == 0
        hide(animated: false)
        return ok
    }

    /// Like the real thing: opens, changes or closes, with the words kept while closing.
    func debugStep(_ m: Message?) { if let m { isOpen = true; set(m) } else { isOpen = false } }

    func debugSet(_ m: Message?) { successAt = .distantPast; message = m; isOpen = m != nil }
}

struct LockNotchView: View {
    @ObservedObject var lock: LockNotch
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let closing: TimeInterval = 0.4
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let glyph: CGFloat = 30

    /// The width of the words, known up front so the notch can grow smoothly to fit them.
    private var wide: CGFloat {
        guard lock.isOpen, let text = lock.message?.text else { return lock.notch.width }
        return max(lock.notch.width, ceil((text as NSString).size(withAttributes: [.font: Self.font]).width) + 48)
    }

    private var tall: CGFloat {
        guard lock.isOpen else { return lock.notch.height }
        return lock.notch.height + (lock.message?.text == nil ? 47 : 65)
    }

    var body: some View {
        let open = lock.isOpen
        let shape = NotchShape(topRadius: 0, bottomRadius: open ? 20 : 10)
        VStack(spacing: 0) {
            ZStack {
                shape.fill(Color.black)
                // Black like the notch at the top, turning into glass towards the edge.
                shape.fill(LinearGradient(stops: [.init(color: .black, location: 0.4), .init(color: Color(white: 0.16), location: 0.78)],
                                          startPoint: .top, endPoint: .bottom))
                    .opacity(open ? 1 : 0)
                shape.stroke(Color.white.opacity(0.4), lineWidth: 2) // the outer half is clipped
                    .mask(LinearGradient(colors: [.clear, .white], startPoint: .init(x: 0.5, y: 0.25), endPoint: .init(x: 0.5, y: 0.75)))
                    .opacity(open ? 1 : 0)
            }
            .overlay(alignment: .top) {
                // Stays in place while the notch uncovers and covers it.
                if let m = lock.message {
                    content(m).padding(.top, lock.notch.height + 5)
                        .opacity(open ? 1 : 0)
                        .blur(radius: open || reduceMotion ? 0 : 6)
                }
            }
            .clipShape(shape)
            .frame(width: wide, height: tall)
            .animation(motion(open), value: open)
            .animation(motion(true), value: lock.message)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }

    private func content(_ m: LockNotch.Message) -> some View {
        VStack(spacing: 3) {
            ZStack {
                if let symbol = m.symbol {
                    Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundColor(.white).transition(change)
                } else {
                    // One face throughout: it smiles, blinks and turns green instead of being swapped.
                    FaceGlyph(mood: m.mood, successAt: lock.successAt, still: reduceMotion).frame(width: Self.glyph, height: Self.glyph).transition(change)
                }
            }
            .frame(height: Self.glyph + 2)
            // Only the face shakes: the notch itself can't move.
            .modifier(HeadShake(count: reduceMotion ? 0 : CGFloat(lock.shakes)))
            .animation(.linear(duration: 0.42), value: lock.shakes)
            ZStack {
                if let text = m.text {
                    Text(text).font(Font(Self.font)).foregroundColor(.white.opacity(0.9)).lineLimit(1).fixedSize()
                        .id(text).transition(change)
                }
            }
        }
    }

    /// Opening has the notch's usual little bounce; closing has none, so it lands exactly on the notch.
    private func motion(_ opening: Bool) -> Animation {
        if reduceMotion { return .easeInOut(duration: 0.2) }
        return opening ? brimSpring : .spring(response: 0.32, dampingFraction: 1)
    }

    /// The old words are gone before the new ones come in, so they never overlap.
    private var change: AnyTransition {
        let move: AnyTransition = reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94))
        return .asymmetric(insertion: move.animation(.easeOut(duration: 0.2).delay(0.1)), removal: move.animation(.easeIn(duration: 0.1)))
    }
}

/// A face in a viewfinder, drawn here because Apple's own Face ID symbol is reserved for Face ID.
///
/// Recognised: the corners close into a ring, the face fades, two rings tumble over each other
/// like a gyroscope, and as they land a tick is drawn inside.
struct FaceGlyph: View {
    enum Mood { case looking, blinking, happy, sad }
    var mood: Mood
    var successAt: Date?
    var still = false

    static let successTime: TimeInterval = 0.95
    private static let green = Color(red: 0.40, green: 0.83, blue: 0.43)
    private static let line = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)

    var body: some View {
        // A plain timer: macOS may pause display-driven ones for a window it thinks is covered by the lock screen.
        TimelineView(.periodic(from: .now, by: !still && mood != .sad ? 1 / 60 : 3600)) { c in
            ZStack {
                if mood == .happy {
                    success(still ? .infinity : c.date.timeIntervalSince(successAt ?? c.date))
                } else {
                    face(c.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: mood == .sad)
    }

    private func face(_ t: Double) -> some View {
        ZStack {
            Corners().stroke(style: Self.line).scaleEffect(breath(t))
            Features(smile: mood == .sad ? -0.5 : 0.55, eyes: eyes(t)).stroke(style: Self.line)
        }
        .foregroundColor(.white)
        .transition(.identity)
    }

    /// `t`: seconds since it was recognised.
    private func success(_ t: Double) -> some View {
        let close = Self.ease(t, 0, 0.2)
        let first = Self.ease(t, 0.16, 0.68), second = Self.ease(t, 0.2, 0.74)
        let tick = Self.ease(t, 0.58, 0.82)
        // A small push as the tick lands.
        let push = 1 + 0.1 * sin(.pi * Self.ease(t, 0.6, 0.95))
        return ZStack {
            Features(smile: 0.55 + 0.45 * close, eyes: 1).stroke(style: Self.line)
                .scaleEffect(1 - 0.25 * close).opacity(1 - Self.ease(t, 0.03, 0.2)).foregroundColor(.white)
            if close < 1 {
                Corners(close: close).stroke(style: Self.line).foregroundColor(.white)
            } else {
                Ring(turn: second, axis: 0.42 - 0.9 * second).stroke(style: Self.line).opacity(0.55 + 0.45 * Self.ease(t, 0.6, 0.74))
                Ring(turn: first, axis: -0.8 + 1.1 * first).stroke(style: Self.line)
            }
            Tick().trim(from: 0, to: tick).stroke(style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                .opacity(tick > 0 ? 1 : 0)
        }
        .foregroundColor(Self.green)
        // White turns into green while the rings tumble.
        .overlay(Group { if close >= 1, first < 0.5 {
            ZStack {
                Ring(turn: second, axis: 0.42 - 0.9 * second).stroke(style: Self.line).opacity(0.55)
                Ring(turn: first, axis: -0.8 + 1.1 * first).stroke(style: Self.line)
            }
            .foregroundColor(.white).opacity(1 - first * 2)
        } })
        .scaleEffect(push)
        .transition(.identity)
    }

    /// 0 before `from`, 1 after `to`, smooth in between.
    static func ease(_ t: Double, _ from: Double, _ to: Double) -> CGFloat {
        let x = min(max((t - from) / (to - from), 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// The corners close in on the face and open again while looking.
    private func breath(_ t: Double) -> CGFloat {
        guard !still, mood == .looking else { return 1 }
        return 1 - 0.05 * (1 - cos(t * 2 * .pi / 1.4))
    }

    /// 1 = open. Blinks about once a second, to show what to do.
    private func eyes(_ t: Double) -> CGFloat {
        guard !still, mood == .blinking else { return 1 }
        let part = t.truncatingRemainder(dividingBy: 1.1)
        return part < 0.26 ? abs(cos(part / 0.26 * .pi)) : 1
    }

    /// `close`: 0 = four corners, 1 = a full circle.
    private struct Corners: Shape {
        var close: CGFloat = 0
        func path(in r: CGRect) -> Path {
            let w = r.width, radius = w * (0.22 + 0.28 * close)
            let straight = w / 2 - radius
            let arm = min(straight, w * 0.05 + close * 1.6 * straight)
            var p = Path()
            for i in 0..<4 {
                var q = Path()
                q.move(to: CGPoint(x: 0, y: radius + arm))
                q.addLine(to: CGPoint(x: 0, y: radius))
                q.addArc(center: CGPoint(x: radius, y: radius), radius: radius, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
                q.addLine(to: CGPoint(x: radius + arm, y: 0))
                p.addPath(q, transform: CGAffineTransform(translationX: r.midX, y: r.midY).rotated(by: CGFloat(i) * .pi / 2).translatedBy(x: -w / 2, y: -w / 2))
            }
            return p
        }
    }

    /// A ring turning in space around a line through its middle; `turn` 0 and 1 lie flat.
    private struct Ring: Shape {
        var turn: CGFloat, axis: CGFloat
        func path(in r: CGRect) -> Path {
            let w = r.width
            return Path(ellipseIn: CGRect(x: -w / 2, y: -w / 2, width: w, height: w))
                .applying(CGAffineTransform(scaleX: 1, y: cos(turn * .pi)))
                .applying(CGAffineTransform(translationX: r.midX, y: r.midY).rotated(by: axis * .pi))
        }
    }

    private struct Tick: Shape {
        func path(in r: CGRect) -> Path {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
            var p = Path()
            p.move(to: at(0.29, 0.52)); p.addLine(to: at(0.445, 0.675)); p.addLine(to: at(0.72, 0.345))
            return p
        }
    }

    private struct Features: Shape {
        var smile: CGFloat, eyes: CGFloat
        var animatableData: AnimatablePair<CGFloat, CGFloat> {
            get { AnimatablePair(smile, eyes) }
            set { smile = newValue.first; eyes = newValue.second }
        }
        func path(in r: CGRect) -> Path {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
            var p = Path()
            for x in [0.29, 0.71] {
                let half = 0.065 * max(eyes, 0.02)
                p.move(to: at(x, 0.335 - half)); p.addLine(to: at(x, 0.335 + half))
            }
            p.move(to: at(0.515, 0.29)); p.addLine(to: at(0.455, 0.52)); p.addLine(to: at(0.53, 0.52))
            let y = 0.715 - 0.05 * smile
            p.move(to: at(0.27, y)); p.addQuadCurve(to: at(0.73, y), control: at(0.5, y + 0.25 * smile))
            return p
        }
    }
}

/// The side-to-side shake of a wrong password.
struct HeadShake: GeometryEffect {
    var count: CGFloat
    var animatableData: CGFloat { get { count } set { count = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let part = count - count.rounded(.down)
        return ProjectionTransform(CGAffineTransform(translationX: 9 * (1 - part) * sin(part * .pi * 6), y: 0))
    }
}

/// The few private window-server calls needed, looked up while running.
private struct SkyLight {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias Level = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Spaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias Add = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    private let cid: Int32
    private let create: Create, level: Level, showSpaces: Spaces, hideSpaces: Spaces, add: Add

    init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { return nil }
        func f<T>(_ name: String, _: T.Type) -> T? { dlsym(h, name).map { unsafeBitCast($0, to: T.self) } }
        guard let connection = f("SLSMainConnectionID", Connection.self), let create = f("SLSSpaceCreate", Create.self),
              let level = f("SLSSpaceSetAbsoluteLevel", Level.self), let show = f("SLSShowSpaces", Spaces.self),
              let hide = f("SLSHideSpaces", Spaces.self), let add = f("SLSSpaceAddWindowsAndRemoveFromSpaces", Add.self) else { return nil }
        (cid, self.create, self.level, showSpaces, hideSpaces, self.add) = (connection(), create, level, show, hide, add)
    }

    func makeSpace(level l: Int32) -> UInt64 { let s = create(cid, 1, nil); _ = level(cid, s, l); return s }
    func move(_ window: Int, to space: UInt64) { _ = add(cid, space, [NSNumber(value: window)] as CFArray, 7) }
    func show(_ space: UInt64) { _ = showSpaces(cid, [NSNumber(value: space)] as CFArray) }
    func hide(_ space: UInt64) { _ = hideSpaces(cid, [NSNumber(value: space)] as CFArray) }
}
