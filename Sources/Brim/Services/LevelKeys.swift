import AppKit

/// The volume, mute and brightness keys, answered by Brim instead of macOS. That's the only way to have just one
/// display: macOS shows its own for every key it gets. It needs the Accessibility permission.
///
/// Brim shows a level only for a key it answered itself. Whatever it can't do is left to macOS, with macOS's display:
/// so there's always exactly one.
final class LevelKeys: ObservableObject {
    static let shared = LevelKeys()

    enum Key: Int { case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7
        var isBrightness: Bool { self == .brightnessUp || self == .brightnessDown }
        var isUp: Bool { self == .volumeUp || self == .brightnessUp }
    }

    struct Press: Equatable { var key: Key; var isDown: Bool; var isRepeat: Bool }

    /// The real Mac, or a pretend one in tests.
    struct Mac {
        var isLocked: () -> Bool
        var output: () -> AudioDevices.Side
        var setVolume: (Double) -> Void
        var toggleMute: () -> Void
        /// nil: no built-in screen, or the pointer is on another one that macOS can dim.
        var brightness: () -> Double?
        var setBrightness: (Double) -> Bool
        var click: (_ shift: Bool) -> Void
    }

    /// Whether Brim is answering the keys. If not, macOS is.
    @Published private(set) var isOn = false
    @Published private(set) var isAllowed = AXIsProcessTrusted()

    var mac: Mac?
    /// What to show. `atEnd`: it's as far as the key goes.
    var show: (_ p: Popups.Popup, _ atEnd: Bool) -> Void = { _, _ in }

    private var wanted = false
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// Keys whose press Brim answered: letting go of them isn't macOS's business either.
    private var held: Set<Key> = []
    /// Where a level is heading. Some headphones take a moment to say they've changed.
    private var aim: [Bool: (level: Double, on: String, at: Date)] = [:]

    private init() {
        // Sent when a switch under Accessibility is flipped, a moment before it counts.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.recheck() }
        }
    }

    func want(_ on: Bool) { wanted = on; recheck() }

    /// Adds Brim to the list in System Settings and opens it there. You switch it on yourself.
    func ask() { if !SelfTest.isActive { FaceUnlock.askToType() } }

    func recheck() {
        let ok = AXIsProcessTrusted()
        if ok != isAllowed { isAllowed = ok }
        if wanted && ok && !SelfTest.isActive { start() } else { stop() }
    }

    // MARK: Hearing the keys

    /// Only hears the special keys, never what's typed.
    func start() {
        guard tap == nil else { return }
        let only = CGEventMask(1) << CGEventMask(NSEvent.EventType.systemDefined.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: only,
                                        callback: { _, type, event, _ in LevelKeys.shared.heard(type, event) ? nil : Unmanaged.passUnretained(event) },
                                        userInfo: nil) else { return }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        isOn = true
    }

    func stop() {
        guard let t = tap else { return }
        CGEvent.tapEnable(tap: t, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMachPortInvalidate(t)
        tap = nil; source = nil; held = []
        isOn = false
    }

    private func heard(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS switches it off if Brim was ever slow, or isn't allowed any more.
            if AXIsProcessTrusted(), let tap { CGEvent.tapEnable(tap: tap, enable: true) } else { DispatchQueue.main.async { self.recheck() } }
            return false
        }
        guard let e = NSEvent(cgEvent: event), e.type == .systemDefined, e.subtype.rawValue == 8, let p = Self.read(e.data1) else { return false }
        return answer(p, e.modifierFlags)
    }

    static func read(_ data: Int) -> Press? {
        guard let key = Key(rawValue: (data >> 16) & 0xFFFF) else { return nil }
        let state = (data >> 8) & 0xFF
        guard state == 0xA || state == 0xB else { return nil }
        return Press(key: key, isDown: state == 0xA, isRepeat: data & 1 == 1)
    }

    // MARK: Answering them

    /// True if that's done; false leaves the key to macOS.
    func answer(_ p: Press, _ flags: NSEvent.ModifierFlags = []) -> Bool {
        guard p.isDown else { return held.remove(p.key) != nil }
        let done = act(p, flags.intersection([.shift, .option, .command, .control]))
        if done { held.insert(p.key) } else { held.remove(p.key) }
        return done
    }

    private func act(_ p: Press, _ flags: NSEvent.ModifierFlags) -> Bool {
        // Option alone opens System Settings, Command mirrors the screens: those stay macOS's.
        guard let mac, flags.isSubset(of: [.shift, .option]), flags != .option, !mac.isLocked() else { return false }
        let fine = flags == [.shift, .option]
        if p.key.isBrightness {
            guard let now = mac.brightness() else { return false }
            let to = next(from: now, p.key, fine, on: "screen")
            guard mac.setBrightness(to.level) else { return false }
            show(Popups.brightness(to.level), to.atEnd)
            return true
        }
        let out = mac.output()
        guard let device = out.current, let v = out.volume, out.canMute || p.key != .mute else { return false }
        if p.key == .mute {
            guard !p.isRepeat else { return true }
            mac.toggleMute()
            show(Popups.volume(Double(v), muted: !out.muted, on: device), false)
            return true
        }
        let to = next(from: Double(v), p.key, fine, on: device.uid)
        mac.setVolume(to.level)
        show(Popups.volume(to.level, muted: false, on: device), to.atEnd)
        mac.click(flags == .shift)
        return true
    }

    private func next(from now: Double, _ key: Key, _ fine: Bool, on name: String) -> (level: Double, atEnd: Bool) {
        var from = now
        if let a = aim[key.isBrightness], a.on == name, Date().timeIntervalSince(a.at) < 0.4 { from = a.level }
        let to = Self.step(from, up: key.isUp, fine: fine)
        aim[key.isBrightness] = (to, name, Date())
        return (to, to == (key.isUp ? 1 : 0))
    }

    /// Sixteen steps from nothing to full, as on any Mac, or quarters of those. In between two, it goes to the nearest one that way.
    static func step(_ level: Double, up: Bool, fine: Bool = false) -> Double {
        let n = fine ? 64.0 : 16, at = level * n
        return min(1, max(0, (up ? floor(at + 0.01) + 1 : ceil(at - 0.01) - 1) / n))
    }
}

extension LevelKeys.Mac {
    static func real(_ audio: AudioDevices) -> Self {
        let sound = NSSound(contentsOfFile: "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff", byReference: true)
        return .init(isLocked: { LockState.isLocked }, output: { audio.output }, setVolume: { audio.setVolume(Float($0), .output) },
                     toggleMute: { audio.toggleMute(.output) }, brightness: { Brightness.level }, setBrightness: Brightness.set,
                     click: { shift in
                         // "Play feedback when volume is changed" in System Settings; Shift does the opposite.
                         guard UserDefaults.standard.bool(forKey: "com.apple.sound.beep.feedback") != shift else { return }
                         sound?.stop(); sound?.play()
                     })
    }
}

/// The built-in screen's brightness. macOS has no public way to change it, so this uses the system's own display
/// service, looked up while running: without it, the brightness keys simply stay macOS's.
enum Brightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias Can = @convention(c) (CGDirectDisplayID) -> Bool

    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static func find<T>(_ name: String, as _: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: T.self) }
    }
    private static let get = find("DisplayServicesGetBrightness", as: Get.self)
    private static let put = find("DisplayServicesSetBrightness", as: Set.self)
    private static let can = find("DisplayServicesCanChangeBrightness", as: Can.self)

    private static var builtIn: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return nil }
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsAsleep($0) == 0 }
    }

    /// nil if the keys aren't about the built-in screen: they go for the screen the pointer is on, if it can be dimmed.
    static var level: Double? {
        guard let id = builtIn, let get else { return nil }
        var under = CGDirectDisplayID(0), n: UInt32 = 0, v: Float = 0
        if let at = CGEvent(source: nil)?.location, CGGetDisplaysWithPoint(at, 1, &under, &n) == .success, n > 0, under != id, can?(under) == true { return nil }
        return get(id, &v) == 0 ? Double(v) : nil
    }

    static func set(_ level: Double) -> Bool {
        guard let id = builtIn, let put else { return false }
        return put(id, Float(level)) == 0
    }
}
