import SwiftUI

struct HomeView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var settings = Settings.shared

    var body: some View {
        switch settings.panelSize {
        case .small:
            // One short row: the whole island stays small.
            HStack(spacing: 10) {
                NowPlayingCard(np: vm.nowPlaying, mini: true)
                Hairline()
                if settings.compactCard == .camera {
                    CameraCard(camera: vm.camera).frame(width: 112)
                } else {
                    MiniTimerCard(pomo: vm.pomodoro).frame(width: 98)
                }
            }
        case .medium:
            // Music and the calendar, like the reference pictures: no dividers, spacing separates them.
            HStack(spacing: 16) {
                NowPlayingCard(np: vm.nowPlaying)
                CalendarGlance(cal: vm.calendar).frame(width: 218)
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
            .frame(width: 60, height: 60)
            IconButton(symbol: pomo.isRunning ? "pause.fill" : "play.fill", size: 13) { pomo.toggle() }
                .accessibilityLabel(pomo.isRunning ? "Pause timer" : (pomo.isActive ? "Resume timer" : "Start timer"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(pomo.phase.rawValue)
    }
}

struct NowPlayingCard: View {
    @ObservedObject var np: NowPlaying
    /// Compact page: one row with a thin progress bar.
    var mini = false

    var body: some View {
        Card {
            if np.hasTrack && mini {
                HStack(spacing: 9) {
                    ArtworkView(image: np.artwork, size: 64, radius: NotchViewModel.innerRadius)
                        .shadow(color: .black.opacity(0.4), radius: 5, y: 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(np.title).font(.system(size: 13, weight: .bold)).lineLimit(1)
                        Text(np.artist).font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                        progress
                    }
                    HStack(spacing: 2) {
                        IconButton(symbol: "backward.end.fill", size: 11) { np.previous() }
                        IconButton(symbol: np.isPlaying ? "pause.fill" : "play.fill", size: 14) { np.playPause() }
                        IconButton(symbol: "forward.end.fill", size: 11) { np.next() }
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
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        ArtworkView(image: np.artwork, size: 80, radius: NotchViewModel.innerRadius)
                            .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
                        if let icon = playerIcon {
                            Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                                .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                                .offset(x: 6, y: 6)
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(np.title).font(.system(size: 13, weight: .bold)).lineLimit(2)
                        Text(np.artist).font(.system(size: 11.5, weight: .medium)).foregroundColor(.white.opacity(0.75)).lineLimit(1)
                            .padding(.top, 1)
                        if !np.album.isEmpty {
                            Text(np.album).font(.system(size: 11.5)).foregroundColor(.white.opacity(0.45)).lineLimit(1)
                        }
                        Spacer(minLength: 2)
                        HStack(spacing: 8) {
                            IconButton(symbol: "backward.end.fill", size: 11) { np.previous() }
                            IconButton(symbol: np.isPlaying ? "pause.fill" : "play.fill", size: 14) { np.playPause() }
                            IconButton(symbol: "forward.end.fill", size: 11) { np.next() }
                        }
                        .padding(.leading, -6)
                    }
                    .padding(.vertical, 1)
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 5) {
                    Sym(name: "music.note.list", size: 18, weight: .regular, color: .white.opacity(0.4))
                    Text("Nothing playing").font(.system(size: 12.5, weight: .semibold))
                    Text("Play something in Music or Spotify.")
                        .font(.system(size: 11)).foregroundColor(.white.opacity(0.5)).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The playing app's icon, badged on the artwork.
    private var playerIcon: NSImage? {
        guard let id = np.player?.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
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
            }
        }
    }
}

struct CameraCard: View {
    @ObservedObject var camera: CameraPreview
    /// No words: the whole card turns the mirror on and off.
    var body: some View {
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

    private var buttonTitle: String {
        if camera.isRunning || camera.wantsOn { return "Turn off" }
        return camera.access == .denied ? "Open Settings" : "Turn on"
    }
}

/// Big month beside the week (two-finger swipe moves day by day, like the Calendar
/// tab), then the selected day's first events.
struct CalendarGlance: View {
    @ObservedObject var cal: CalendarStore
    static let blue = Color(red: 0.04, green: 0.52, blue: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                Text(cal.selectedDay, format: .dateTime.month(.abbreviated))
                    .font(.system(size: 21, weight: .bold))
                    .fixedSize()
                WeekStrip(cal: cal, narrow: true)
            }
            agenda.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private var agenda: some View {
        let events = cal.eventsForSelectedDay
        if cal.eventAccess != .granted {
            empty("calendar.badge.exclamationmark", "Calendar access is off")
        } else if events.isEmpty {
            empty("calendar.badge.checkmark",
                  Calendar.current.isDateInToday(cal.selectedDay) ? "Nothing for today" : "Nothing this day")
        } else {
            FadingScroll {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(events) { e in
                        HStack(spacing: 6) {
                            Capsule().fill(e.color).frame(width: 3, height: 13)
                            Text(e.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(e.isAllDay ? "All day" : e.start.formatted(date: .omitted, time: .shortened))
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundColor(.white.opacity(0.5))
                        }
                    }
                }
            }
        }
    }

    private func empty(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Sym(name: symbol, size: 13, weight: .regular, color: .white.opacity(0.4))
            Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundColor(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
