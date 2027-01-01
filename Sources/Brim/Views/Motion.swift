import SwiftUI

/// How Brim moves. Every animation in the notch comes from here, so it all feels like one piece:
/// springs that arrive with a little life, and things that melt in and out like macOS's own.
/// With Reduce Motion on, everything simply fades.
enum Motion {
    static var calm: Bool { stillForTest || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var stillForTest = false

    private static func spring(_ response: Double, _ damping: Double) -> Animation {
        calm ? .easeOut(duration: 0.2) : .spring(response: response, dampingFraction: damping)
    }

    /// The notch's outline. Opening, it reaches out first and drops a moment later; closing is the other way round.
    static func width(opening: Bool) -> Animation { opening ? spring(0.38, 0.72) : spring(0.4, 0.86) }
    static func height(opening: Bool) -> Animation { opening ? spring(0.46, 0.68) : spring(0.33, 0.9) }
    /// The closed island making room for something, and letting go of it.
    static var island: Animation { spring(0.4, 0.66) }
    /// One page making way for another.
    static var page: Animation { spring(0.38, 0.78) }
    /// Small things under the pointer: buttons, icons, switches.
    static var snap: Animation { spring(0.28, 0.6) }
    /// Rings and lines filling up.
    static var fill: Animation { spring(0.5, 0.78) }
    /// Highlights, which only ever fade.
    static var glow: Animation { .easeOut(duration: 0.16) }
}

// MARK: - Coming and going

/// Comes into focus from a soft, smaller version of itself. macOS moves each part, so a spring's bounce shows too.
private struct Melt: ViewModifier {
    var gone: Bool
    var scale: CGFloat
    var blur: CGFloat
    var shift: CGSize
    var anchor: UnitPoint
    /// Which way the pages turn, asked when it's time to move: a page on its way out learns it last.
    var turn: PageTurn?
    var leaving = false

    func body(content: Content) -> some View {
        let side = turn.map { $0.way * (leaving ? -1 : 1) * 30 } ?? 0
        content
            .blur(radius: gone ? blur : 0)
            .scaleEffect(gone ? scale : 1, anchor: anchor)
            .offset(x: gone ? shift.width + side : 0, y: gone ? shift.height : 0)
            .opacity(gone ? 0 : 1)
    }
}

/// Remembers which way the last page turned.
final class PageTurn: ObservableObject {
    /// 1: to a page on the right, -1: to the left, 0: neither.
    private(set) var way: CGFloat = 0
    private var page: String?

    func turn(to new: String, among order: [String]) {
        guard new != page else { return }
        if let a = page.flatMap({ order.firstIndex(of: $0) }), let b = order.firstIndex(of: new) { way = a < b ? 1 : -1 } else { way = 0 }
        page = new
    }
}

extension AnyTransition {
    static func melt(scale: CGFloat = 0.8, blur: CGFloat = 8, shift: CGSize = .zero, anchor: UnitPoint = .center) -> AnyTransition {
        if Motion.calm { return .opacity }
        func m(_ gone: Bool) -> Melt { Melt(gone: gone, scale: scale, blur: blur, shift: shift, anchor: anchor) }
        return .modifier(active: m(true), identity: m(false))
    }

    /// The new page comes from the side its tab is on, the old one leaves by the other and is gone sooner.
    static func page(_ turn: PageTurn) -> AnyTransition {
        if Motion.calm { return .opacity }
        func m(_ gone: Bool, _ leaving: Bool) -> Melt {
            Melt(gone: gone, scale: 0.95, blur: 7, shift: .zero, anchor: .center, turn: turn, leaving: leaving)
        }
        return .asymmetric(insertion: .modifier(active: m(true, false), identity: m(false, false)).animation(Motion.page.delay(0.05)),
                           removal: .modifier(active: m(true, true), identity: m(false, true)).animation(.easeOut(duration: 0.12)))
    }
}

// MARK: - Little touches

/// Swells and settles every time the value changes.
private struct Pop<V: Equatable>: ViewModifier {
    let value: V
    let by: CGFloat
    @StateObject private var count = Count()
    private final class Count: ObservableObject { @Published var n: CGFloat = 0 }

    private struct Swell: ViewModifier, Animatable {
        var n: CGFloat
        var by: CGFloat
        var animatableData: CGFloat { get { n } set { n = newValue } }
        func body(content: Content) -> some View { content.scaleEffect(1 + by * abs(sin(.pi * n))) }
    }

    func body(content: Content) -> some View {
        content.modifier(Swell(n: count.n, by: by))
            .onChange(of: value) { _ in
                if !Motion.calm { withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { count.n += 1 } }
            }
    }
}

extension View {
    func pops<V: Equatable>(on value: V, by: CGFloat = 0.2) -> some View { modifier(Pop(value: value, by: by)) }

    /// Digits roll over to the new number.
    func rolls<V: Equatable>(_ value: V) -> some View {
        contentTransition(Motion.calm ? .opacity : .numericText()).animation(.spring(response: 0.34, dampingFraction: 0.86), value: value)
    }
}

/// Turns true right after something appears, so a ring or a bar can fill up from nothing.
final class Arrival: ObservableObject {
    @Published private(set) var here = Motion.calm
    func now() { if !here { DispatchQueue.main.async { self.here = true } } }
}

/// A symbol that melts into the next one when it changes, like play into pause.
struct SwapSym: View {
    var name: String
    var size: CGFloat = 13
    var color: Color = .white
    var body: some View {
        ZStack { Sym(name: name, size: size, color: color).id(name).transition(.melt(scale: 0.4, blur: 4)) }
            .animation(Motion.snap, value: name)
    }
}

/// The bars that dance to the music. Core Animation moves them, so they're smooth and cost Brim nothing.
struct EqualizerBars: NSViewRepresentable {
    var active: Bool

    func makeNSView(context: Context) -> Bars { Bars() }
    func updateNSView(_ v: Bars, context: Context) { v.active = active }

    final class Bars: NSView {
        static let size = CGSize(width: 16, height: 14)
        private let bars = (0..<4).map { _ in CALayer() }
        /// How low and high each goes, and how long that takes: never twice the same together.
        private let moves: [(low: CGFloat, high: CGFloat, time: Double)] = [(4, 10, 0.37), (5, 14, 0.29), (4, 12, 0.43), (3, 9, 0.33)]

        var active: Bool? { didSet { if active != oldValue { update(from: oldValue) } } }

        init() {
            super.init(frame: CGRect(origin: .zero, size: Self.size))
            wantsLayer = true
            for (i, b) in bars.enumerated() {
                b.backgroundColor = NSColor.white.withAlphaComponent(0.92).cgColor
                b.cornerRadius = 1.25
                b.bounds = CGRect(x: 0, y: 0, width: 2.5, height: 3)
                b.position = CGPoint(x: 1.25 + CGFloat(i) * 4.5, y: Self.size.height / 2)
                layer?.addSublayer(b)
            }
        }
        required init?(coder: NSCoder) { fatalError("not from a nib") }
        override var intrinsicContentSize: NSSize { Self.size }

        /// Animations are dropped when a layer leaves the screen.
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { update(from: active) } }

        private func update(from old: Bool?) {
            let on = active == true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (b, m) in zip(bars, moves) {
                let was = b.presentation()?.bounds.height ?? b.bounds.height
                let rest: CGFloat = on ? (m.low + m.high) / 2 : 3
                b.removeAllAnimations()
                b.bounds.size.height = rest
                if on, !Motion.calm {
                    let a = CABasicAnimation(keyPath: "bounds.size.height")
                    a.fromValue = m.low; a.toValue = m.high
                    a.duration = m.time
                    a.autoreverses = true; a.repeatCount = .infinity
                    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    a.timeOffset = m.time * 0.6
                    b.add(a, forKey: "dance")
                } else if old != nil, !Motion.calm {
                    let a = CASpringAnimation(keyPath: "bounds.size.height")
                    a.fromValue = was; a.toValue = rest
                    a.stiffness = 300; a.damping = 22
                    a.duration = a.settlingDuration
                    b.add(a, forKey: "rest")
                }
            }
            CATransaction.commit()
        }
    }
}
