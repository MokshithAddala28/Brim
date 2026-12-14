import AVFoundation

/// Camera + face finder + face reader. The camera is open only between start() and stop().
/// Frames are looked at in memory and dropped; a frame that arrives while the previous one
/// is still being worked on is skipped, so nothing ever queues up.
final class FaceCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Output { let time: TimeInterval; let face: SeenFace?; let vector: [Float]?; var real: Float? = nil; var framed = false }
    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    let session = AVCaptureSession()
    let previewLayer: AVCaptureVideoPreviewLayer
    private let control = DispatchQueue(label: "brim.face.camera", qos: .userInitiated)
    private let frames = DispatchQueue(label: "brim.face.frames", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private let lock = NSLock()
    private var run = 0
    private var handler: ((Output) -> Void)?
    private var onError: ((String) -> Void)?
    // Only touched on `frames`.
    private let finder = FaceFinder()
    private var reader: FaceReader?
    private var liveness: LivenessReader?
    private var checksLiveness = false
    private var frame = 0
    private var lastRead = 0.0
    private var readInterval = 0.0

    /// A face narrower than this is too far away to judge.
    static let minFaceWidth: CGFloat = 90

    override init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        super.init()
    }

    private static var device: AVCaptureDevice? {
        // Prefer the Mac's own camera over a nearby iPhone.
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified) ?? .default(for: .video)
    }

    /// Gets everything slow out of the way: loads the model, wakes up Vision and sets up the
    /// camera without turning it on.
    func prepare() {
        control.async { [self] in
            if AVCaptureDevice.authorizationStatus(for: .video) == .authorized { try? configure() }
        }
        frames.async { [self] in
            _ = try? loadReader()
            if liveness == nil { liveness = LivenessReader() }
            var blank: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &blank)
            if let blank { _ = try? finder.warmUp(blank) }
        }
    }

    /// Callbacks arrive on the main thread. `every`: seconds between face readings (0: each frame).
    func start(every: TimeInterval, liveness check: Bool, onOutput: @escaping (Output) -> Void, onError: @escaping (String) -> Void) {
        lock.lock(); run += 1; let mine = run; handler = onOutput; self.onError = onError; lock.unlock()
        frames.async {
            self.readInterval = every; self.lastRead = 0
            self.checksLiveness = check; self.frame = 0
            if check, self.liveness == nil { self.liveness = LivenessReader() }
        }
        control.async { [self] in
            guard isCurrent(mine) else { return }
            do {
                try configure()
                session.startRunning()
                guard session.isRunning else { throw Failure(message: "The camera is busy or unavailable.") }
                // Stopped while it was starting: don't leave the light on.
                if !isCurrent(mine) { session.stopRunning(); return }
                DispatchQueue.main.async { self.mirrorPreview() }
            } catch { fail(error, mine) }
        }
    }

    func stop() {
        lock.lock(); run += 1; handler = nil; onError = nil; lock.unlock()
        control.async { [self] in if session.isRunning { session.stopRunning() } }
    }

    private func isCurrent(_ r: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return run == r }

    private func fail(_ error: Error, _ r: Int) {
        DispatchQueue.main.async {
            guard self.isCurrent(r) else { return }
            let report = self.onError
            self.stop()
            report?(error.localizedDescription)
        }
    }

    private func configure() throws {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw Failure(message: "Brim isn't allowed to use the camera.") }
        guard let device = Self.device else { throw Failure(message: "No camera found.") }
        if let current = session.inputs.first as? AVCaptureDeviceInput, current.device.uniqueID == device.uniqueID,
           session.outputs.contains(output) { return } // already set up
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw Failure(message: "The camera can't be used right now.") }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        if !session.outputs.contains(output) {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: frames)
            guard session.canAddOutput(output) else { throw Failure(message: "The camera can't be used right now.") }
            session.addOutput(output)
        }
    }

    private func mirrorPreview() {
        if let c = previewLayer.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true
        }
    }

    func captureOutput(_ o: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        lock.lock(); let mine = run, wanted = handler != nil; lock.unlock()
        guard wanted, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        do {
            let out = try look(at: buffer, time: time)
            DispatchQueue.main.async {
                self.lock.lock(); let h = self.run == mine ? self.handler : nil; self.lock.unlock()
                h?(out)
            }
        } catch { fail(error, mine) }
    }

    private func look(at buffer: CVPixelBuffer, time: TimeInterval) throws -> Output {
        guard let face = try finder.find(in: buffer), face.widthInPixels >= Self.minFaceWidth else {
            return Output(time: time, face: nil, vector: nil)
        }
        var vector: [Float]?
        if abs(face.yaw) < ScanGuide.maxYaw + 0.1, time - lastRead >= readInterval || time < lastRead {
            lastRead = time
            vector = try loadReader().read(buffer, face.points)
        }
        guard checksLiveness else { return Output(time: time, face: face, vector: vector) }
        frame += 1
        // The rectangle search is slower, so it runs on the first frames and then now and then.
        let framed = frame <= 6 || frame % 3 == 0 ? try finder.isFramed(face, in: buffer) : false
        return Output(time: time, face: face, vector: vector, real: liveness?.real(buffer, face.box), framed: framed)
    }

    private func loadReader() throws -> FaceReader {
        if let reader { return reader }
        guard FaceModelStore.isIntact else { throw Failure(message: "The face model is missing or damaged. Remove it and download it again.") }
        let r = try FaceReader(modelURL: FaceModelStore.modelURL)
        reader = r
        return r
    }

    /// Forget the loaded model (after it was removed).
    func unloadModel() { frames.async { self.reader = nil } }

    /// Self-test only: what the engine makes of a picture.
    func debugLook(at buffer: CVPixelBuffer) throws -> Output { try frames.sync { lastRead = 0; checksLiveness = true; frame = 0; if liveness == nil { liveness = LivenessReader() }; return try look(at: buffer, time: 1000) } }
}
