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

/// Notices eyes going open, closed, open within the time a real blink takes.
struct BlinkDetector {
    private var baseline: [Double] = []
    private var closedAt: TimeInterval?
    private var proportionBefore = 0.0

    /// Returns true on the frame in which the eyes have opened again.
    mutating func feed(time: TimeInterval, openness: Double, proportion: Double) -> Bool {
        guard baseline.count >= 5 else {
            if openness >= 0.15 { baseline.append(openness); proportionBefore = proportion }
            return false
        }
        let open = baseline.sorted()[baseline.count / 2]
        if let start = closedAt {
            if time - start > 0.7 { self = BlinkDetector(); return false }
            guard openness >= open * 0.8 else { return false }
            closedAt = nil
            return time - start >= 0.03 && abs(proportion - proportionBefore) <= 0.12 * proportionBefore
        }
        if openness < open * 0.6 {
            closedAt = time
        } else if openness >= open * 0.8 {
            baseline.append(openness)
            if baseline.count > 15 { baseline.removeFirst() }
            proportionBefore = proportion
        }
        return false
    }
}

/// Walks through the head positions while a face is being learned. Only looking straight
/// ahead is required; a position that can't be reached is skipped after a while.
struct PoseGuide {
    enum Pose: CaseIterable { case front, side, otherSide, upDown, otherUpDown }
    enum Hint: Equatable { case hold, further, tooFar, unclear }

    struct Sample { let time, yaw, pitch: Double; let vector: [Float] }

    static let perPose = 4
    static let maxYaw = 0.65
    private static let timeout: TimeInterval = 12

    private(set) var vectors: [[Float]] = []
    private var index = 0, inPose = 0
    private var poseStart: TimeInterval?
    private var lastTaken = -Double.infinity
    private var frontYaws: [Double] = [], frontPitches: [Double] = []
    private var yawSide = 0.0, pitchSide = 0.0

    var pose: Pose? { index < Pose.allCases.count ? Pose.allCases[index] : nil }
    var progress: Double { (Double(index) + Double(inPose) / Double(Self.perPose)) / Double(Pose.allCases.count) }

    /// `yaw`/`pitch` are live; `sample` may come from a slightly older frame.
    mutating func feed(time: TimeInterval, yaw: Double, pitch: Double, sample: Sample?) -> Hint {
        guard let pose else { return .hold }
        let start = poseStart ?? time
        poseStart = start
        if pose != .front, time - start > Self.timeout { next(); return .hold }
        let live: Hint = abs(yaw) >= Self.maxYaw ? .tooFar : fits(pose, yaw, pitch) ? .hold : .further
        guard let s = sample, s.time >= start, s.time - lastTaken >= 0.2,
              abs(s.yaw) < Self.maxYaw, fits(pose, s.yaw, s.pitch) else { return live }
        var hint = Hint.hold
        // Every new picture must look like the same person as the ones before.
        if !vectors.isEmpty, (vectors.map { FaceVector.similarity($0, s.vector) }.max() ?? -1) < 0.4 {
            guard pose == .front else { return .unclear }
            // A bad first picture must not block everything after it: start over.
            vectors = []; inPose = 0; frontYaws = []; frontPitches = []
            hint = .unclear
        }
        vectors.append(s.vector)
        lastTaken = s.time
        inPose += 1
        switch pose {
        case .front: frontYaws.append(s.yaw); frontPitches.append(s.pitch)
        case .side, .otherSide: if yawSide == 0 { yawSide = s.yaw - median(frontYaws) }
        case .upDown, .otherUpDown: if pitchSide == 0 { pitchSide = s.pitch - median(frontPitches) }
        }
        if inPose == Self.perPose { next() }
        return hint
    }

    private mutating func next() { index += 1; inPose = 0; poseStart = nil }
    private func median(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.sorted()[a.count / 2] }

    private func fits(_ pose: Pose, _ yaw: Double, _ pitch: Double) -> Bool {
        let y = yaw - median(frontYaws), p = pitch - median(frontPitches)
        switch pose {
        case .front: return abs(yaw) < 0.2
        case .side: return abs(y) > 0.18
        case .otherSide: return abs(y) > 0.18 && y * yawSide <= 0
        case .upDown: return abs(p) > 0.09 && abs(y) < 0.3
        case .otherUpDown: return abs(p) > 0.09 && abs(y) < 0.3 && p * pitchSide <= 0
        }
    }
}

/// Decides whether the person at the camera is the enrolled one: several matching pictures
/// in a row of one uninterrupted face, a blink, then another match.
struct FaceDecision {
    /// Minimum similarity. On the LFW photo set no two different people reached 0.37 (measured by FakeID).
    static let threshold: Float = 0.45
    static let needed = 3

    enum Verdict: Equatable { case noFace, checking, notYou, blink, accepted }

    private var streak = 0, misses = 0, afterBlink = 0
    private(set) var blinked = false
    private var detector = BlinkDetector()
    private(set) var lastScore: Float?

    mutating func reset() { self = FaceDecision() }

    mutating func feed(time: TimeInterval, openness: Double, proportion: Double, score: Float?) -> Verdict {
        if detector.feed(time: time, openness: openness, proportion: proportion), streak >= Self.needed { blinked = true }
        if let score {
            lastScore = score
            if score >= Self.threshold {
                misses = 0; streak += 1
                if blinked { afterBlink += 1 }
            } else {
                misses += 1; streak = 0; afterBlink = 0; blinked = false
            }
        }
        if blinked && afterBlink >= 2 { return .accepted }
        if misses >= Self.needed { return .notYou }
        return streak >= Self.needed ? .blink : .checking
    }
}
