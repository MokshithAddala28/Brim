import AppKit
import AVFoundation

// Timing rules and lock-screen handling adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).

/// Decides when to look while the Mac is locked: once each time the display wakes or someone
/// touches the Mac, but not right after locking, when you're still sitting there.
struct LookGate {
    static let grace: TimeInterval = 5
    /// Never switch the camera off and on faster than this.
    static let pause: TimeInterval = 2
    static let maxRefusals = 5

    private var lockedAt: TimeInterval?
    private var awake = true, wakePending = false
    private var usedInput: TimeInterval = 0
    private var endedAt = -Double.infinity
    private(set) var refusals = 0
    private(set) var isFinished = false

    var hasGivenUp: Bool { refusals >= Self.maxRefusals }

    /// The display often goes to sleep just before the Mac locks, so say whether it's on.
    mutating func locked(at t: TimeInterval, displayOn: Bool) {
        self = LookGate(); lockedAt = t; usedInput = t; awake = displayOn
    }
    mutating func unlocked() { self = LookGate() }
    mutating func displaySlept() { awake = false; wakePending = false }
    mutating func displayWoke() { if !awake { wakePending = true }; awake = true }

    /// `lastInput`: when a key, the mouse or the trackpad was last touched.
    mutating func shouldLook(now: TimeInterval, lastInput: TimeInterval) -> Bool {
        guard let lockedAt, awake, !isFinished, !hasGivenUp, now - endedAt >= Self.pause else { return false }
        guard wakePending || lastInput > max(lockedAt + Self.grace, usedInput) else { return false }
        wakePending = false; usedInput = now
        return true
    }

    mutating func ended(at t: TimeInterval, _ outcome: FacePractice.Outcome?) {
        endedAt = t; usedInput = t
        if outcome == .recognised { isFinished = true }
        if outcome == .stranger || outcome == .photo { refusals += 1 }
    }
}

/// One look at the lock screen: turns the running verdicts into a single outcome.
struct LookResult {
    static let limit: TimeInterval = 20
    /// "Not you" and "a photo" must hold this long, so one bad moment isn't a refusal.
    private static let sure: TimeInterval = 1.5
    private var bad: (verdict: FaceDecision.Verdict, since: TimeInterval)?
    private var sawFace = false
    let start: TimeInterval

    init(start: TimeInterval) { self.start = start }

    mutating func feed(_ v: FaceDecision.Verdict, at t: TimeInterval) -> FacePractice.Outcome? {
        if v != .noFace { sawFace = true }
        if v == .accepted { return .recognised }
        if v == .notYou || v == .fake {
            if bad?.verdict != v { bad = (v, t) }
            if let b = bad, t - b.since >= Self.sure { return v == .fake ? .photo : .stranger }
        } else { bad = nil }
        return expired(at: t)
    }

    func expired(at t: TimeInterval) -> FacePractice.Outcome? {
        t - start >= Self.limit ? (sawFace ? .unsure : .nobody) : nil
    }
}

/// Practice for unlocking: while the Mac is locked, checks the face and shows what it would
/// have done. It can't unlock anything: Brim has no password and contains no code to type one.
final class FacePractice: ObservableObject {
    static let shared = FacePractice()

    enum Outcome: String, Codable { case recognised, stranger, photo, unsure, nobody }

    struct Entry: Codable, Equatable, Identifiable {
        var id = UUID()
        var date: Date
        var outcome: Outcome
        var seconds: Double
        var match: Int?
        var real: Int?
    }

    @Published var isOn = !SelfTest.isActive && UserDefaults.standard.bool(forKey: "facePractice") {
        didSet {
            guard isOn != oldValue else { return }
            if !SelfTest.isActive { UserDefaults.standard.set(isOn, forKey: "facePractice") }
            if isOn { begin() } else { end() }
        }
    }
    /// The latest results, newest first: only the outcome and scores, no pictures.
    @Published private(set) var entries: [Entry] = []
    private static let kept = 20

    private let face = FaceSetup.shared
    private var gate = LookGate()
    private var judge = FaceJudge(alwaysBlink: true)
    private var look: LookResult?
    private var timer: Timer?
    private var observing = false
    private var isLooking: Bool { look != nil }
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private init() {
        guard !SelfTest.isActive, let d = UserDefaults.standard.data(forKey: "facePracticeResults") else { return }
        entries = (try? JSONDecoder().decode([Entry].self, from: d)) ?? []
    }

    /// Called at launch.
    func startIfOn() {
        guard isOn else { return }
        begin()
        // Can't be asked for on the lock screen, so ask now.
        if face.needsPermission { FaceSetupWindowController.shared.show() }
    }

    private func begin() {
        face.refresh()
        face.prepare()
        if !observing {
            observing = true
            let d = DistributedNotificationCenter.default()
            d.addObserver(self, selector: #selector(didLock), name: .init("com.apple.screenIsLocked"), object: nil, suspensionBehavior: .deliverImmediately)
            d.addObserver(self, selector: #selector(didUnlock), name: .init("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .deliverImmediately)
            let w = NSWorkspace.shared.notificationCenter
            for n in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
                w.addObserver(self, selector: #selector(didSleep), name: n, object: nil)
            }
            for n in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
                w.addObserver(self, selector: #selector(didWake), name: n, object: nil)
            }
        }
        if LockState.isLocked { didLock() }
    }

    private func end() {
        stopLooking(nil)
        timer?.invalidate(); timer = nil
        LockNotch.shared.hide()
        if observing {
            observing = false
            DistributedNotificationCenter.default().removeObserver(self)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
        }
    }

    // MARK: Lock and display

    @objc private func didLock() {
        stopLooking(nil)
        gate.locked(at: now, displayOn: !LockState.isDisplayAsleep)
        face.prepare()
        startTicking()
    }

    @objc private func didUnlock() {
        stopLooking(nil)
        timer?.invalidate(); timer = nil
        gate.unlocked()
        LockNotch.shared.hide()
    }

    @objc private func didSleep() {
        gate.displaySlept()
        stopLooking(nil)
        timer?.invalidate(); timer = nil
        LockNotch.shared.hide()
    }

    @objc private func didWake() {
        gate.displayWoke()
        if LockState.isLocked { startTicking() }
    }

    private func startTicking() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        guard LockState.isLocked, !LockState.isDisplayAsleep else { stopLooking(nil); return }
        if let look {
            // Also ends when the camera sends nothing at all.
            if let o = look.expired(at: now) { finish(o) }
            return
        }
        guard gate.shouldLook(now: now, lastInput: now - LockState.secondsSinceInput) else { return }
        guard face.isReadyForLock else {
            LockNotch.shared.show(.notReady, for: 4)
            return
        }
        startLooking()
    }

    // MARK: Looking

    private func startLooking() {
        judge.reset()
        look = LookResult(start: now)
        LockNotch.shared.show(.looking)
        face.camera.start(every: 0, liveness: true, onOutput: { [weak self] in self?.feed($0) },
                          onError: { [weak self] _ in self?.stopLooking(nil); LockNotch.shared.show(.notReady, for: 4) })
    }

    private func feed(_ o: FaceCamera.Output) {
        // Never act on a frame once the Mac is unlocked again.
        guard isLooking, LockState.isLocked, let profile = face.profile else { return }
        let v = judge.feed(o, profile: profile)
        if let outcome = look?.feed(v, at: now) { finish(outcome); return }
        switch v {
        case .blink: LockNotch.shared.show(.blink)
        case .comeCloser: LockNotch.shared.show(.closer)
        default: LockNotch.shared.show(.looking)
        }
    }

    private func finish(_ outcome: Outcome) {
        guard let look else { return }
        add(Entry(date: Date(), outcome: outcome, seconds: now - look.start,
                  match: judge.score.map { Int(max(0, $0) * 100) }, real: judge.realness.map { Int($0 * 100) }))
        stopLooking(outcome)
        LockNotch.shared.show(gate.hasGivenUp ? .gaveUp : .outcome(outcome), for: outcome == .nobody ? 1.5 : 4)
    }

    private func stopLooking(_ outcome: Outcome?) {
        guard isLooking else { return }
        look = nil
        face.camera.stop()
        gate.ended(at: now, outcome)
    }

    // MARK: Results

    func add(_ e: Entry) {
        entries = Array(([e] + entries).prefix(Self.kept))
        save()
    }

    func clear() { entries = []; save() }

    private func save() {
        guard !SelfTest.isActive else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: "facePracticeResults")
    }
}

/// What the lock screen is doing right now.
enum LockState {
    static var isLocked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool ?? false) && (d[kCGSessionOnConsoleKey as String] as? Bool ?? false)
    }

    static var isDisplayAsleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }

    /// Only how long ago something was touched, never what.
    static var secondsSinceInput: TimeInterval {
        [CGEventType.keyDown, .flagsChanged, .leftMouseDown, .mouseMoved, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }
}
