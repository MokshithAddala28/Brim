import SwiftUI

/// Which device list is open in the Sound tab, if any.
final class SoundPicker: ObservableObject {
    @Published var direction: AudioDevices.Direction?
}

/// The Sound tab: output and microphone on the left, each app's volume on the right.
struct SoundView: View {
    @ObservedObject var audio: AudioDevices
    @ObservedObject var apps: AppVolumes
    @ObservedObject var settings: Settings
    @StateObject private var picker = SoundPicker()

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let dir = picker.direction {
                    DeviceList(audio: audio, direction: dir) { withAnimation(Motion.page) { picker.direction = nil } }
                        .transition(.melt(scale: 0.94, shift: CGSize(width: 24, height: 0)))
                } else {
                    DeviceControls(audio: audio, spacing: settings.panelSize == .small ? 4 : 8) { dir in
                        withAnimation(Motion.page) { picker.direction = dir }
                    }
                    .transition(.melt(scale: 0.94, shift: CGSize(width: -24, height: 0)))
                }
            }
            .frame(width: 226)
            Hairline()
            AppMixer(apps: apps, settings: settings)
        }
    }
}

/// Volume and device for the speakers and the microphone.
struct DeviceControls: View {
    @ObservedObject var audio: AudioDevices
    var spacing: CGFloat = 8
    var showInput = true
    /// Compact: the device name sits at the end of the slider's row, one row per device.
    var inline = false
    var choose: (AudioDevices.Direction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            block(.output)
            if showInput { block(.input) }
        }
        .frame(maxHeight: .infinity)
    }

    private func block(_ dir: AudioDevices.Direction) -> some View {
        let side = audio.side(dir)
        let silenced = audio.isSilenced(dir)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                muteButton(dir, side: side, silenced: silenced)
                LevelSlider(value: Double(silenced ? 0 : side.volume ?? 1), enabled: side.volume != nil) {
                    audio.setVolume(Float($0), dir)
                }
                .accessibilityLabel(dir == .output ? "Output volume" : "Input volume")
                Text(side.volume.map { silenced ? "Off" : "\(Int(($0 * 100).rounded()))%" } ?? "")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundColor(.white.opacity(0.5))
                    .lineLimit(1).frame(width: 34, alignment: .trailing)
                if inline { deviceButton(dir, side: side).frame(maxWidth: 150, alignment: .leading).layoutPriority(1) }
            }
            if !inline { deviceButton(dir, side: side).padding(.leading, 22) }
        }
    }

    private func muteButton(_ dir: AudioDevices.Direction, side: AudioDevices.Side, silenced: Bool) -> some View {
                Button { audio.toggleMute(dir) } label: {
                    SwapSym(name: symbol(dir, silenced: silenced, volume: side.volume), size: 11,
                        color: silenced ? .white.opacity(0.4) : .white)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(CircleHighlightStyle())
                .disabled(!side.canMute)
                .help(dir == .output ? (silenced ? "Unmute" : "Mute") : (silenced ? "Turn the microphone back on" : "Mute the microphone"))
                .accessibilityLabel(dir == .output ? "Mute output" : "Mute microphone")
    }

    private func deviceButton(_ dir: AudioDevices.Direction, side: AudioDevices.Side) -> some View {
            Button { choose(dir) } label: {
                HStack(spacing: 5) {
                    if !inline { Sym(name: side.current?.symbol ?? "speaker.slash", size: 9.5, weight: .medium, color: .white.opacity(0.55)) }
                    Text(side.current?.name ?? (dir == .output ? "No output" : "No microphone"))
                        .font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.7))
                        .lineLimit(1).truncationMode(.tail)
                    Sym(name: "chevron.up.chevron.down", size: 7.5, color: .white.opacity(0.4))
                }
                .padding(.horizontal, 7).padding(.vertical, 3)
                .contentShape(Capsule())
            }
            .buttonStyle(HoverCapsuleStyle(enabled: side.devices.count > 1))
            .disabled(side.devices.count < 2)
            .help(side.current?.name ?? "")
    }

    private func symbol(_ dir: AudioDevices.Direction, silenced: Bool, volume: Float?) -> String {
        if dir == .input { return silenced ? "mic.slash.fill" : "mic.fill" }
        if silenced { return "speaker.slash.fill" }
        let v = volume ?? 1
        return v < 0.01 ? "speaker.fill" : (v < 0.34 ? "speaker.wave.1.fill" : (v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"))
    }
}

/// Pick the output or microphone, in place of the controls.
private struct DeviceList: View {
    @ObservedObject var audio: AudioDevices
    var direction: AudioDevices.Direction
    var done: () -> Void

    var body: some View {
        let side = audio.side(direction)
        VStack(alignment: .leading, spacing: 2) {
            Button(action: done) {
                HStack(spacing: 4) {
                    Sym(name: "chevron.left", size: 9, color: .white.opacity(0.6))
                    SectionLabel(text: direction == .output ? "Output" : "Microphone")
                }
                .padding(.horizontal, 6).padding(.vertical, 3)
                .contentShape(Capsule())
            }
            .buttonStyle(HoverCapsuleStyle(enabled: true))
            FadingScroll {
                VStack(spacing: 0) {
                    ForEach(side.devices) { d in
                        Button {
                            audio.select(d, direction)
                            done()
                        } label: {
                            HStack(spacing: 8) {
                                Sym(name: d.symbol, size: 11, weight: .medium, color: .white.opacity(0.7)).frame(width: 16)
                                Text(d.name).font(.system(size: 12)).lineLimit(1)
                                Spacer(minLength: 4)
                                if d.id == side.current?.id { Sym(name: "checkmark", size: 10, weight: .bold, color: .accentColor) }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(HoverRowStyle())
                    }
                }
            }
        }
    }
}

/// Each app's volume (macOS 14.4 or later, off until switched on).
struct AppMixer: View {
    @ObservedObject var apps: AppVolumes
    @ObservedObject var settings: Settings

    var body: some View {
        Group {
            if !AppVolumes.isSupported {
                message("App volumes need macOS 14.4 or later.", button: nil) {}
            } else if !settings.appVolumes {
                message("Turn down one app without touching the rest.", button: "Turn On") {
                    settings.appVolumes = true
                    apps.requestAccess()
                }
            } else if apps.access == .denied {
                message("Allow Brim under System Audio Recording Only in Privacy & Security.", button: "Open Settings") {
                    apps.openPrivacySettings()
                }
            } else if apps.access != .granted {
                message("macOS asks once before Brim can change app volumes. Sound is never recorded.", button: "Allow…") {
                    apps.requestAccess()
                }
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                SectionLabel(text: "Apps")
                Spacer()
                if !apps.gains.isEmpty {
                    Button("Reset") { apps.resetAll() }
                        .buttonStyle(FilledPillStyle(color: .white.opacity(0.12), small: true))
                        .help("Put every app back to full volume")
                }
            }
            .frame(height: 18)
            if apps.apps.isEmpty {
                Text(apps.problem ?? "No apps are playing sound.")
                    .font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FadingScroll {
                    VStack(spacing: 1) {
                        ForEach(apps.apps) { app in row(app) }
                        if let p = apps.problem {
                            Text(p).font(.system(size: 10)).foregroundColor(.orange).padding(.top, 4)
                        }
                    }
                }
            }
        }
    }

    private func row(_ app: AudioApp) -> some View {
        let g = apps.gain(for: app)
        return HStack(spacing: 7) {
            Button { apps.toggleMute(app) } label: {
                ZStack(alignment: .bottomTrailing) {
                    if let icon = apps.icon(for: app) {
                        Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                    } else {
                        Sym(name: "app.fill", size: 14, color: .white.opacity(0.5))
                    }
                    if g == 0 {
                        Sym(name: "speaker.slash.fill", size: 7, color: .white)
                            .padding(2).background(Color.red, in: Circle()).offset(x: 3, y: 3)
                    }
                }
                .opacity(app.isPlaying ? 1 : 0.5)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help(g == 0 ? "Unmute \(app.name)" : "Mute \(app.name)")
            Text(app.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                .foregroundColor(.white.opacity(app.isPlaying ? 0.9 : 0.5))
                .frame(width: 78, alignment: .leading)
            LevelSlider(value: Double(g), tint: g < 1 ? .accentColor : .white) { apps.setGain(Float($0), for: app) }
                .accessibilityLabel("\(app.name) volume")
            Text(g == 0 ? "Off" : "\(Int((g * 100).rounded()))%")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundColor(.white.opacity(0.5))
                .lineLimit(1).frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
    }

    private func message(_ text: String, button: String?, action: @escaping () -> Void) -> some View {
        // Drops the icon, then the explanation, when the page is short (Compact).
        ViewThatFits(in: .vertical) {
            messageBody(text, button: button, icon: true, action: action)
            messageBody(text, button: button, icon: false, action: action)
            messageBody(nil, button: button, icon: false, action: action).help(text)
        }
    }

    private func messageBody(_ text: String?, button: String?, icon: Bool, action: @escaping () -> Void) -> some View {
        VStack(spacing: 7) {
            if icon { Sym(name: "slider.horizontal.3", size: 16, weight: .regular, color: .white.opacity(0.45)) }
            Text("Volume for each app").font(.system(size: 12, weight: .semibold))
            if let text {
                Text(text).font(.system(size: 10.5)).foregroundColor(.white.opacity(0.5))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if let button {
                Button(button, action: action).buttonStyle(FilledPillStyle(color: .blue, small: true))
            }
        }
        .padding(.horizontal, 8)
    }
}
