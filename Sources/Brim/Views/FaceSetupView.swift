import AppKit
import SwiftUI

/// The "Face Recognition" window, opened from Settings.
struct FaceSetupView: View {
    @ObservedObject var face = FaceSetup.shared
    @ObservedObject var lock = FaceUnlock.shared
    @StateObject private var entry = PasswordEntry()
    @StateObject private var access = TypingAccess()

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text("Face Unlock").font(.title2.weight(.semibold))
                Text("Brim recognises you at the lock screen and enters your password for you.")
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
            if face.mode == .testing { blinkToggle }
            if isReady { lockGroup; if !lock.entries.isEmpty { resultsGroup } }
            Text("Everything stays on this Mac. Pictures are never saved: Brim keeps only numbers that describe your face, encrypted with a key in your keychain. A photo doesn't pass, but a good video of you might, so this is less secure than Touch ID.")
                .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if face.mode == .idle { cleanup }
        }
        .padding(24)
        .frame(width: 440)
        .animation(.easeInOut(duration: 0.25), value: face.mode)
        .animation(.easeInOut(duration: 0.25), value: lock.mode)
        .sheet(isPresented: $entry.isShown) { PasswordSheet(entry: entry) }
    }

    private var isReady: Bool { face.mode == .idle && face.hasFace && !face.needsPermission && face.model.state == .ready }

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
            if face.needsPermission { return "Brim was updated, so macOS needs your OK once before it can use what it saved. It may ask twice." }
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

    // MARK: At the lock screen

    private var lockGroup: some View {
        SettingsGroup {
            HStack {
                Text("At the lock screen")
                Spacer()
                Picker("At the lock screen", selection: Binding(get: { lock.mode }, set: choose)) {
                    Text("Off").tag(FaceUnlock.Mode.off)
                    Text("Practice Only").tag(FaceUnlock.Mode.practice)
                    Text("Unlock This Mac").tag(FaceUnlock.Mode.unlock)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            .settingsRow()
            if lock.mode == .unlock {
                if lock.needsPassword {
                    Divider()
                    problem("macOS didn't accept the saved password.", "Enter Password…") { entry.open() }
                }
                if !access.isAllowed {
                    Divider()
                    problem("Allow Brim under Accessibility, so it can enter your password.", "Allow…") { FaceUnlock.askToType() }
                }
            }
            if lock.mode != .off {
                Divider()
                HStack {
                    Text("Always ask for a blink")
                    Spacer()
                    Toggle("Always ask for a blink", isOn: $face.alwaysBlink).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                .settingsRow()
            }
            Divider()
            Text(explanation).font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true).settingsRow()
        }
    }

    private func choose(_ m: FaceUnlock.Mode) {
        switch m {
        case .off: lock.setMode(.off)
        case .practice: face.setPractice()
        // Stays on the old choice until the password has been checked.
        case .unlock: if lock.mode != .unlock { entry.open() }
        }
    }

    private var explanation: String {
        switch lock.mode {
        case .off: return "Brim doesn't look for you while your Mac is locked."
        case .practice: return "Brim shows whether it would have unlocked. Your Mac stays locked until you unlock it yourself."
        case .unlock: return "Wake your Mac and look at it. Brim asks for a blink only if it isn't sure you're really there. It asks for your password instead after 5 refusals, after 2 wrong passwords, and if you haven't unlocked your Mac yourself for 48 hours."
        }
    }

    private func problem(_ text: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.yellow)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(button, action: action)
        }
        .settingsRow()
    }

    private var resultsGroup: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Latest Results").font(.headline)
                Spacer()
                Button("Clear") { lock.clear() }.buttonStyle(.link)
            }
            .padding(.horizontal, 4)
            SettingsGroup {
                ForEach(Array(lock.entries.prefix(5).enumerated()), id: \.element.id) { i, e in
                    if i > 0 { Divider() }
                    HStack(spacing: 8) {
                        Image(systemName: e.outcome == .recognised ? "checkmark.circle.fill" : "lock.fill").frame(width: 16)
                            .foregroundColor(e.outcome == .recognised && e.stopped == nil ? .green : .secondary)
                        Text(label(e))
                        Spacer()
                        Text(numbers(e)).foregroundColor(.secondary)
                        Text(e.date, format: .dateTime.hour().minute()).foregroundColor(.secondary)
                    }
                    .font(.callout).lineLimit(1).settingsRow(vertical: 6)
                }
            }
        }
    }

    private func label(_ e: FaceUnlock.Entry) -> String {
        switch e.outcome {
        case .recognised:
            guard let unlocked = e.unlocked else { return "Would have unlocked" }
            if unlocked { return "Unlocked" }
            switch e.stopped {
            case "passwordRefused": return "Password refused"
            case "needsPermission": return "Password not allowed"
            case "notProtected": return "No password field"
            case "notLocked": return "Already unlocked"
            default: return "Couldn't unlock"
            }
        case .stranger: return "Not recognised"
        case .photo: return "Looked like a photo"
        case .unsure: return "Not sure"
        case .nobody: return "Nobody there"
        }
    }

    private func numbers(_ e: FaceUnlock.Entry) -> String {
        [String(format: "%.1f s", e.seconds), e.match.map { "match \($0)" }, e.real.map { "real \($0)" }, e.blinked == true ? "blink" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    private var cleanup: some View {
        HStack(spacing: 16) {
            if face.hasFace { Button("Delete My Face Data") { face.deleteFace() } }
            if face.model.state == .ready { Button("Remove Face Model") { face.removeModel() } }
        }
        .buttonStyle(.link).font(.caption)
    }
}

/// Rows on one rounded panel, like in System Settings.
private struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

private extension View {
    func settingsRow(vertical: CGFloat = 9) -> some View {
        padding(.horizontal, 12).padding(.vertical, vertical).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Follows the Accessibility switch, which you flip in System Settings.
private final class TypingAccess: ObservableObject {
    @Published private(set) var isAllowed = FaceUnlock.mayType
    private var timer: Timer?
    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            let now = FaceUnlock.mayType
            if self?.isAllowed != now { self?.isAllowed = now }
        }
    }
    deinit { timer?.invalidate() }
}

/// Holds the password only while the sheet is open.
final class PasswordEntry: ObservableObject {
    @Published var isShown = false { didSet { if !isShown { text = ""; problem = nil } } }
    @Published var text = ""
    @Published private(set) var problem: String?
    @Published private(set) var isChecking = false
    @Published private(set) var shakes = 0

    func open() { isShown = true }

    func submit() {
        guard !isChecking, !text.isEmpty else { return }
        isChecking = true
        problem = nil
        FaceUnlock.shared.turnOn(password: text) { problem in
            self.isChecking = false
            self.text = ""
            guard let problem else {
                self.isShown = false
                if !FaceUnlock.mayType { FaceUnlock.askToType() }
                return
            }
            self.problem = problem
            withAnimation(.linear(duration: 0.42)) { self.shakes += 1 }
        }
    }

    func debugFail() { problem = "That isn't the password for this Mac." }
}

struct PasswordSheet: View {
    @ObservedObject var entry: PasswordEntry
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 34)).foregroundColor(.accentColor)
            VStack(spacing: 4) {
                Text("Enter your Mac's password").font(.headline)
                Text("macOS has no other way for an app to unlock it. Brim keeps the password in your keychain on this Mac and deletes it when you turn this off.")
                    .font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SecureField("Password", text: $entry.text).textFieldStyle(.roundedBorder)
                .focused($isFocused).disabled(entry.isChecking).onSubmit { entry.submit() }
                .modifier(HeadShake(count: CGFloat(entry.shakes)))
            if let p = entry.problem { Text(p).font(.callout).foregroundColor(.red) }
            HStack {
                if entry.isChecking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { entry.isShown = false }.keyboardShortcut(.cancelAction).disabled(entry.isChecking)
                Button("Turn On") { entry.submit() }.keyboardShortcut(.defaultAction).disabled(entry.text.isEmpty || entry.isChecking)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear { isFocused = true }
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
            w.title = "Brim Face Unlock"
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
