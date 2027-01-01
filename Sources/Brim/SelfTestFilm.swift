import AppKit
import SwiftUI

/// Films the notch's own window while something happens, to look at an animation frame by frame.
enum SelfTestFilm {
    /// macOS's picture of one window. Our own need no permission. Looked up by name: newer SDKs hide it.
    private typealias Shoot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let shoot = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map { unsafeBitCast($0, to: Shoot.self) }

    static func run(_ p: [String], vm: NotchViewModel, panel: NSPanel, out: URL) -> Double {
        guard p.count > 3, let count = Int(p[1]), let ms = Double(p[2]), let shoot else { return 0.1 }
        let id = UInt32(panel.windowNumber), start = CACurrentMediaTime()
        DispatchQueue.global(qos: .userInteractive).async {
            var frames: [CGImage] = []
            for i in 0..<count {
                let due = start + Double(i) * ms / 1000
                Thread.sleep(forTimeInterval: max(0, due - CACurrentMediaTime()))
                // Only this window, at full sharpness, without its frame.
                if let f = shoot(.null, 8, id, 1 | 8)?.takeRetainedValue() { frames.append(f) }
            }
            for (i, f) in frames.enumerated() {
                try? NSBitmapImageRep(cgImage: f).representation(using: .png, properties: [:])?
                    .write(to: out.appendingPathComponent(String(format: "%@-%02d.png", p[0], i)))
            }
        }
        let before = CACurrentMediaTime()
        defer {
            let called = CACurrentMediaTime()
            DispatchQueue.main.async { DispatchQueue.main.async { print("film \(p[0]): call \(Int((called - before) * 1000)) ms, drawn after \(Int((CACurrentMediaTime() - before) * 1000)) ms") } }
        }
        switch p[3] {
        case "open": vm.expand()
        case "close": vm.collapse()
        case "tab": withAnimation(Motion.page) { vm.tab = NotchTab(rawValue: p[4]) ?? .home }
        case "lyrics": vm.setLyricsOpen(!vm.lyricsShown)
        case "page": withAnimation(Motion.page) { vm.timerPage = TimerPage(rawValue: p[4]) ?? .focus }
        case "drag": vm.isDragging = p[4] == "on"
        case "nervous": // open, closed and open again before it ever settles
            for (i, t) in [0, 0.12, 0.26, 0.34].enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + t) { i % 2 == 0 ? vm.expand() : vm.collapse() } }
        case "flip": // to another tab, back, and there again
            for (i, t) in [0, 0.1, 0.2].enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + t) { withAnimation(Motion.page) { vm.tab = i % 2 == 0 ? .calendar : .home } } }
        case "toast": vm.showToast("Copied")
        case "popup": _ = SelfTestPopups.run(Array(p.dropFirst(4)), vm: vm)
        default: break
        }
        return Double(count) * ms / 1000 + 0.6
    }

    /// motion: the outline stays in its box at every size it passes through, and pages turn towards their tab.
    static func check() -> String {
        var log = ""
        func check(_ name: String, _ ok: Bool, _ got: Any = "") { log += "\(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : ": \(got)")\n" }
        var odd: [String] = []
        for top: CGFloat in [-1, 0, 6, 16] { for bottom: CGFloat in [4, 18, 32] { for w: CGFloat in [0, 10, 60, 560] { for h: CGFloat in [-3, 0, 1, 9, 40, 190] {
            let r = CGRect(x: 0, y: 0, width: w, height: h)
            let b = NotchShape(topRadius: top, bottomRadius: bottom).path(in: r).boundingRect
            if b.isNull || b.isEmpty { continue }
            if b.minX.isNaN || b.minY.isNaN || !CGRect(x: 0, y: 0, width: w, height: max(0, h)).insetBy(dx: -0.5, dy: -0.5).contains(b) { odd.append("\(top)/\(bottom) in \(w)x\(h): \(b)") }
        } } } }
        check("the outline stays in its box at every size", odd.isEmpty, odd.prefix(3))
        let full = NotchShape(topRadius: 16, bottomRadius: 32).path(in: CGRect(x: 0, y: 0, width: 560, height: 190)).boundingRect
        check("and fills it when open", abs(full.width - 560) < 1 && abs(full.height - 190) < 1, full)
        let t = PageTurn(), tabs = ["a", "b", "c"]
        let ways = ["a", "c", "c", "b", "drop", "a"].map { p -> CGFloat in t.turn(to: p, among: tabs); return t.way }
        check("pages turn towards their tab", ways == [0, 1, 1, -1, 0, 0], ways)
        return log
    }

    private static let rolling = DigitsView(frame: CGRect(x: 0, y: 0, width: 80, height: 20))

    /// digits: many changes at once. digits check: a second later only what's shown is left.
    static func digits(_ done: Bool, in panel: NSPanel) -> String {
        if !done {
            panel.contentView?.addSubview(rolling)
            rolling.layoutSubtreeIfNeeded()
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            for t in ["10:00", "9:59", "9:58", "Muted", "1:00:00", "62%", "", "7", "9:57", "9:56"] { rolling.show(t, font, .white, 12) }
            return ""
        }
        let s = rolling.state
        // The next digit has to fade in from nothing.
        rolling.show("9:55", NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .white, 12)
        let digit = rolling.layer?.sublayers?.last
        var seen: [Float] = []
        for _ in 0..<60 {
            CATransaction.flush()
            if let p = digit?.presentation() { seen.append(p.opacity) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
        let fades = Motion.calm || (seen.first ?? 1) < 0.3 && seen.last == 1 && zip(seen, seen.dropFirst()).allSatisfy { $0 <= $1 }
        rolling.removeFromSuperview()
        return "\(fades ? "PASS" : "FAIL") a new digit fades in from nothing: \(seen.prefix(4)) to \(seen.last ?? -1)\n" + "\(s.text == "9:56" && s.layers == 4 ? "PASS" : "FAIL") rolled digits leave nothing behind: \(s)\n"
    }
}
