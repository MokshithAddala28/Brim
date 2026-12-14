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

        var text: String {
            switch self {
            case .looking: return "Looking for you…"
            case .blink: return "Now blink"
            case .closer: return "Come a little closer"
            case .unlocking: return "Unlocking…"
            case .notReady: return "Finish setting up in Brim"
            case .newPassword: return "Enter your password, then update it in Brim"
            case .byHand, .typeIt: return "Enter your password"
            case .gaveUp(let practice): return practice ? "Practice paused until you unlock" : "Enter your password"
            case .outcome(.recognised, _): return "Practice: would have unlocked"
            case .outcome(.stranger, let p): return p ? "Practice: not recognised" : "Face not recognised"
            case .outcome(.photo, let p): return p ? "Practice: looks like a photo" : "Looks like a photo"
            case .outcome(.unsure, let p): return p ? "Practice: not sure" : "Enter your password"
            case .outcome(.nobody, _): return "Nobody there"
            }
        }

        var symbol: String {
            switch self {
            case .looking: return "face.dashed"
            case .blink: return "eye"
            case .closer: return "arrow.up.left.and.arrow.down.right"
            case .unlocking, .outcome(.recognised, _): return "checkmark.circle.fill"
            case .notReady: return "gearshape.fill"
            default: return "lock.fill"
            }
        }

        var colour: Color { symbol == "checkmark.circle.fill" ? .green : .white }

        /// macOS shakes its head at a wrong password, so this does too.
        var isRefusal: Bool {
            switch self {
            case .outcome(.stranger, _), .outcome(.photo, _), .gaveUp, .typeIt: return true
            default: return false
            }
        }

        var isBusy: Bool { self == .looking }
    }

    private static let size = NSSize(width: 520, height: 110)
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
    private static let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let row: CGFloat = 32

    /// The width of the words, known up front so the notch can grow smoothly to fit them.
    private var wide: CGFloat {
        guard lock.isOpen, let m = lock.message else { return lock.notch.width }
        let text = ceil((m.text as NSString).size(withAttributes: [.font: Self.font]).width)
        return max(lock.notch.width + 16, text + 22 + 7 + 44)
    }

    var body: some View {
        let open = lock.isOpen
        let shape = NotchShape(topRadius: open ? 8 : 0, bottomRadius: open ? 18 : 10)
        VStack(spacing: 0) {
            shape.fill(Color.black)
                .overlay(alignment: .top) {
                    // Stays in place while the notch uncovers and covers it.
                    if let m = lock.message {
                        ZStack {
                            HStack(spacing: 7) {
                                glyph(m).frame(width: 22)
                                Text(m.text).font(Font(Self.font)).foregroundColor(.white).lineLimit(1)
                            }
                            .fixedSize()
                            .id(m.text)
                            .transition(change)
                        }
                        .frame(height: Self.row).padding(.top, lock.notch.height - 2)
                        .opacity(open ? 1 : 0)
                        .blur(radius: open || reduceMotion ? 0 : 6)
                    }
                }
                .clipShape(shape)
                .frame(width: wide, height: lock.notch.height + (open ? Self.row + 2 : 0))
                .animation(motion(open), value: open)
                .animation(motion(true), value: lock.message)
                .modifier(HeadShake(count: reduceMotion ? 0 : CGFloat(lock.shakes)))
                .animation(.linear(duration: 0.42), value: lock.shakes)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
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

    @ViewBuilder private func glyph(_ m: LockNotch.Message) -> some View {
        let image = Image(systemName: m.symbol).font(.system(size: 15, weight: .medium)).foregroundColor(m.colour)
        if #available(macOS 14.0, *), m.isBusy, !reduceMotion { image.symbolEffect(.pulse) } else { image }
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
