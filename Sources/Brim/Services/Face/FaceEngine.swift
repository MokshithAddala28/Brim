import CoreImage
import CoreML
import CoreVideo
import Vision

// Adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).

struct SeenFace {
    let points: FacePoints
    let widthInPixels: CGFloat
    /// The more open of the two eyes, so both must close for a blink.
    let eyeOpenness: Double
    let yaw, pitch: Double
    let count: Int
}

/// Finds the largest face in a picture with Apple's Vision framework. One thread at a time.
final class FaceFinder {
    private let sequence = VNSequenceRequestHandler()

    /// The first use of each Vision request loads its own model; do that ahead of time.
    func warmUp(_ buffer: CVPixelBuffer) throws {
        _ = try find(in: buffer)
        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.inputFaceObservations = [VNFaceObservation(boundingBox: CGRect(x: 0.3, y: 0.3, width: 0.3, height: 0.5))]
        landmarks.revision = VNDetectFaceLandmarksRequestRevision3
        landmarks.constellation = .constellation76Points
        try sequence.perform([landmarks], on: buffer)
    }

    func find(in buffer: CVPixelBuffer) throws -> SeenFace? {
        // Only the rectangles request reports the head's angle smoothly.
        let rectangles = VNDetectFaceRectanglesRequest()
        rectangles.revision = VNDetectFaceRectanglesRequestRevision3
        try sequence.perform([rectangles], on: buffer)
        let faces = rectangles.results ?? []
        guard let largest = faces.max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { return nil }

        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.inputFaceObservations = [largest]
        landmarks.revision = VNDetectFaceLandmarksRequestRevision3
        landmarks.constellation = .constellation76Points
        try sequence.perform([landmarks], on: buffer)

        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        guard let face = landmarks.results?.first, let m = face.landmarks,
              let eyeA = m.leftEye?.pointsInImage(imageSize: size), eyeA.count >= 4,
              let eyeB = m.rightEye?.pointsInImage(imageSize: size), eyeB.count >= 4,
              let crest = m.noseCrest?.pointsInImage(imageSize: size), !crest.isEmpty,
              let lips = m.outerLips?.pointsInImage(imageSize: size), lips.count >= 4 else { return nil }

        func centre(_ a: [CGPoint]) -> CGPoint {
            CGPoint(x: a.map(\.x).reduce(0, +) / CGFloat(a.count), y: a.map(\.y).reduce(0, +) / CGFloat(a.count))
        }
        // Order by position in the picture, not by anatomical name.
        var l = centre(eyeA), r = centre(eyeB)
        if l.x > r.x { swap(&l, &r) }
        let axis = CGVector(dx: r.x - l.x, dy: r.y - l.y)
        func along(_ p: CGPoint) -> CGFloat { p.x * axis.dx + p.y * axis.dy }
        func down(_ p: CGPoint) -> CGFloat { p.x * axis.dy - p.y * axis.dx }
        guard let left = lips.min(by: { along($0) < along($1) }), let right = lips.max(by: { along($0) < along($1) }),
              let nose = crest.max(by: { down($0) < down($1) }) else { return nil }

        return SeenFace(points: FacePoints(leftEye: l, rightEye: r, nose: nose, mouthLeft: left, mouthRight: right),
                        widthInPixels: face.boundingBox.width * size.width,
                        eyeOpenness: max(FaceAlignment.eyeOpenness(eyeA, axis: axis), FaceAlignment.eyeOpenness(eyeB, axis: axis)),
                        yaw: largest.yaw?.doubleValue ?? 0, pitch: largest.pitch?.doubleValue ?? 0, count: faces.count)
    }
}

/// Turns a face into 512 numbers that are close together for pictures of the same person.
/// Runs on this Mac only. One thread at a time.
final class FaceReader {
    struct Failure: LocalizedError { var errorDescription: String? { "The face model didn't work on this Mac." } }

    private let model: MLModel
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colours = CGColorSpace(name: CGColorSpace.sRGB)!
    private let target: CVPixelBuffer

    init(modelURL: URL) throws {
        var b: CVPixelBuffer?
        let n = FaceAlignment.size
        CVPixelBufferCreate(nil, n, n, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &b)
        guard let b else { throw Failure() }
        target = b

        func load(_ units: MLComputeUnits) throws -> (MLModel, [Float]) {
            let c = MLModelConfiguration()
            c.computeUnits = units
            let m = try MLModel(contentsOf: modelURL, configuration: c)
            Self.fillTestPattern(b)
            return (m, try Self.predict(m, b))
        }
        // The CPU is always right but slower; use the faster chip only if it agrees with it here.
        let cpu = try load(.cpuOnly)
        #if arch(arm64)
        let fast = MLComputeUnits.cpuAndNeuralEngine
        #else
        let fast = MLComputeUnits.cpuAndGPU
        #endif
        if let other = try? load(fast), FaceVector.similarity(other.1, cpu.1) > 0.995 { model = other.0 } else { model = cpu.0 }
    }

    func read(_ buffer: CVPixelBuffer, _ points: FacePoints) throws -> [Float] {
        guard let t = FaceAlignment.transform(from: points) else { throw Failure() }
        let image = CIImage(cvPixelBuffer: buffer).clampedToExtent().transformed(by: t, highQualityDownsample: true)
        context.render(image, to: target, bounds: CGRect(x: 0, y: 0, width: FaceAlignment.size, height: FaceAlignment.size),
                       colorSpace: colours)
        return try Self.predict(model, target)
    }

    private static func predict(_ model: MLModel, _ buffer: CVPixelBuffer) throws -> [Float] {
        let input = try MLDictionaryFeatureProvider(dictionary: ["face": MLFeatureValue(pixelBuffer: buffer)])
        guard let out = try model.prediction(from: input).featureValue(for: "embedding")?.multiArrayValue,
              let v = FaceVector.normalised((0..<out.count).map { out[$0].floatValue }) else { throw Failure() }
        return v
    }

    private static func fillTestPattern(_ b: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        guard let base = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return }
        let stride = CVPixelBufferGetBytesPerRow(b)
        for y in 0..<FaceAlignment.size {
            for x in 0..<FaceAlignment.size {
                for c in 0..<3 { base[y * stride + x * 4 + c] = UInt8((x * 2 + y * (c + 1) + (x / 14 + y / 14) % 2 * 60) % 256) }
                base[y * stride + x * 4 + 3] = 255
            }
        }
    }
}
