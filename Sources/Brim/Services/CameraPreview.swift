import AVFoundation
import AppKit
import SwiftUI

/// A mirror: live preview from the Mac's camera. Only runs while the user has
/// turned it on AND the notch is open on Home; it stops the moment either changes,
/// so the camera light is never on in the background. Nothing is recorded.
///
/// Every start checks that the camera input is still alive and rebuilds it if not
/// (another app took the camera, the Mac slept, an external camera was unplugged),
/// and runtime errors / interruptions restart the session instead of leaving it dead.
final class CameraPreview: ObservableObject {
    enum Access { case unknown, granted, denied, noCamera }

    @Published private(set) var access: Access = .unknown
    /// The user's on/off switch on the card.
    @Published var wantsOn = false { didSet { update() } }
    /// Set by the panel: true while the notch is open on the Home tab.
    var isVisible = false { didSet { if isVisible != oldValue { update() } } }
    /// True while we want the session running (the card shows the preview).
    @Published private(set) var isRunning = false
    /// A short message when the camera could not start (shown on the card).
    @Published private(set) var problem: String?

    let session = AVCaptureSession()
    /// One preview layer for the app's lifetime, moved into whichever view shows it.
    let previewLayer: AVCaptureVideoPreviewLayer
    private let queue = DispatchQueue(label: "brim.camera")
    private var input: AVCaptureDeviceInput?
    private var observers: [NSObjectProtocol] = []
    private var restartAttempts = 0

    init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        refreshAccess()
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: .main) { [weak self] n in
            let err = n.userInfo?[AVCaptureSessionErrorKey] as? Error
            self?.log("runtime error: \(err?.localizedDescription ?? "unknown")")
            self?.recover()
        })
        observers.append(nc.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: .main) { [weak self] _ in
            self?.log("interrupted")
        })
        observers.append(nc.addObserver(forName: .AVCaptureSessionInterruptionEnded, object: session, queue: .main) { [weak self] _ in
            self?.log("interruption ended")
            self?.recover()
        })
        observers.append(nc.addObserver(forName: .AVCaptureDeviceWasDisconnected, object: nil, queue: .main) { [weak self] n in
            guard let self, let d = n.object as? AVCaptureDevice, d == self.input?.device else { return }
            self.log("camera disconnected: \(d.localizedName)")
            self.recover()
        })
    }

    func refreshAccess() {
        if let d = debugAccess { access = d; return }
        guard AVCaptureDevice.default(for: .video) != nil else { access = .noCamera; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: access = .granted
        case .notDetermined: access = .unknown
        default: access = .denied
        }
    }

    /// The card's button.
    func toggle() {
        if wantsOn { wantsOn = false; return }
        refreshAccess()
        switch access {
        case .granted: wantsOn = true
        case .unknown:
            if SelfTest.isActive { return } // never ask for real permission from a test
            NSApp.activate(ignoringOtherApps: true)
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async {
                    self.refreshAccess()
                    if ok { self.wantsOn = true }
                }
            }
        case .denied:
            if SelfTest.isActive { return }
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                NSWorkspace.shared.open(url)
            }
        case .noCamera: break
        }
    }

    /// Self-test only: pretend camera permission is in a given state.
    func debugSetAccess(_ a: Access) { debugAccess = a; access = a }
    private var debugAccess: Access?
    /// What would be running outside a test (the test never opens the camera).
    var wouldRun: Bool { wantsOn && isVisible && access == .granted }

    private var shouldRun: Bool { wantsOn && isVisible && access == .granted && !SelfTest.isActive }

    private func update() {
        if shouldRun && !isRunning {
            isRunning = true
            problem = nil
            restartAttempts = 0
            startSession()
        } else if !shouldRun && isRunning {
            isRunning = false
            queue.async {
                self.session.stopRunning()
                self.log("stopped")
            }
        }
    }

    private func startSession() {
        queue.async {
            self.ensureInput()
            if !self.session.isRunning { self.session.startRunning() }
            let ok = self.session.isRunning
            self.log(ok ? "started (\(self.input?.device.localizedName ?? "no device"))" : "failed to start")
            DispatchQueue.main.async {
                if self.isRunning && !ok {
                    self.problem = "Camera is busy or unavailable"
                }
                self.applyMirroring()
            }
        }
    }

    /// After an error or interruption: rebuild the input and start again (a few tries).
    private func recover() {
        guard isRunning, restartAttempts < 3 else {
            if isRunning { problem = "Camera stopped. Turn it off and on." }
            return
        }
        restartAttempts += 1
        queue.async {
            self.session.stopRunning()
            self.dropInput()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if self.isRunning { self.startSession() } }
        }
    }

    /// Runs on `queue`. Makes sure the session has a live input from a connected camera.
    private func ensureInput() {
        if let i = input, i.device.isConnected, session.inputs.contains(where: { $0 === i }) { return }
        dropInput()
        guard let device = AVCaptureDevice.default(for: .video) else { log("no camera"); return }
        session.beginConfiguration()
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        do {
            let i = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(i) { session.addInput(i); input = i } else { log("cannot add input") }
        } catch {
            log("input error: \(error.localizedDescription)")
        }
        session.commitConfiguration()
    }

    /// Runs on `queue`.
    private func dropInput() {
        guard !session.inputs.isEmpty else { input = nil; return }
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        session.commitConfiguration()
        input = nil
    }

    private func applyMirroring() {
        if let c = previewLayer.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true
        }
    }

    /// Small rolling log at ~/Library/Logs/Brim/camera.log, to diagnose camera trouble.
    private func log(_ s: String) {
        guard !SelfTest.isActive else { return }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Brim")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("camera.log")
        let line = "\(Date().formatted(.iso8601)) \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            if (try? h.seekToEnd()) ?? 0 > 200_000 { try? h.truncate(atOffset: 0) }
            h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

/// Shows the app's single preview layer, mirrored like a mirror.
struct CameraPreviewView: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeNSView(context: Context) -> PreviewNSView {
        let v = PreviewNSView()
        v.layer = CALayer()      // layer-hosting: we own the layer tree
        v.wantsLayer = true
        v.host(layer)
        return v
    }

    func updateNSView(_ nsView: PreviewNSView, context: Context) { nsView.host(layer) }

    /// Never takes clicks, so buttons drawn over it keep working.
    final class PreviewNSView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func host(_ preview: CALayer) {
            if preview.superlayer !== layer {
                preview.removeFromSuperlayer()
                layer?.addSublayer(preview)
            }
            layout()
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.sublayers?.forEach { $0.frame = bounds }
            CATransaction.commit()
        }
    }
}
