import CoreGraphics
import Foundation

// Adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).

/// The five points the recognition network expects faces to be lined up on (origin bottom left).
struct FacePoints: Equatable {
    var leftEye, rightEye, nose, mouthLeft, mouthRight: CGPoint

    var all: [CGPoint] { [leftEye, rightEye, nose, mouthLeft, mouthRight] }

    /// Eye-to-mouth distance relative to eye distance. Tilting or bending a flat photo
    /// changes it; blinking doesn't.
    var proportion: Double {
        let eyes = CGPoint(x: (leftEye.x + rightEye.x) / 2, y: (leftEye.y + rightEye.y) / 2)
        let mouth = CGPoint(x: (mouthLeft.x + mouthRight.x) / 2, y: (mouthLeft.y + mouthRight.y) / 2)
        let apart = hypot(rightEye.x - leftEye.x, rightEye.y - leftEye.y)
        return apart > 0 ? Double(hypot(eyes.x - mouth.x, eyes.y - mouth.y) / apart) : 0
    }

    /// Where the nose is across and down the face, relative to the eyes and mouth.
    var noseSide: Double { nosePosition.0 }
    var noseDrop: Double { nosePosition.1 }
    private var nosePosition: (Double, Double) {
        let dx = rightEye.x - leftEye.x, dy = rightEye.y - leftEye.y, d2 = dx * dx + dy * dy
        guard d2 > 0 else { return (0, 0) }
        let nx = nose.x - (leftEye.x + rightEye.x) / 2, ny = nose.y - (leftEye.y + rightEye.y) / 2
        return (Double((nx * dx + ny * dy) / d2), Double((nx * dy - ny * dx) / d2))
    }
}

enum FaceAlignment {
    /// The network's input is a square this many pixels wide.
    static let size = 112

    static let template = FacePoints(
        leftEye: CGPoint(x: 38.2946, y: 112 - 51.6963), rightEye: CGPoint(x: 73.5318, y: 112 - 51.5014),
        nose: CGPoint(x: 56.0252, y: 112 - 71.7366),
        mouthLeft: CGPoint(x: 41.5493, y: 112 - 92.3655), mouthRight: CGPoint(x: 70.7299, y: 112 - 92.2041))

    /// Best-fitting rotation, scale and shift from `points` onto the template.
    static func transform(from points: FacePoints) -> CGAffineTransform? {
        let p = points.all, q = template.all
        func mean(_ a: [CGPoint]) -> CGPoint {
            CGPoint(x: a.map(\.x).reduce(0, +) / CGFloat(a.count), y: a.map(\.y).reduce(0, +) / CGFloat(a.count))
        }
        let mp = mean(p), mq = mean(q)
        var dot: CGFloat = 0, cross: CGFloat = 0, norm: CGFloat = 0
        for (s, t) in zip(p, q) {
            let sx = s.x - mp.x, sy = s.y - mp.y, tx = t.x - mq.x, ty = t.y - mq.y
            dot += sx * tx + sy * ty
            cross += sx * ty - sy * tx
            norm += sx * sx + sy * sy
        }
        guard norm > 1e-6 else { return nil }
        let a = dot / norm, b = cross / norm
        return CGAffineTransform(a: a, b: b, c: -b, d: a,
                                 tx: mq.x - (a * mp.x - b * mp.y), ty: mq.y - (b * mp.x + a * mp.y))
    }

    /// Height over width of an eye outline, measured along the line between the eyes.
    static func eyeOpenness(_ outline: [CGPoint], axis: CGVector) -> Double {
        let length = hypot(axis.dx, axis.dy)
        guard length > 0, outline.count >= 4 else { return 0 }
        let ux = axis.dx / length, uy = axis.dy / length
        let along = outline.map { $0.x * ux + $0.y * uy }, across = outline.map { -$0.x * uy + $0.y * ux }
        let width = along.max()! - along.min()!
        return width > 0 ? Double((across.max()! - across.min()!) / width) : 0
    }
}

enum FaceVector {
    static let length = 512

    static func normalised(_ v: [Float]) -> [Float]? {
        let norm = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard v.count == length, norm.isFinite, norm > 1e-6 else { return nil }
        return v.map { $0 / norm }
    }

    /// How alike two faces are, -1...1. Anything malformed scores -1.
    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        let s = zip(a, b).reduce(Float(0)) { $0 + $1.0 * $1.1 }
        return s.isFinite ? s : -1
    }
}

/// Where a face is in the picture and how it's turned. Used to tell a blink from a moving photo.
struct FacePlace {
    var x, y, width, yaw, pitch: Double

    /// True if the face hardly moved, turned or changed size since `o`.
    func isSteady(since o: FacePlace) -> Bool {
        o.width > 0 && abs(width - o.width) <= 0.08 * o.width && hypot(x - o.x, y - o.y) <= 0.12 * o.width
            && abs(yaw - o.yaw) <= 0.2 && abs(pitch - o.pitch) <= 0.2 // the angles are noisy
    }
}

/// Notices eyes going open, closed, open within the time a real blink takes, in a face that
/// holds still meanwhile: a photo being moved or tilted blurs and can look like it blinks.
struct BlinkDetector {
    private var baseline: [Double] = []
    private var closedAt: TimeInterval?
    private var proportionBefore = 0.0
    private var before: FacePlace?
    private var moved = false

    var eyesClosed: Bool { closedAt != nil }

    /// Returns true on the frame in which the eyes have opened again.
    mutating func feed(time: TimeInterval, openness: Double, proportion: Double, place: FacePlace) -> Bool {
        guard baseline.count >= 5 else {
            if openness >= 0.15 { baseline.append(openness); proportionBefore = proportion; before = place }
            return false
        }
        let open = baseline.sorted()[baseline.count / 2]
        if let start = closedAt {
            if time - start > 0.7 { self = BlinkDetector(); return false }
            if let before, !place.isSteady(since: before) { moved = true }
            guard openness >= open * 0.8 else { return false }
            closedAt = nil
            let still = !moved
            moved = false; before = place
            return still && time - start >= 0.03 && abs(proportion - proportionBefore) <= 0.12 * proportionBefore
        }
        if openness < open * 0.55 {
            closedAt = time
            moved = before.map { !place.isSteady(since: $0) } ?? true
        } else if openness >= open * 0.8 {
            baseline.append(openness)
            if baseline.count > 15 { baseline.removeFirst() }
            proportionBefore = proportion; before = place
        }
        return false
    }
}

/// Learns a face from one slow circle of the head, like on an iPhone: first a moment looking
/// straight ahead, then any order of directions until enough of the circle is covered.
struct ScanGuide {
    enum Hint: Equatable { case none, tooFar, unclear }

    struct Sample { let yaw, pitch: Double; let vector: [Float] }

    static let sectors = 8
    static let maxYaw = 0.65
    private static let front = 4, perSector = 2
    /// How far to turn (radians) before a direction counts. Small on purpose.
    private static let yawReach = 0.15, pitchReach = 0.075

    private(set) var vectors: [[Float]] = []
    private(set) var isDone = false
    private var counts = [Int](repeating: 0, count: sectors)
    private var frontYaws: [Double] = [], frontPitches: [Double] = [], frontSides: [Double] = [], frontDrops: [Double] = []
    private var circleStart: TimeInterval?
    private var lastTaken = -Double.infinity
    // Which way Vision's angles point on screen, worked out from where the nose moves.
    private var yawSign = 0.0, pitchSign = 0.0

    var needsFront: Bool { frontYaws.count < Self.front }
    /// Directions done so far, clockwise from the top, as seen in the mirrored preview.
    var covered: [Bool] {
        if isDone { return [Bool](repeating: true, count: Self.sectors) }
        var out = [Bool](repeating: false, count: Self.sectors)
        for (i, n) in counts.enumerated() where n >= Self.perSector {
            let angle = Double(i) / Double(Self.sectors) * 2 * .pi
            out[Self.sector(sin(angle) * (yawSign < 0 ? -1 : 1), cos(angle) * (pitchSign < 0 ? -1 : 1))] = true
        }
        return out
    }

    private static func sector(_ x: Double, _ y: Double) -> Int {
        let turn = atan2(x, y) / (2 * .pi) * Double(sectors)
        return (Int(turn.rounded()) % sectors + sectors) % sectors
    }

    /// Call for every frame with a face in it.
    mutating func feed(time: TimeInterval, points: FacePoints, sample: Sample?) -> Hint {
        guard !isDone else { return .none }
        if let start = circleStart, finished(after: time - start) { isDone = true; return .none }
        guard let s = sample else { return .none }
        if abs(s.yaw) >= Self.maxYaw { return .tooFar }
        guard time - lastTaken >= 0.08 else { return .none }

        // Every new picture must look like the same person as the ones before.
        let sameFace = vectors.isEmpty || (vectors.map { FaceVector.similarity($0, s.vector) }.max() ?? -1) >= 0.4
        if needsFront {
            guard abs(s.yaw) < 0.25 else { return .none }
            if !sameFace { // a bad first picture must not block everything after it
                vectors = []; frontYaws = []; frontPitches = []; frontSides = []; frontDrops = []
            }
            frontYaws.append(s.yaw); frontPitches.append(s.pitch)
            frontSides.append(points.noseSide); frontDrops.append(points.noseDrop)
            take(s, time)
            if !needsFront { circleStart = time }
            return sameFace ? .none : .unclear
        }
        let dy = s.yaw - median(frontYaws), dp = s.pitch - median(frontPitches)
        // The preview is mirrored, so a nose moving right in the picture moves left on screen.
        yawSign -= dy * (points.noseSide - median(frontSides))
        pitchSign -= dp * (points.noseDrop - median(frontDrops))
        let x = dy / Self.yawReach, y = dp / Self.pitchReach
        guard x * x + y * y >= 1 else { return .none }
        let i = Self.sector(x, y)
        guard counts[i] < Self.perSector else { return .none }
        guard sameFace else { return .unclear }
        counts[i] += 1
        take(s, time)
        return .none
    }

    /// Most of the circle is enough, and less after a while, so a scan never gets stuck.
    private func finished(after t: TimeInterval) -> Bool {
        let n = counts.filter { $0 >= Self.perSector }.count
        return n >= 6 || (t > 10 && n >= 4) || (t > 25 && n >= 1)
    }

    private mutating func take(_ s: Sample, _ time: TimeInterval) { vectors.append(s.vector); lastTaken = time }
    private func median(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.sorted()[a.count / 2] }
}

/// Decides whether the person at the camera is the enrolled one, and really there. Needs
/// several matching pictures in a row of one uninterrupted face, plus either a confident
/// "real face" from the photo checks or a blink. Without the photo checks it always needs a blink.
struct FaceDecision {
    /// Minimum similarity. On the LFW photo set no two different people reached 0.37 (measured by FakeID).
    static let threshold: Float = 0.45
    static let needed = 3
    /// How sure the photo check must be, as the middle value of several frames.
    static let surelyReal: Float = 0.9, surelyFake: Float = 0.3
    /// One recent frame below this is enough to want a blink.
    private static let suspicious: Float = 0.5
    private static let realFrames = 5, fakeFrames = 8

    /// A smaller (more distant) face shows too little detail to tell a screen from skin, so it
    /// needs a blink. The face on a phone is small, so it only gets this big held close to the camera.
    static let closeWidth = 180.0
    /// Below this even a blink can't be judged.
    static let minBlinkWidth = 120.0
    /// After anything that looked like a photo, a blink is needed for this long, even if the
    /// face left the picture in between.
    static let suspicionSeconds = 15.0

    enum Verdict: Equatable { case noFace, checking, notYou, blink, comeCloser, fake, accepted }

    var alwaysBlink = true
    private var streak = 0, misses = 0, afterBlink = 0
    private var blinked = false, framed = false
    private var reals: [Float] = []
    private var detector = BlinkDetector()
    private var closeFrames = 0
    private var suspectUntil = -Double.infinity
    /// Whether the person was let in because of a blink.
    private(set) var usedBlink = false

    init(alwaysBlink: Bool = true) { self.alwaysBlink = alwaysBlink }

    /// Starts over for a new face or a new try, but doesn't forget a recent photo.
    mutating func reset(alwaysBlink: Bool? = nil) {
        let until = suspectUntil
        self = FaceDecision(alwaysBlink: alwaysBlink ?? self.alwaysBlink)
        suspectUntil = until
    }

    /// 0 = a photo or screen, 1 = a real face; nil until a few frames were checked.
    var realness: Float? { reals.count >= Self.realFrames ? reals.sorted()[reals.count / 2] : nil }

    /// `real`: the photo check's answer for this frame. `framed`: the face is inside a rectangle, like a phone.
    mutating func feed(time: TimeInterval, openness: Double, proportion: Double, score: Float?,
                       place: FacePlace, real: Float? = nil, framed: Bool = false) -> Verdict {
        // A blink counts as soon as this face has matched once; any mismatch cancels it again.
        if detector.feed(time: time, openness: openness, proportion: proportion, place: place),
           streak >= 1, place.width >= Self.minBlinkWidth { blinked = true; afterBlink = 0 }
        if framed { self.framed = true; suspectUntil = time + Self.suspicionSeconds }
        closeFrames = place.width >= Self.closeWidth ? closeFrames + 1 : 0
        if let real, real.isFinite {
            reals.append(real)
            if reals.count > 12 { reals.removeFirst() }
            if let r = realness, r < Self.suspicious { suspectUntil = time + Self.suspicionSeconds }
        }
        // Half-shut eyes change the score, so pictures taken mid-blink count neither way.
        if let score, !detector.eyesClosed {
            if score >= Self.threshold {
                misses = 0; streak += 1
                if blinked { afterBlink += 1 }
            } else {
                // Maybe someone else now: nothing seen so far may count for them.
                misses += 1; streak = 0; afterBlink = 0; blinked = false; reals = []
            }
        }
        if misses >= Self.needed { return .notYou }
        guard streak >= Self.needed else { return .checking }
        // A clear photo or screen is refused even if it blinks (it may be a video).
        if reals.count >= Self.fakeFrames, let r = realness, r <= Self.surelyFake { return .fake }
        if blinked && afterBlink >= 2 {
            // Where there is a photo check, it has to have had its say first.
            guard reals.isEmpty || reals.count >= Self.fakeFrames else { return .checking }
            usedBlink = true
            return .accepted
        }
        if place.width < Self.minBlinkWidth { return .comeCloser }
        if !alwaysBlink, !self.framed, time >= suspectUntil {
            if let r = realness {
                // Only frames from close by may vouch for a real face.
                if r >= Self.surelyReal, reals.min()! >= Self.suspicious, closeFrames >= reals.count { return .accepted }
            }
            else if !reals.isEmpty { return .checking } // a few more frames will tell
        }
        return .blink
    }
}

/// Feeds camera results to a decision; shared by the test page and the lock-screen practice.
struct FaceJudge {
    private var decision: FaceDecision
    private var lastFace = 0.0
    private(set) var score: Float?
    private(set) var width: Int?
    var realness: Float? { decision.realness }
    var usedBlink: Bool { decision.usedBlink }
    private var verdict = FaceDecision.Verdict.noFace

    init(alwaysBlink: Bool) { decision = FaceDecision(alwaysBlink: alwaysBlink) }

    /// Starts over, but doesn't forget a recent photo.
    mutating func reset(alwaysBlink: Bool? = nil) {
        decision.reset(alwaysBlink: alwaysBlink)
        score = nil; width = nil; verdict = .noFace
    }

    mutating func feed(_ o: FaceCamera.Output, profile: FaceProfile) -> FaceDecision.Verdict {
        guard let f = o.face else {
            // A short gap (a fast head turn) is fine; a longer one starts over.
            if o.time - lastFace > 0.5 { reset() }
            return verdict
        }
        lastFace = o.time
        let s = o.vector.map { profile.similarity(to: $0) }
        if let s { score = s }
        width = Int(f.box.width)
        verdict = decision.feed(time: o.time, openness: f.eyeOpenness, proportion: f.points.proportion, score: s,
                                place: FacePlace(x: Double(f.box.midX), y: Double(f.box.midY), width: Double(f.box.width), yaw: f.yaw, pitch: f.pitch),
                                real: o.real, framed: o.framed)
        return verdict
    }
}
