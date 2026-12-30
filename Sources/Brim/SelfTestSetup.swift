import AppKit

/// Self-test for the setup window, off-screen. Pressing Allow in a test only changes the picture.
enum SelfTestSetup {
    private static var window: NSWindow?
    private static var setup: Setup?
    private static var closed = false

    static func run(_ parts: [String], vm: NotchViewModel, out: URL) -> String {
        switch parts.first ?? "" {
        case "open":
            let items = parts[1].split(separator: ",").compactMap { Setup.Item(rawValue: String($0)) }
            let s = Setup(calendar: vm.calendar, camera: vm.camera, hasNotch: true, items: items)
            closed = false
            let w = SetupWindowController.make(s) { closed = true }
            w.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            w.orderBack(nil)
            setup = s; window = w
        case "click":
            guard let w = window, let x = Double(parts[1]), let y = Double(parts[2]) else { break }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: SetupView.size.height - y), modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                              context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) }
            }
        case "state":
            if let i = Setup.Item(rawValue: parts[1]), let st = Setup.State(rawValue: parts[2]) { setup?.debugSet(i, st) }
        case "snap":
            guard let v = window?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { break }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(parts[1] + ".png"))
        case "new": // who sees the window by itself, and how two prompts become one row
            let checks = [
                ("first launch", Setup.looksNew(savedKeys: [], asked: false)),
                ("only macOS's own keys", Setup.looksNew(savedKeys: ["NSStatusItem Visible Item-0", "selftest.showAI", "shelf.paths.selftest"], asked: false)),
                ("changed a setting before", !Setup.looksNew(savedKeys: ["panelSize"], asked: false)),
                ("answered a prompt before", !Setup.looksNew(savedKeys: [], asked: true)),
                ("half answered", Setup.both([.granted, .ask]) == .ask),
                ("half refused", Setup.both([.granted, .denied]) == .denied),
                ("both allowed", Setup.both([.granted, .granted]) == .granted)
            ]
            return checks.map { "\($0.1 ? "PASS" : "FAIL") \($0.0)\n" }.joined()
        case "real": // only reads; never asks
            var players = "no answer after 5 s"
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                let found = ["com.apple.Music", "com.spotify.client", "com.apple.finder"].map { "\($0)=\(Setup.playerState($0, ask: false)?.rawValue ?? "not open")" }
                DispatchQueue.main.async { SelfTest.note("\(found)") }
                done.signal()
            }
            if done.wait(timeout: .now() + 5) == .success { players = "answered, see notes" }
            return "real: calendar=\(Setup.calendarParts.map(\.rawValue)) camera=\(Setup.cameraState.rawValue) players: \(players)\n"
        default: break
        }
        return "setup \(parts.joined(separator: " ")): page=\(setup.map { "\($0.page)" } ?? "-") states=\(setup.map { s in s.items.map { "\($0.rawValue):\(s.state($0).rawValue)" } } ?? []) closed=\(closed) size=\(window?.contentView?.frame.size ?? .zero)\n"
    }
}
