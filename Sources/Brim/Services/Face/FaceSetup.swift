import AVFoundation
import AppKit
import Combine

/// Runs the "Face Unlock" window: learn a face, then try it out. Unlocking is in `FaceUnlock`.
final class FaceSetup: ObservableObject {
    static let shared = FaceSetup()

    enum Mode: Equatable { case idle, learning, testing }

    @Published private(set) var mode: Mode = .idle
    @Published private(set) var hasFace = false
    /// The saved face can't be opened until macOS is allowed to ask (after some updates).
    @Published private(set) var needsPermission = false
    @Published private(set) var message: String?

    // Learning
    @Published private(set) var covered: [Bool] = []
    @Published private(set) var needsFront = true
    @Published private(set) var hint: ScanGuide.Hint = .none
    @Published private(set) var faceVisible = false

    // Testing
    @Published private(set) var verdict: FaceDecision.Verdict = .noFace
    @Published private(set) var score: Float?
    /// Where the time went, from pressing Test (or Try Again) to "It's you".
    struct Timing: Equatable { var camera = 0.0, recognised = 0.0, total = 0.0 }
    @Published private(set) var timing: Timing?
    /// 0 = looks like a photo or screen, 1 = looks real.
    @Published private(set) var realness: Float?
    /// How large the face is in the picture, in pixels: smaller means further away.
    @Published private(set) var faceWidth: Int?
    @Published private(set) var usedBlink = false
    /// Otherwise a blink is needed only when the photo checks aren't sure.
    @Published var alwaysBlink = FaceSetup.savedBlink {
        didSet {
            if !SelfTest.isActive { UserDefaults.standard.set(alwaysBlink, forKey: "faceAlwaysBlink") }
            testAgain()
        }
    }
    private static var savedBlink: Bool { UserDefaults.standard.bool(forKey: "faceAlwaysBlink") }

    /// The camera only ever runs while the window is open.
    var isWindowOpen: () -> Bool = { false }

    let model = FaceModelStore()
    let camera = FaceCamera()
    private var guide = ScanGuide()
    private var judge = FaceJudge(alwaysBlink: true)
    private(set) var profile: FaceProfile?
    private var started = 0.0, sawCamera: Double?, matched: Double?
    private var timeout: Timer?
    private var bag = Set<AnyCancellable>()

    /// The model needs macOS 14; Brim itself runs on 13.
    static var isSupported: Bool { if #available(macOS 14.0, *) { return true } else { return false } }

    private init() {
        model.$state.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] s in
            if s == .ready, self?.isWindowOpen() == true { self?.prepare() }
        }.store(in: &bag)
        model.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        let w = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            w.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.stop() }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.stop()
        }
        refresh()
    }

    /// Called when the window opens, so nothing has to load once you press a button.
    func prepare() { if model.state == .ready, FaceSetup.isSupported, !SelfTest.isActive { camera.prepare() } }

    /// Everything looking at the lock screen needs is there without asking anyone anything.
    var isReadyForLock: Bool {
        profile != nil && !needsPermission && model.state == .ready && FaceSetup.isSupported && mode == .idle
            && AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }

    /// Asks for the camera first if needed.
    func setPractice() {
        guard profile != nil else { return }
        withCamera { FaceUnlock.shared.setMode(.practice) }
    }

    func refresh() {
        hasFace = FaceStore.exists
        needsPermission = false
        guard hasFace else { return }
        // Asked each time, even with the face already loaded: both are needed again after a restart.
        needsPermission = (Secret.faceKey.exists && !Secret.faceKey.isReadable)
            || (FaceUnlock.shared.mode == .unlock && Secret.password.exists && !Secret.password.isReadable)
        guard profile == nil else { return }
        do { profile = try FaceStore.load(interactive: false) }
        catch Secret.Failure.needsPermission { needsPermission = true }
        catch { message = "Your saved face couldn't be opened. Delete it and scan again." }
    }

    /// Lets macOS ask whether Brim may open the saved face.
    func allowAccess() {
        do {
            try Secret.faceKey.claim()
            if FaceUnlock.shared.mode == .unlock { try Secret.password.claim() }
            profile = try FaceStore.load(interactive: false)
            needsPermission = false; message = nil
        } catch {
            refresh()
            message = "macOS didn't let Brim open what it saved. Click Allow… and accept both requests."
        }
    }

    // MARK: Learning

    func learn() {
        guard mode == .idle, model.state == .ready else { return }
        message = nil
        // Whoever adds a face must prove they own this Mac.
        Owner.confirm("add your face to Brim") { ok in
            guard ok, self.mode == .idle else { return }
            self.withCamera {
                self.clearScan()
                self.begin(.learning, limit: 120)
            }
        }
    }

    private func clearScan() {
        guide = ScanGuide()
        covered = guide.covered; needsFront = true; hint = .none; faceVisible = false
    }

    private func learned() {
        let p = FaceProfile(modelID: FaceModelStore.id, created: Date(), vectors: guide.vectors)
        stop()
        do {
            try FaceStore.save(p)
            profile = p; hasFace = true; needsPermission = false
            message = "Your face is saved. Now try it with Test."
            // Your eyes may be anywhere at the end of the circle, so say it's done.
            if !SelfTest.isActive { NSSound(named: "Glass")?.play() }
        } catch {
            FaceStore.delete()
            profile = nil; hasFace = false
            message = "Couldn't save your face (\(error.localizedDescription))."
        }
    }

    // MARK: Testing

    func test() {
        guard mode == .idle, model.state == .ready, profile != nil else { return }
        message = nil
        withCamera { self.clearTest(); self.begin(.testing, limit: 90) }
    }

    /// Start the running test over.
    func testAgain() { if mode == .testing { clearTest(); restartTimeout(90) } }

    private func clearTest() {
        judge.reset(alwaysBlink: alwaysBlink); verdict = .noFace
        score = nil; timing = nil; realness = nil; faceWidth = nil; usedBlink = false
        started = CACurrentMediaTime(); sawCamera = nil; matched = nil
    }

    // MARK: Camera

    private func withCamera(_ go: @escaping () -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: go()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { ok ? go() : (self.message = "Brim isn't allowed to use the camera.") }
            }
        default:
            message = "Turn on Brim under Camera in Privacy & Security."
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") { NSWorkspace.shared.open(u) }
        }
    }

    private func begin(_ m: Mode, limit: TimeInterval) {
        // The window may have been closed while macOS was asking for Touch ID or the camera.
        guard mode == .idle, isWindowOpen() else { return }
        mode = m
        restartTimeout(limit)
        camera.start(every: m == .learning ? 0.08 : 0, liveness: m == .testing, onOutput: { [weak self] in self?.feed($0) },
                     onError: { [weak self] in self?.stop(); self?.message = $0 })
    }

    private func restartTimeout(_ s: TimeInterval) {
        timeout?.invalidate()
        timeout = Timer.scheduledTimer(withTimeInterval: s, repeats: false) { [weak self] _ in
            self?.stop(); self?.message = "Stopped, so the camera doesn't stay on."
        }
    }

    func stop() {
        guard mode != .idle else { return }
        timeout?.invalidate(); timeout = nil
        camera.stop()
        mode = .idle
    }

    func feed(_ o: FaceCamera.Output) {
        switch mode {
        case .idle: return
        case .learning:
            let seen = o.face != nil
            if faceVisible != seen { faceVisible = seen }
            guard let f = o.face else { return }
            // Two people in view: don't guess whose face to learn.
            guard f.count == 1 else { hint = .unclear; return }
            let s = o.vector.map { ScanGuide.Sample(yaw: f.yaw, pitch: f.pitch, vector: $0) }
            let h = guide.feed(time: o.time, points: f.points, sample: s)
            if hint != h { hint = h }
            if needsFront != guide.needsFront { needsFront = guide.needsFront }
            if covered != guide.covered { covered = guide.covered }
            if guide.isDone { learned() }
        case .testing:
            guard verdict != .accepted else { return }
            let now = CACurrentMediaTime()
            if sawCamera == nil { sawCamera = now }
            guard let profile else { return }
            let v = judge.feed(o, profile: profile)
            score = judge.score; realness = judge.realness; faceWidth = judge.width; usedBlink = judge.usedBlink
            if v == .noFace { matched = nil }
            if v != verdict { verdict = v }
            if v == .blink || v == .fake || v == .accepted, matched == nil { matched = now }
            if v == .accepted, let camera = sawCamera, let matched {
                timing = Timing(camera: camera - started, recognised: matched - camera, total: now - started)
            }
        }
    }

    // MARK: Deleting

    func deleteFace() {
        stop()
        FaceUnlock.shared.setMode(.off)
        FaceUnlock.shared.clear()
        FaceStore.delete()
        profile = nil; hasFace = false; needsPermission = false
        message = "Your face data was deleted."
    }

    func removeModel() {
        stop()
        FaceUnlock.shared.setMode(.off)
        model.remove()
        camera.unloadModel()
    }

    // MARK: Self-test

    func debugReady() { mode = .idle; hasFace = true; needsPermission = false; message = nil }

    func debugStart(_ m: Mode, profile p: FaceProfile? = nil) {
        mode = m
        if let p { profile = p }
        clearScan(); clearTest()
    }
}
