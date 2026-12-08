import SwiftUI

struct HomeView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var settings = Settings.shared

    var body: some View {
        HStack(spacing: 10) {
            NowPlayingCard(np: vm.nowPlaying, compact: settings.showCamera)
            PomodoroCard(pomo: vm.pomodoro).frame(width: 206)
            if settings.showCamera {
                CameraCard(camera: vm.camera).frame(width: 150)
            }
        }
    }
}

struct NowPlayingCard: View {
    @ObservedObject var np: NowPlaying
    var compact: Bool

    var body: some View {
        Card {
            if np.hasTrack {
                HStack(spacing: 12) {
                    ArtworkView(image: np.artwork, size: compact ? 76 : 96, radius: 14)
                        .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(np.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        Text(np.artist).font(.system(size: 11.5)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                        progress
                        HStack(spacing: compact ? 8 : 14) {
                            IconButton(symbol: "backward.fill") { np.previous() }
                            IconButton(symbol: np.isPlaying ? "pause.fill" : "play.fill", size: 18) { np.playPause() }
                            IconButton(symbol: "forward.fill") { np.next() }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    Sym(name: "music.note.list", size: 26, weight: .regular, color: .white.opacity(0.4))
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

struct PomodoroCard: View {
    @ObservedObject var pomo: PomodoroTimer
    @ObservedObject var settings = Settings.shared

    var body: some View {
        let color = pomo.phase.color
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Sym(name: pomo.phase.symbol, size: 11, color: color)
                    Text(headline).font(.system(size: 11.5, weight: .semibold)).foregroundColor(color).lineLimit(1)
                    Spacer(minLength: 0)
                    sessionDots(color)
                }
                HStack(spacing: 12) {
                    ZStack {
                        Circle().stroke(color.opacity(0.2), lineWidth: 6)
                        Circle().trim(from: 0, to: max(0.001, pomo.progress))
                            .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.5), value: pomo.remaining)
                        Text(TimeFormat.clock(pomo.remaining))
                            .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                    }
                    .frame(width: 74, height: 74)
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

    var body: some View {
        ZStack(alignment: .bottom) {
            if camera.isRunning && camera.problem == nil {
                CameraPreviewView(layer: camera.previewLayer)
            } else {
                VStack(spacing: 7) {
                    Sym(name: camera.access == .noCamera ? "video.slash.fill" : "web.camera.fill", size: 24,
                        weight: .regular, color: .white.opacity(0.5))
                    Text("Mirror").font(.system(size: 12, weight: .semibold))
                    Text(detail).font(.system(size: 10)).foregroundColor(.white.opacity(0.5))
                        .multilineTextAlignment(.center).padding(.horizontal, 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 26)
            }
            if camera.access != .noCamera {
                Button(buttonTitle) { camera.toggle() }
                    .buttonStyle(FilledPillStyle(color: camera.isRunning ? .black.opacity(0.55) : .white.opacity(0.14), small: true))
                    .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
