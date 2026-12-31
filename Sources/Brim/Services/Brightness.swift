import AppKit

/// Says when someone changes the built-in screen's brightness. macOS has no public way to hear about it, so this
/// uses the system's own display service, looked up while running: without it, there's simply no pop-up.
final class BrightnessMonitor {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Register = @convention(c) (CGDirectDisplayID, CGDirectDisplayID, CFNotificationCallback) -> Int32

    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static func find<T>(_ name: String, as _: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: T.self) }
    }
    private static let get = find("DisplayServicesGetBrightness", as: Get.self)

    /// The callback is a plain C function and can't carry a reference.
    private static weak var current: BrightnessMonitor?

    private let changed: (Double) -> Void
    private var watch = BrightnessWatch()
    private var listeningTo: Set<CGDirectDisplayID> = []

    init(_ changed: @escaping (Double) -> Void) {
        self.changed = changed
        Self.current = self
        listen()
        // The lid was opened, or a screen came or went.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.listen() }
    }

    private static var builtIn: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return nil }
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func level() -> Double? {
        var v: Float = 0
        guard let id = builtIn, let get, get(id, &v) == 0 else { return nil }
        return Double(v)
    }

    private func listen() {
        guard let id = Self.builtIn, !listeningTo.contains(id), let level = Self.level(),
              let register = Self.find("DisplayServicesRegisterForBrightnessChangeNotifications", as: Register.self) else { return }
        listeningTo.insert(id)
        watch.start(at: level)
        // Can arrive on any thread. What it says isn't used: the level is read afresh.
        _ = register(id, id) { _, _, _, _, _ in
            DispatchQueue.main.async { BrightnessMonitor.current?.read() }
        }
    }

    private func read() {
        guard let level = Self.level() else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if watch.changed(to: level, at: ProcessInfo.processInfo.systemUptime, idle: idle) { changed(level) }
    }
}

/// Tells someone pressing the brightness keys from the Mac following the light in the room, or dimming when nobody's there.
struct BrightnessWatch {
    private var last = 0.0
    private var recent: [(time: Double, level: Double)] = []
    private var shownUntil = 0.0
    /// The level before the Mac dimmed by itself, and when someone came back.
    private var dimmedFrom: Double?
    private var cameBack: Double?

    mutating func start(at level: Double) { last = level; recent = [] }

    /// True if this change deserves a pop-up. `idle`: seconds since the last key, click or move.
    mutating func changed(to level: Double, at t: Double, idle: Double) -> Bool {
        let before = last
        last = level
        recent.removeAll { t - $0.time > 0.35 }
        if recent.isEmpty { recent = [(t, before)] }
        recent.append((t, level))
        if idle > 1.5 {
            if dimmedFrom == nil { dimmedFrom = before }
            cameBack = nil
            return false
        }
        if let from = dimmedFrom {
            // Going back up to where it was isn't anyone's doing either.
            let since = cameBack ?? t
            cameBack = since
            if t - since < 1, level <= from + 0.02 { return false }
            dimmedFrom = nil; cameBack = nil
        }
        // A key moves it a sixteenth at once; the light in the room moves it slowly.
        if t < shownUntil || abs(level - recent[0].level) >= 0.045 {
            shownUntil = t + 1
            return true
        }
        return false
    }
}
