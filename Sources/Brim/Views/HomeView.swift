import SwiftUI

struct HomeView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var settings = Settings.shared

    var body: some View {
        switch settings.panelSize {
        case .small:
            // One short row: the whole island stays small.
            HStack(spacing: 10) {
                NowPlayingCard(np: vm.nowPlaying, compact: true, mini: true)
                Hairline()
                if settings.compactCard == .camera {
                    CameraCard(camera: vm.camera, mini: true).frame(width: 100)
                } else {
                    MiniTimerCard(pomo: vm.pomodoro).frame(width: 92)
                }
            }
        case .medium:
            mainRow
        case .large:
            VStack(spacing: 10) {
                mainRow.frame(height: 118)
                HHairline()
                HStack(spacing: 12) {
                    SystemMiniCard(system: vm.system).frame(width: 214)
                    Hairline()
                    DeviceControls(audio: vm.audio, spacing: 4) { _ in
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { vm.tab = .sound }
                    }
                    .frame(maxWidth: .infinity)
                    if settings.showDrives && !vm.drives.drives.isEmpty {
                        Hairline()
                        DrivesView(drives: vm.drives, compact: true).frame(width: 190)
                    }
                }
            }
        }
    }

    /// The Standard page, also the top half of the Large one.
    private var mainRow: some View {
        HStack(spacing: 12) {
            NowPlayingCard(np: vm.nowPlaying, compact: settings.showCamera)
            Hairline()
            PomodoroCard(pomo: vm.pomodoro).frame(width: 168)
            if settings.showCamera {
                Hairline()
                CameraCard(camera: vm.camera).frame(width: 118)
            }
        }
    }
}

/// Timer ring and a start/pause button side by side, for the Compact page.
struct MiniTimerCard: View {
    @ObservedObject var pomo: PomodoroTimer

    var body: some View {
        let color = pomo.phase.color
        HStack(spacing: 6) {
            ZStack {
                Circle().stroke(color.opacity(0.2), lineWidth: 4)
                Circle().trim(from: 0, to: max(0.001, pomo.progress))
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.5), value: pomo.remaining)
                Text(TimeFormat.clock(pomo.remaining))
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
            }
            .frame(width: 54, height: 54)
            IconButton(symbol: pomo.isRunning ? "pause.fill" : "play.fill", size: 13) { pomo.toggle() }
                .accessibilityLabel(pomo.isRunning ? "Pause timer" : (pomo.isActive ? "Resume timer" : "Start timer"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(pomo.phase.rawValue)
    }
}

struct NowPlayingCard: View {
    @ObservedObject var np: NowPlaying
    var compact: Bool
    /// Compact page: smaller artwork, no times under the bar.
    var mini = false

    var body: some View {
        Card {
            if np.hasTrack && mini {
                HStack(spacing: 9) {
                    ArtworkView(image: np.artwork, size: 56, radius: NotchViewModel.innerRadius)
                        .shadow(color: .black.opacity(0.4), radius: 5, y: 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(np.title).font(.system(size: 13, weight: .bold)).lineLimit(1)
                        Text(np.artist).font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                        progress
                    }
                    HStack(spacing: 2) {
                        IconButton(symbol: "backward.fill", size: 11) { np.previous() }
                        IconButton(symbol: np.isPlaying ? "pause.fill" : "play.fill", size: 14) { np.playPause() }
                        IconButton(symbol: "forward.fill", size: 11) { np.next() }
                    }
                }
                .frame(maxHeight: .infinity)
            } else if mini {
                HStack(spacing: 8) {
                    Sym(name: "music.note.list", size: 15, weight: .regular, color: .white.opacity(0.4))
                    Text("Nothing playing").font(.system(size: 12, weight: .semibold)).foregroundColor(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else if np.hasTrack {
                HStack(spacing: 10) {
                    ArtworkView(image: np.artwork, size: compact ? 72 : 90, radius: NotchViewModel.innerRadius)
                        .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(np.title).font(.system(size: 13.5, weight: .bold)).lineLimit(1)
                        Text(np.artist).font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                        progress
                        HStack(spacing: compact ? 4 : 10) {
                            IconButton(symbol: "backward.fill", size: 12) { np.previous() }
                            IconButton(symbol: np.isPlaying ? "pause.fill" : "play.fill", size: 15) { np.playPause() }
                            IconButton(symbol: "forward.fill", size: 12) { np.next() }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    Sym(name: "music.note.list", size: 20, weight: .regular, color: .white.opacity(0.4))
                    Text("Nothing playing").font(.system(size: 13, weight: .semibold))
                    Text("Play something in Music or Spotify and it folds into the notch.")
                        .font(.system(size: 11)).foregroundColor(.white.opacity(0.5)).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let pos = np.position(at: ctx.date)
            VStack(spacing: 3) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.18))
                        Capsule().fill(Color.white)
                            .frame(width: np.duration > 0 ? g.size.width * pos / np.duration : 0)
                    }
                }
                .frame(height: 4)
                if !mini {
                    HStack {
                        Text(TimeFormat.clock(pos))
                        Spacer()
                        Text("-" + TimeFormat.clock(max(0, np.duration - pos)))
                    }
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundColor(.white.opacity(0.5))
                }
            }
        }
    }
}

struct PomodoroCard: View {
    @ObservedObject var pomo: PomodoroTimer
    @ObservedObject var settings = Settings.shared

    var body: some View {
        let color = pomo.phase.color
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Sym(name: pomo.phase.symbol, size: 11, color: color)
                    Text(headline).font(.system(size: 11, weight: .semibold)).foregroundColor(color).lineLimit(1)
                    Spacer(minLength: 0)
                    sessionDots(color)
                }
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(color.opacity(0.2), lineWidth: 5)
                        Circle().trim(from: 0, to: max(0.001, pomo.progress))
                            .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.5), value: pomo.remaining)
                        Text(TimeFormat.clock(pomo.remaining))
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    }
                    .frame(width: 60, height: 60)
                    VStack(spacing: 6) {
                        Button(pomo.isRunning ? "Pause" : (pomo.isActive ? "Resume" : "Start")) { pomo.toggle() }
                            .buttonStyle(FilledPillStyle(color: color, textColor: .black))
                        HStack(spacing: 6) {
                            Button("Skip") { pomo.skip() }
                                .buttonStyle(FilledPillStyle(color: .white.opacity(0.12), small: true))
                            Button("Reset") { pomo.reset() }
                                .buttonStyle(FilledPillStyle(color: .white.opacity(0.12), small: true))
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var headline: String {
        if let done = pomo.justFinished { return done == .focus ? "Focus done: break time" : "Break over" }
        return pomo.phase == .focus ? "Focus \(pomo.sessionNumber) of \(settings.sessionsBeforeLongBreak)" : pomo.phase.rawValue
    }

    private func sessionDots(_ color: Color) -> some View {
        HStack(spacing: 3) {
            ForEach(0..<settings.sessionsBeforeLongBreak, id: \.self) { i in
                Circle().fill(i < pomo.completedFocus ? color : Color.white.opacity(0.18)).frame(width: 5, height: 5)
            }
        }
    }
}

struct CameraCard: View {
    @ObservedObject var camera: CameraPreview
    /// Compact page: no words, the whole card turns the mirror on and off.
    var mini = false

    var body: some View {
        if mini { miniBody } else { fullBody }
    }

    private var miniBody: some View {
        Button { camera.toggle() } label: {
            ZStack {
                if camera.isRunning && camera.problem == nil {
                    CameraPreviewView(layer: camera.previewLayer)
                } else {
                    RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous).fill(Color.white.opacity(0.08))
                    Sym(name: camera.access == .noCamera || camera.access == .denied ? "video.slash.fill" : "web.camera.fill",
                        size: 16, weight: .regular, color: .white.opacity(0.55))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(camera.access == .noCamera)
        .help(camera.problem ?? (camera.access == .noCamera ? "No camera found" : buttonTitle + " the mirror"))
        .accessibilityLabel("Camera mirror, " + buttonTitle)
    }

    private var fullBody: some View {
        ZStack(alignment: .bottom) {
            if camera.isRunning && camera.problem == nil {
                CameraPreviewView(layer: camera.previewLayer)
            } else {
                VStack(spacing: 7) {
                    Sym(name: camera.access == .noCamera ? "video.slash.fill" : "web.camera.fill", size: 18,
                        weight: .regular, color: .white.opacity(0.5))
                    Text("Mirror").font(.system(size: 11.5, weight: .semibold))
                    Text(detail).font(.system(size: 10)).foregroundColor(.white.opacity(0.5))
                        .multilineTextAlignment(.center).padding(.horizontal, 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 22)
            }
            if camera.access != .noCamera {
                Button(buttonTitle) { camera.toggle() }
                    .buttonStyle(FilledPillStyle(color: camera.isRunning ? .black.opacity(0.55) : .white.opacity(0.14), small: true))
                    .padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous))
    }

    private var detail: String {
        if let p = camera.problem { return p }
        switch camera.access {
        case .noCamera: return "No camera found"
        case .denied: return "Camera access is off"
        default: return "Check yourself before a call"
        }
    }

    private var buttonTitle: String {
        if camera.isRunning || camera.wantsOn { return "Turn off" }
        return camera.access == .denied ? "Open Settings" : "Turn on"
    }
}
