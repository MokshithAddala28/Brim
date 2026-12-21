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

    mutating func ended(at t: TimeInterval, _ outcome: FaceUnlock.Outcome?) {
        endedAt = t; usedInput = t
        if outcome == .recognised { isFinished = true }
        if outcome == .stranger || outcome == .photo { refusals += 1 }
    }

    /// Normally only when the photo check has doubts, but always once a photo or a stranger was
    /// refused during this lock: someone may be trying things.
    func needsBlink(always: Bool) -> Bool { always || refusals > 0 }

    /// The face was right but the Mac is still locked: look again at the next touch.
    mutating func allowRetry(at t: TimeInterval) { isFinished = false; endedAt = t; usedInput = t }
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

    mutating func feed(_ v: FaceDecision.Verdict, at t: TimeInterval) -> FaceUnlock.Outcome? {
        if v != .noFace { sawFace = true }
        if v == .accepted { return .recognised }
        if v == .notYou || v == .fake {
            if bad?.verdict != v { bad = (v, t) }
            if let b = bad, t - b.since >= Self.sure { return v == .fake ? .photo : .stranger }
        } else { bad = nil }
        return expired(at: t)
    }

    func expired(at t: TimeInterval) -> FaceUnlock.Outcome? {
        t - start >= Self.limit ? (sawFace ? .unsure : .nobody) : nil
    }
}

/// Watches for the owner while the Mac is locked. In practice mode it only shows what it would
/// have done; in unlock mode it then types the Mac's password for them.
final class FaceUnlock: ObservableObject {
    static let shared = FaceUnlock()

    enum Mode: String, CaseIterable { case off, practice, unlock }

    enum Outcome: String, Codable { case recognised, stranger, photo, unsure, nobody }

    struct Entry: Codable, Equatable, Identifiable {
        var id = UUID()
        var date: Date
        var outcome: Outcome
        var seconds: Double
        var match: Int?
        var real: Int?
        /// Whether recognising led to an unlock; nil in practice.
        var unlocked: Bool?
        /// Whether Brim had doubts and needed a blink.
        var blinked: Bool?
        /// Why typing stopped, if it did.
        var stopped: String?
    }

    @Published private(set) var mode: Mode = .off
    @Published private(set) var policy = UnlockPolicy()
    /// The latest results, newest first: only the outcome and scores, no pictures.
    @Published private(set) var entries: [Entry] = []
    private static let kept = 20

    /// Looked up when needed: the two refer to each other, so neither may create the other at start.
    private var face: FaceSetup { .shared }
    private var gate = LookGate()
    private var judge = FaceJudge(alwaysBlink: true)
    private var look: LookResult?
    private var timer: Timer?
    private var observing = false
    private var isLooking: Bool { look != nil }
    private var isTyping = false
    /// When this look brought up the password field, and when Brim itself last pressed a key.
    private var field: (shownAt: TimeInterval, lastKeyAt: TimeInterval)?
    private var hint: (message: LockNotch.Message, since: TimeInterval)?
    /// Set from just before typing until we know whether the Mac opened.
    private var awaitingUnlock = false
    /// Changes at each lock and unlock, so late work for an earlier lock is dropped.
    private var lockCount = 0
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private enum Key { static let mode = "faceLockMode", policy = "faceUnlockPolicy", entries = "facePracticeResults" }

    private init() {
        guard !SelfTest.isActive else { return }
        let d = UserDefaults.standard
        mode = d.string(forKey: Key.mode).flatMap(Mode.init) ?? (d.bool(forKey: "facePractice") ? .practice : .off)
        func load<T: Decodable>(_ key: String) -> T? { d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        entries = load(Key.entries) ?? []
        policy = load(Key.policy) ?? UnlockPolicy()
    }

    // MARK: Switching it on and off

    static var mayType: Bool { AXIsProcessTrusted() }

    /// Adds Brim to the list in System Settings and opens it there. You switch it on yourself.
    static func askToType() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    /// There is no saved password, or macOS refused it twice.
    var needsPassword: Bool { policy.needsNewPassword || !Secret.password.exists }

    /// Off or practice. Either way the password is removed.
    func setMode(_ m: Mode) {
        guard m != .unlock, m != mode else { return }
        Secret.password.delete()
        apply(m)
    }

    /// Checks the password with macOS, saves it in the keychain and switches unlocking on.
    /// `done` gets a message if it didn't work.
    func turnOn(password: String, done: @escaping (String?) -> Void) {
        guard face.profile != nil else { done("Scan your face first."); return }
        DispatchQueue.global(qos: .userInitiated).async {
            var problem: String?
            if !MacPassword.isCorrect(password) {
                problem = "That isn't the password for this Mac."
            } else if (try? Secret.password.store(Data(password.utf8))) == nil {
                problem = "The password couldn't be saved in your keychain."
            }
            DispatchQueue.main.async {
                if problem == nil {
                    self.changePolicy { $0.passwordSaved(at: Date()) }
                    self.apply(.unlock)
                }
                done(problem)
            }
        }
    }

    private func apply(_ m: Mode) {
        mode = m
        if !SelfTest.isActive { UserDefaults.standard.set(m.rawValue, forKey: Key.mode) }
        if m == .off { end() } else { begin() }
    }

    private func changePolicy(_ change: (inout UnlockPolicy) -> Void) {
        change(&policy)
        if !SelfTest.isActive { UserDefaults.standard.set(try? JSONEncoder().encode(policy), forKey: Key.policy) }
    }

    /// Called at launch.
    func startIfOn() {
        guard mode != .off else { return }
        begin()
        // Can't be asked for on the lock screen, so ask now.
        if face.needsPermission { FaceSetupWindowController.shared.show() }
    }

    private func begin() {
        guard !SelfTest.isActive else { return }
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
        lockCount += 1
        awaitingUnlock = false
        stopLooking(nil)
        gate.locked(at: now, displayOn: !LockState.isDisplayAsleep)
        face.prepare()
        startTicking()
    }

    @objc private func didUnlock() {
        lockCount += 1
        stopLooking(nil)
        timer?.invalidate(); timer = nil
        gate.unlocked()
        LockNotch.shared.hideWhenDone()
        // Can't be asked for at the lock screen, so ask as soon as you're back.
        face.refresh()
        if face.needsPermission { FaceSetupWindowController.shared.show() }
        if awaitingUnlock {
            awaitingUnlock = false
            changePolicy { $0.unlockedByFace() }
            markLatest(unlocked: true)
        } else if !isTyping { // unclear who it was, so it doesn't count as you
            changePolicy { $0.unlockedByHand(at: Date()) }
        }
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
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        guard LockState.isLocked, !LockState.isDisplayAsleep else { stopLooking(nil); return }
        if let look {
            // Also ends when the camera sends nothing at all.
            if let o = look.expired(at: now) { finish(o) }
            return
        }
        guard !isTyping, !awaitingUnlock, gate.shouldLook(now: now, lastInput: now - LockState.secondsSinceInput) else { return }
        if mode == .unlock {
            // Say why nothing happens instead of staying silent.
            if needsPassword { LockNotch.shared.show(.newPassword, for: 4); return }
            if !policy.isTrusted(at: Date()) { LockNotch.shared.show(.byHand, for: 4); return }
            if !Self.mayType { LockNotch.shared.show(.notReady, for: 4); return }
        }
        guard face.isReadyForLock else { LockNotch.shared.show(.notReady, for: 4); return }
        startLooking()
    }

    // MARK: Looking

    private func startLooking() {
        judge.reset(alwaysBlink: gate.needsBlink(always: face.alwaysBlink))
        hint = nil
        field = nil
        look = LookResult(start: now)
        LockNotch.shared.show(.looking)
        face.camera.start(every: 0, liveness: true, onOutput: { [weak self] in self?.feed($0) },
                          onError: { [weak self] _ in self?.stopLooking(nil); LockNotch.shared.show(.notReady, for: 4) })
    }

    private func feed(_ o: FaceCamera.Output) {
        // Never act on a frame once the Mac is unlocked again.
        guard isLooking, LockState.isLocked, let profile = face.profile else { return }
        let v = judge.feed(o, profile: profile)
        if let s = judge.score, s >= FaceDecision.threshold { prepareField() }
        if let outcome = look?.feed(v, at: now) { finish(outcome); return }
        switch v {
        case .blink: suggest(.blink)
        case .comeCloser: suggest(.closer)
        default: suggest(.looking)
        }
    }

    /// Only changes the notch once something has been true for a moment, so it never flickers.
    /// The photo check is often sure a moment later, so a blink is asked for only if it isn't.
    private func suggest(_ m: LockNotch.Message) {
        if hint?.message != m { hint = (m, now) }
        if let hint, now - hint.since >= (m == .closer ? 0.3 : 0.8) { LockNotch.shared.show(m) }
    }

    private func finish(_ outcome: Outcome) {
        guard let look else { return }
        let unlocking = outcome == .recognised && mode == .unlock
        add(Entry(date: Date(), outcome: outcome, seconds: now - look.start,
                  match: judge.score.map { Int(max(0, $0) * 100) }, real: judge.realness.map { Int($0 * 100) },
                  unlocked: unlocking ? false : nil, blinked: outcome == .recognised ? judge.usedBlink : nil))
        stopLooking(outcome)
        if unlocking { LockNotch.shared.show(.unlocking); unlock(); return }
        if outcome == .nobody { LockNotch.shared.hide(); return }
        let practice = mode == .practice
        LockNotch.shared.show(gate.hasGivenUp ? .gaveUp(practice: practice) : .outcome(outcome, practice: practice), for: 3)
    }

    private func stopLooking(_ outcome: Outcome?) {
        guard isLooking else { return }
        look = nil
        face.camera.stop()
        gate.ended(at: now, outcome)
    }

    // MARK: Unlocking

    /// Someone typed in the last moment; Brim's own key doesn't count.
    private static func isSomeoneTyping(since own: TimeInterval?) -> Bool {
        isSomeoneTyping(lastKey: LockState.secondsSinceKey, ownKey: own.map { ProcessInfo.processInfo.systemUptime - $0 })
    }

    /// Both in seconds ago.
    static func isSomeoneTyping(lastKey: TimeInterval, ownKey: TimeInterval?) -> Bool {
        lastKey < 0.8 && (ownKey.map { lastKey < $0 - 0.05 } ?? true)
    }

    /// Brings up the password field as soon as the face first matches, so there's no wait once
    /// Brim is sure. The password itself isn't touched until then.
    private func prepareField() {
        guard mode == .unlock, field == nil, policy.wrongPasswords == 0, policy.mayUnlock(at: Date()),
              !Self.isSomeoneTyping(since: nil), let typer = PasswordTyper.real(), typer.showField() else { return }
        let shown = now
        field = (shown, shown)
        // If Brim isn't sure after all, don't leave a space in front of what you type yourself.
        DispatchQueue.main.asyncAfter(deadline: .now() + PasswordTyper.fieldDelay) {
            guard self.isLooking, self.field?.lastKeyAt == shown, !Self.isSomeoneTyping(since: shown) else { return }
            typer.clear()
            self.field?.lastKeyAt = self.now
        }
    }

    private func unlock() {
        guard !isTyping, policy.mayUnlock(at: Date()), let typer = PasswordTyper.real() else {
            markLatest(stopped: "failed")
            LockNotch.shared.show(.typeIt, for: 4)
            return
        }
        isTyping = true
        let mine = lockCount, field = self.field, careful = policy.wrongPasswords > 0
        DispatchQueue.global(qos: .userInteractive).async {
            // Never mix with someone typing the password themselves.
            let end = Date().addingTimeInterval(4)
            while Self.isSomeoneTyping(since: field?.lastKeyAt), Date() < end { usleep(20_000) }
            var outcome = PasswordTyper.Outcome.failed
            var refused = false
            // The password is read only now, and only for as long as it takes to type it.
            if !Self.isSomeoneTyping(since: field?.lastKeyAt), LockState.isLocked, !LockState.isDisplayAsleep {
                if let d = try? Secret.password.read(interactive: false), let password = String(data: d, encoding: .utf8) {
                    outcome = typer.type(password, fieldAge: field.map { ProcessInfo.processInfo.systemUptime - $0.shownAt }, careful: careful)
                } else { refused = true }
            }
            DispatchQueue.main.async {
                self.isTyping = false
                guard self.lockCount == mine else { return } // already unlocked
                guard outcome == .typed else {
                    self.markLatest(stopped: refused ? "needsPermission" : "\(outcome)")
                    if refused { self.face.refresh() }
                    self.gate.allowRetry(at: self.now)
                    LockNotch.shared.show(.typeIt, for: 4)
                    return
                }
                self.awaitingUnlock = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.checkStillLocked(mine) }
            }
        }
    }

    /// Typed, but the Mac didn't open: the saved password is probably out of date.
    private func checkStillLocked(_ mine: Int) {
        guard lockCount == mine, awaitingUnlock, LockState.isLocked else { return }
        awaitingUnlock = false
        changePolicy { $0.passwordRefused() }
        markLatest(stopped: "passwordRefused")
        gate.allowRetry(at: now)
        LockNotch.shared.show(policy.needsNewPassword ? .newPassword : .typeIt, for: 4)
    }

    // MARK: Results

    func add(_ e: Entry) {
        entries = Array(([e] + entries).prefix(Self.kept))
        save()
    }

    private func markLatest(unlocked: Bool = false, stopped: String? = nil) {
        guard let first = entries.first, first.outcome == .recognised, first.unlocked != nil else { return }
        entries[0].unlocked = unlocked
        entries[0].stopped = stopped
        save()
    }

    func clear() { entries = []; save() }

    private func save() {
        guard !SelfTest.isActive else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: Key.entries)
    }

    /// Self-test only: shows a mode without switching anything on.
    func debugShow(_ m: Mode, _ p: UnlockPolicy = UnlockPolicy()) { if SelfTest.isActive { mode = m; policy = p } }
}

/// What the lock screen is doing right now.
enum LockState {
    static var isLocked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool ?? false) && (d[kCGSessionOnConsoleKey as String] as? Bool ?? false)
    }

    static var isDisplayAsleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }

    static var secondsSinceKey: TimeInterval { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) }

    /// Only how long ago something was touched, never what.
    static var secondsSinceInput: TimeInterval {
        [CGEventType.keyDown, .flagsChanged, .leftMouseDown, .mouseMoved, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }
}
