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
        message = m
        if m.isRefusal { shakes += 1 }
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

    func debugSet(_ m: Message?) { message = m; isOpen = m != nil }
}

struct LockNotchView: View {
    @ObservedObject var lock: LockNotch
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let closing: TimeInterval = 0.4
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let glyph: CGFloat = 27

    /// The width of the words, known up front so the notch can grow smoothly to fit them.
    private var wide: CGFloat {
        guard lock.isOpen, let text = lock.message?.text else { return lock.notch.width }
        return max(lock.notch.width, ceil((text as NSString).size(withAttributes: [.font: Self.font]).width) + 48)
    }

    private var tall: CGFloat {
        guard lock.isOpen else { return lock.notch.height }
        return lock.notch.height + (lock.message?.text == nil ? 44 : 62)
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
                    FaceGlyph(mood: m.mood, still: reduceMotion).frame(width: Self.glyph, height: Self.glyph).transition(change)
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
struct FaceGlyph: View {
    enum Mood { case looking, blinking, happy, sad }
    var mood: Mood
    var still = false

    var body: some View {
        // A plain timer: macOS may pause display-driven ones for a window it thinks is covered by the lock screen.
        TimelineView(.periodic(from: .now, by: !still && (mood == .looking || mood == .blinking) ? 1 / 60 : 3600)) { c in
            let t = c.date.timeIntervalSinceReferenceDate
            let line = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            ZStack {
                Corners().stroke(style: line).scaleEffect(breath(t))
                Features(smile: mood == .happy ? 1 : mood == .sad ? -0.5 : 0.55, eyes: eyes(t)).stroke(style: line)
            }
            .foregroundColor(mood == .happy ? Color(red: 0.40, green: 0.83, blue: 0.43) : .white)
            .scaleEffect(mood == .happy ? 1.06 : 1)
        }
        .animation(still ? .easeInOut(duration: 0.2) : .spring(response: 0.35, dampingFraction: 0.6), value: mood)
    }

    /// The corners close in on the face and open again while looking.
    private func breath(_ t: Double) -> CGFloat {
        guard !still, mood == .looking else { return 1 }
        return 1 - 0.05 * (1 - cos(t * 2 * .pi / 1.4))
    }

    /// 1 = open. Blinks twice a second or so, to show what to do.
    private func eyes(_ t: Double) -> CGFloat {
        guard !still, mood == .blinking else { return 1 }
        let part = t.truncatingRemainder(dividingBy: 1.1)
        return part < 0.26 ? abs(cos(part / 0.26 * .pi)) : 1
    }

    private struct Corners: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            let radius = r.width * 0.2, arm = r.width * 0.07
            for (x, y, dx, dy) in [(r.minX, r.minY, 1, 1), (r.maxX, r.minY, -1, 1), (r.maxX, r.maxY, -1, -1), (r.minX, r.maxY, 1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                p.move(to: CGPoint(x: x, y: y + dy * (radius + arm)))
                p.addLine(to: CGPoint(x: x, y: y + dy * radius))
                p.addQuadCurve(to: CGPoint(x: x + dx * radius, y: y), control: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x + dx * (radius + arm), y: y))
            }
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
