import AppKit
import SwiftUI

/// The "Face Recognition" window, opened from Settings.
struct FaceSetupView: View {
    @ObservedObject var face = FaceSetup.shared
    @ObservedObject var practice = FacePractice.shared

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Text("Face Recognition").font(.title2.weight(.semibold))
                    Text("Early test").font(.caption.weight(.semibold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.orange.opacity(0.2), in: Capsule()).foregroundColor(.orange)
                }
                Text("This only checks how well Brim recognises you. It doesn't unlock your Mac, and it never asks for your password.")
                    .font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            circle
            VStack(spacing: 4) {
                Text(title).font(.headline).multilineTextAlignment(.center)
                Text(detail).font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 58, alignment: .top)
            buttons
            if face.hasFace && face.mode != .learning || face.mode == .testing { blinkToggle }
            if face.mode == .idle, face.hasFace, !face.needsPermission, face.model.state == .ready { practiceBox }
            Divider()
            Text("Everything runs on this Mac. Pictures are never saved: Brim keeps only numbers that describe your face, encrypted with a key in your keychain.")
                .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if face.mode == .idle { cleanup }
        }
        .padding(24)
        .frame(width: 420)
    }

    // MARK: The round preview

    private var circle: some View {
        ZStack {
            Circle().fill(Color.primary.opacity(0.06))
            if face.mode == .idle {
                Image(systemName: face.hasFace ? "checkmark.circle.fill" : "face.dashed")
                    .font(.system(size: 62, weight: .light))
                    .foregroundColor(face.hasFace ? .green : .secondary)
            } else if SelfTest.isActive {
                Image(systemName: "person.fill").font(.system(size: 90)).foregroundColor(.secondary)
            } else {
                CameraPreviewView(layer: face.camera.previewLayer).clipShape(Circle())
            }
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: 6).padding(-8)
            if face.mode == .learning { segments } else {
            Circle().trim(from: 0, to: ring).stroke(ringColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90)).padding(-8)
                .animation(.easeOut(duration: 0.15), value: ring)
            }
        }
        .frame(width: 200, height: 200)
        .padding(10)
        .accessibilityHidden(true)
    }

    /// One arc per direction, lit once your head has pointed that way.
    private var segments: some View {
        ForEach(Array(face.covered.enumerated()), id: \.offset) { i, done in
            let width = 1 / Double(face.covered.count)
            Circle().trim(from: 0.008, to: width - 0.008)
                .stroke(done ? Color.green : Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 6, lineCap: .butt))
                .rotationEffect(.degrees(-90 + (Double(i) - 0.5) * width * 360)).padding(-8)
                .animation(.easeOut(duration: 0.2), value: done)
        }
    }

    private var ring: Double {
        switch face.mode {
        case .idle: if case .downloading(let f) = face.model.state { return f } else { return 0 }
        case .learning: return 0
        case .testing: return [.accepted, .notYou, .fake].contains(face.verdict) ? 1 : Double(max(0, min(1, (face.score ?? 0))))
        }
    }

    private var ringColor: Color {
        guard face.mode == .testing else { return .accentColor }
        switch face.verdict {
        case .accepted, .blink: return .green
        case .notYou, .fake: return .red
        default: return .orange
        }
    }

    // MARK: Words

    private var title: String {
        switch face.mode {
        case .learning:
            guard face.faceVisible else { return "Look at the camera" }
            return face.needsFront ? "Look at the camera" : "Move your head slowly in a circle"
        case .testing:
            switch face.verdict {
            case .noFace: return "Looking for a face…"
            case .checking: return "Checking…"
            case .notYou: return "Not recognised"
            case .blink: return "That looks like you. Now blink."
            case .comeCloser: return "Come a bit closer"
            case .fake: return "That looks like a photo or a screen"
            case .accepted: return "It's you"
            }
        case .idle:
            if !FaceSetup.isSupported { return "Needs macOS 14 or newer" }
            switch face.model.state {
            case .missing, .failed: return "First, get the face model"
            case .downloading(let f): return "Downloading… \(Int(f * 100))%"
            case .checking: return "Checking the download…"
            case .ready: return face.hasFace ? "Your face is set up" : "Scan your face"
            }
        }
    }

    private var detail: String {
        switch face.mode {
        case .learning:
            guard face.faceVisible else { return "Come a bit closer, with light on your face." }
            switch face.hint {
            case .none: return face.needsFront ? "Just for a moment…" : "Small movements are enough, in any order. You'll hear a sound when it's done."
            case .tooFar: return "Not quite so far."
            case .unclear: return "Make sure only you are in view, with light on your face."
            }
        case .testing:
            let s = (face.score.map { "Match \(percent($0)), needs \(percent(FaceDecision.threshold))" } ?? " ")
                + (face.realness.map { ". Real face \(percent($0))" } ?? "")
                + (face.faceWidth.map { ". Size \($0)" } ?? "")
            if face.verdict == .accepted, let t = face.timing {
                func f(_ x: Double) -> String { String(format: "%.1f", x) }
                let wait = t.total - t.camera - t.recognised
                let blink = wait >= 0.05 ? ", blink \(f(wait))" : ""
                return (face.usedBlink ? "After a blink. " : "No blink needed. ") + "\(f(t.total)) seconds: camera \(f(t.camera)), your face \(f(t.recognised))\(blink).\n" + s
            }
            return s
        case .idle:
            if let m = face.message { return m }
            if !FaceSetup.isSupported { return "The face model doesn't run on this version of macOS." }
            if face.needsPermission { return "Brim was updated, so macOS needs your OK before it can open your saved face." }
            switch face.model.state {
            case .missing: return "A one-time download of \(FaceModelStore.megabytes) MB from GitHub. After that, it works offline."
            case .failed(let m): return m
            case .downloading, .checking: return "\(FaceModelStore.megabytes) MB, only needed once."
            case .ready: return face.hasFace ? "Try it: with glasses, in dim light, with a photo of you, and with someone else."
                                            : "One slow circle with your head, about ten seconds. You'll confirm with Touch ID or your Mac's password first."
            }
        }
    }

    private func percent(_ s: Float) -> String { "\(Int((max(0, s) * 100).rounded()))" }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 10) {
            switch face.mode {
            case .learning: Button("Cancel") { face.stop() }.keyboardShortcut(.cancelAction)
            case .testing:
                Button("Done") { face.stop() }.keyboardShortcut(.cancelAction)
                Button("Try Again") { face.testAgain() }.keyboardShortcut(.defaultAction)
                    .disabled(![.accepted, .notYou, .fake].contains(face.verdict))
            case .idle:
                switch face.model.state {
                case .missing, .failed:
                    Button("Download") { face.model.download() }.keyboardShortcut(.defaultAction).disabled(!FaceSetup.isSupported)
                case .downloading: Button("Cancel") { face.model.cancel() }
                case .checking: ProgressView().controlSize(.small)
                case .ready:
                    if face.needsPermission {
                        Button("Allow…") { face.allowAccess() }.keyboardShortcut(.defaultAction)
                    } else if face.hasFace {
                        Button("Scan Again…") { face.learn() }
                        Button("Test") { face.test() }.keyboardShortcut(.defaultAction)
                    } else {
                        Button("Scan My Face…") { face.learn() }.keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .controlSize(.large)
    }

    private var blinkToggle: some View {
        VStack(spacing: 2) {
            Toggle("Always ask for a blink", isOn: $face.alwaysBlink).toggleStyle(.checkbox)
            Text(face.alwaysBlink ? "Safest, but slower." : "Brim asks only when it isn't sure you're really there.")
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private var practiceBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Practise at the lock screen", isOn: Binding(get: { practice.isOn }, set: { face.setPractice($0) }))
                .toggleStyle(.switch)
            Text("While your Mac is locked, Brim looks for you when the screen wakes or you touch something, and shows what it would have done. It can't unlock your Mac: you still do that yourself.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            if !practice.entries.isEmpty {
                Divider()
                HStack {
                    Text("Latest results").font(.caption.weight(.semibold))
                    Spacer()
                    Button("Clear") { practice.clear() }.buttonStyle(.link).font(.caption)
                }
                ForEach(practice.entries.prefix(6)) { e in
                    HStack(spacing: 6) {
                        Image(systemName: e.outcome == .recognised ? "checkmark.circle.fill" : "lock.fill")
                            .foregroundColor(e.outcome == .recognised ? .green : .secondary)
                        Text(label(e.outcome))
                        Spacer()
                        Text(numbers(e)).foregroundColor(.secondary)
                        Text(e.date, format: .dateTime.hour().minute()).foregroundColor(.secondary)
                    }
                    .font(.caption)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    private func label(_ o: FacePractice.Outcome) -> String {
        switch o {
        case .recognised: return "Would have unlocked"
        case .stranger: return "Not recognised"
        case .photo: return "Looked like a photo"
        case .unsure: return "Not sure"
        case .nobody: return "Nobody there"
        }
    }

    private func numbers(_ e: FacePractice.Entry) -> String {
        [String(format: "%.1f s", e.seconds), e.match.map { "match \($0)" }, e.real.map { "real \($0)" }].compactMap { $0 }.joined(separator: ", ")
    }

    private var cleanup: some View {
        HStack(spacing: 16) {
            if face.hasFace { Button("Delete My Face Data") { face.deleteFace() } }
            if face.model.state == .ready { Button("Remove Face Model") { face.removeModel() } }
        }
        .buttonStyle(.link).font(.caption)
    }
}

/// The window (one, reused). Closing or hiding it turns the camera off.
final class FaceSetupWindowController: NSObject, NSWindowDelegate {
    static let shared = FaceSetupWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: FaceSetupView())
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable]
            w.title = "Brim Face Recognition"
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
            FaceSetup.shared.isWindowOpen = { [weak w] in w?.isVisible == true || w?.isMiniaturized == true }
        }
        FaceSetup.shared.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        FaceSetup.shared.prepare()
    }

    func windowWillClose(_ notification: Notification) { FaceSetup.shared.stop() }
}
