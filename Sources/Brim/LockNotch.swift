import AppKit
import SwiftUI

// The lock-screen layer is adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).

/// The notch on the lock screen: grows a little and says what's happening. macOS hides app
/// windows there, so it uses the private layer the system draws its own lock-screen items in.
/// If that ever goes away, nothing is shown. It never takes clicks or keys.
final class LockNotch: ObservableObject {
    static let shared = LockNotch()

    enum Message: Equatable {
        case looking, blink, closer, notReady, gaveUp, outcome(FacePractice.Outcome)

        var text: String {
            switch self {
            case .looking: return "Looking for you…"
            case .blink: return "Now blink"
            case .closer: return "Come a bit closer"
            case .notReady: return "Face practice isn't ready. Open Brim's settings."
            case .gaveUp: return "Too many tries. Practice is off until you unlock."
            case .outcome(.recognised): return "Practice: would have unlocked"
            case .outcome(.stranger): return "Practice: not recognised"
            case .outcome(.photo): return "Practice: looks like a photo"
            case .outcome(.unsure): return "Practice: not sure, stays locked"
            case .outcome(.nobody): return "Nobody there"
            }
        }

        var symbol: String {
            switch self {
            case .looking: return "face.dashed"
            case .blink: return "eye"
            case .closer: return "arrow.up.left.and.arrow.down.right"
            case .outcome(.recognised): return "checkmark.circle.fill"
            case .outcome(.nobody): return "moon.zzz"
            case .notReady, .gaveUp: return "exclamationmark.triangle.fill"
            case .outcome: return "lock.fill"
            }
        }

        var colour: Color {
            switch self {
            case .outcome(.recognised): return .green
            case .outcome(.stranger), .outcome(.photo), .gaveUp: return .red
            case .notReady, .outcome(.unsure): return .orange
            default: return .white
            }
        }
    }

    private static let size = NSSize(width: 520, height: 110)
    @Published private(set) var message: Message?
    @Published private(set) var notch = CGSize(width: 200, height: 32)
    private var window: NSWindow?
    private var space: UInt64 = 0
    private lazy var sky = SkyLight()
    private var run = 0

    var canShow: Bool { sky != nil }

    /// Hides itself after `seconds`, if given.
    func show(_ m: Message, for seconds: TimeInterval? = nil) {
        guard LockState.isLocked else { hide(); return }
        if message == m, seconds == nil { return }
        guard let w = prepare() else { return }
        run += 1
        let mine = run
        message = m
        place(w)
        w.alphaValue = 1
        if let seconds {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { if self.run == mine { self.hide() } }
        }
    }

    func hide() {
        run += 1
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
        hide()
        return ok
    }

    func debugSet(_ m: Message?) { message = m }
}

struct LockNotchView: View {
    @ObservedObject var lock: LockNotch

    var body: some View {
        VStack(spacing: 0) {
            if let m = lock.message {
                VStack(spacing: 0) {
                    Color.clear.frame(width: lock.notch.width, height: lock.notch.height)
                    HStack(spacing: 7) {
                        Image(systemName: m.symbol).foregroundColor(m.colour)
                        Text(m.text).foregroundColor(.white).lineLimit(1).fixedSize()
                    }
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 22).padding(.top, 2).padding(.bottom, 10)
                }
                .background(NotchShape(topRadius: 6, bottomRadius: 16).fill(Color.black))
                .transition(.scale(scale: 0.7, anchor: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: lock.message)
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
