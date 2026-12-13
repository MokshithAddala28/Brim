import AVFoundation
import AppKit
import Combine

/// Runs the "Face Recognition" window: learn a face, then try it out.
/// Early test: nothing here unlocks the Mac, and no password is asked for or stored.
final class FaceSetup: ObservableObject {
    static let shared = FaceSetup()

    enum Mode: Equatable { case idle, learning, testing }

    @Published private(set) var mode: Mode = .idle
    @Published private(set) var hasFace = false
    /// The saved face can't be opened until macOS is allowed to ask (after some updates).
    @Published private(set) var needsPermission = false
    @Published private(set) var message: String?

    // Learning
    @Published private(set) var progress = 0.0
    @Published private(set) var pose: PoseGuide.Pose?
    @Published private(set) var hint: PoseGuide.Hint = .hold
    @Published private(set) var faceVisible = false

    // Testing
    @Published private(set) var verdict: FaceDecision.Verdict = .noFace
    @Published private(set) var score: Float?
    @Published private(set) var bestScore: Float?
    @Published private(set) var secondsToAccept: Double?

    /// The camera only ever runs while the window is open.
    var isWindowOpen: () -> Bool = { false }

    let model = FaceModelStore()
    let camera = FaceCamera()
    private var guide = PoseGuide()
    private var decision = FaceDecision()
    private var profile: FaceProfile?
    private var lastFace = 0.0, firstFace: Double?
    private var timeout: Timer?
    private var bag = Set<AnyCancellable>()

    /// The model needs macOS 14; Brim itself runs on 13.
    static var isSupported: Bool { if #available(macOS 14.0, *) { return true } else { return false } }

    private init() {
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

    func refresh() {
        hasFace = FaceStore.exists
        needsPermission = false
        guard hasFace, profile == nil else { return }
        do { profile = try FaceStore.load(interactive: false) }
        catch FaceKey.Failure.needsPermission { needsPermission = true }
        catch { message = "Your saved face couldn't be opened. Delete it and scan again." }
    }

    /// Lets macOS ask whether Brim may open the saved face.
    func allowAccess() {
        do {
            profile = try FaceStore.load(interactive: true)
            needsPermission = false; message = nil
        } catch { message = "Your saved face couldn't be opened." }
    }

    // MARK: Learning

    func learn() {
        guard mode == .idle, model.state == .ready else { return }
        message = nil
        // Whoever adds a face must prove they own this Mac.
        Owner.confirm("add your face to Brim") { ok in
            guard ok, self.mode == .idle else { return }
            self.withCamera {
                self.guide = PoseGuide()
                self.progress = 0; self.pose = self.guide.pose; self.hint = .hold; self.faceVisible = false
                self.begin(.learning, limit: 120)
            }
        }
    }

    private func learned() {
        let p = FaceProfile(modelID: FaceModelStore.id, created: Date(), vectors: guide.vectors)
        stop()
        do {
            try FaceStore.save(p)
            profile = p; hasFace = true; needsPermission = false
            message = "Your face is saved. Now try it with Test."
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
        decision = FaceDecision(); verdict = .noFace
        score = nil; bestScore = nil; secondsToAccept = nil; firstFace = nil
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
        camera.start(onOutput: { [weak self] in self?.feed($0) },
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
            let s = o.vector.map { PoseGuide.Sample(time: o.time, yaw: f.yaw, pitch: f.pitch, vector: $0) }
            let h = guide.feed(time: o.time, yaw: f.yaw, pitch: f.pitch, sample: s)
            if hint != h { hint = h }
            if pose != guide.pose { pose = guide.pose }
            if progress != guide.progress { progress = guide.progress }
            if guide.pose == nil { learned() }
        case .testing:
            guard verdict != .accepted else { return }
            guard let f = o.face, let profile else {
                // A short gap (a fast head turn) is fine; a longer one starts over.
                if o.time - lastFace > 0.5 { decision.reset(); score = nil; firstFace = nil; if verdict != .noFace { verdict = .noFace } }
                return
            }
            lastFace = o.time
            if firstFace == nil { firstFace = o.time }
            let s = o.vector.map { profile.similarity(to: $0) }
            if let s { score = s; bestScore = max(bestScore ?? -1, s) }
            let v = decision.feed(time: o.time, openness: f.eyeOpenness, proportion: f.points.proportion, score: s)
            if v != verdict { verdict = v }
            if v == .accepted, let t = firstFace { secondsToAccept = o.time - t }
        }
    }

    // MARK: Deleting

    func deleteFace() {
        stop()
        FaceStore.delete()
        profile = nil; hasFace = false; needsPermission = false
        message = "Your face data was deleted."
    }

    func removeModel() {
        stop()
        model.remove()
        camera.unloadModel()
    }

    // MARK: Self-test

    func debugStart(_ m: Mode, profile p: FaceProfile? = nil) {
        mode = m
        if let p { profile = p }
        guide = PoseGuide(); pose = guide.pose; clearTest()
    }
}
