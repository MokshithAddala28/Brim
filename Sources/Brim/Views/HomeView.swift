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

    /// The Standard page, also the top half of the Large one: music, the next few
    /// days, and a round timer or mirror. No dividers; spacing separates them.
    private var mainRow: some View {
        HStack(spacing: 18) {
            NowPlayingCard(np: vm.nowPlaying)
            CalendarGlance(cal: vm.calendar).frame(width: 224)
            Group {
                if settings.compactCard == .camera {
                    CameraCard(camera: vm.camera).clipShape(Circle())
                } else {
                    RoundTimer(pomo: vm.pomodoro)
                }
            }
            .frame(width: 82, height: 82)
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
                HStack(spacing: 14) {
                    ZStack(alignment: .bottomTrailing) {
                        ArtworkView(image: np.artwork, size: 92, radius: 10)
                            .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                        if let icon = playerIcon {
                            Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                                .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                                .offset(x: 7, y: 7)
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(np.title).font(.system(size: 15, weight: .bold)).lineLimit(2)
                        Text(np.artist).font(.system(size: 12.5, weight: .medium)).foregroundColor(.white.opacity(0.75)).lineLimit(1)
                        if !np.album.isEmpty {
                            Text(np.album).font(.system(size: 12.5)).foregroundColor(.white.opacity(0.45)).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 12) {
                            IconButton(symbol: "backward.end.fill", size: 13) { np.previous() }
                            IconButton(symbol: np.isPlaying ? "pause.fill" : "play.fill", size: 17) { np.playPause() }
                            IconButton(symbol: "forward.end.fill", size: 13) { np.next() }
                        }
                        .padding(.leading, -6)
                    }
                    .padding(.vertical, 2)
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

/// Big month, the five days around today, and the selected day's first events.
struct CalendarGlance: View {
    @ObservedObject var cal: CalendarStore
    static let blue = Color(red: 0.04, green: 0.52, blue: 1)

    var body: some View {
        let c = Calendar.current
        let today = c.startOfDay(for: Date())
        let days = (-2...2).compactMap { c.date(byAdding: .day, value: $0, to: today) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 0) {
                Text(cal.selectedDay, format: .dateTime.month(.abbreviated))
                    .font(.system(size: 26, weight: .bold))
                    .frame(width: 62, alignment: .leading)
                ForEach(days, id: \.self) { d in day(d, today: today).frame(maxWidth: .infinity) }
            }
            agenda.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.top, 2)
    }

    private func day(_ d: Date, today: Date) -> some View {
        let c = Calendar.current
        let selected = c.isDate(d, inSameDayAs: cal.selectedDay)
        let weekend = c.isDateInWeekend(d)
        return Button { cal.selectedDay = d } label: {
            VStack(spacing: 1) {
                Text(d, format: .dateTime.weekday(.abbreviated))
                    .font(.system(size: 9, weight: .semibold)).textCase(.uppercase)
                    .foregroundColor(selected ? Self.blue : .white.opacity(0.4))
                Text(d, format: .dateTime.day(.twoDigits))
                    .font(.system(size: 18, weight: .bold).monospacedDigit())
                    .foregroundColor(selected ? Self.blue : weekend ? Color(red: 1, green: 0.4, blue: 0.4).opacity(0.8) : .white)
                Circle().fill(cal.hasEvents(on: d) ? Self.blue : .clear).frame(width: 4, height: 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(d, format: .dateTime.weekday(.wide).day().month(.wide)))
    }

    @ViewBuilder private var agenda: some View {
        let events = cal.eventsForSelectedDay
        if cal.eventAccess != .granted {
            empty("calendar.badge.exclamationmark", "Calendar access is off")
        } else if events.isEmpty {
            empty("calendar.badge.checkmark",
                  Calendar.current.isDateInToday(cal.selectedDay) ? "Nothing for today" : "Nothing this day")
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(events.prefix(2)) { e in
                    HStack(spacing: 7) {
                        Capsule().fill(e.color).frame(width: 3, height: 14)
                        Text(e.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(e.isAllDay ? "All day" : e.start.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundColor(.white.opacity(0.5))
                    }
                }
                if events.count > 2 {
                    Text("+\(events.count - 2) more").font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(0.4))
                }
            }
        }
    }

    private func empty(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 7) {
            Sym(name: symbol, size: 14, weight: .regular, color: .white.opacity(0.4))
            Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundColor(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Pomodoro as one ring: tap to start or pause.
struct RoundTimer: View {
    @ObservedObject var pomo: PomodoroTimer

    var body: some View {
        let color = pomo.phase.color
        Button { pomo.toggle() } label: {
            ZStack {
                Circle().fill(Color.white.opacity(0.06))
                Circle().stroke(color.opacity(0.2), lineWidth: 5)
                Circle().trim(from: 0, to: max(0.001, pomo.progress))
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.5), value: pomo.remaining)
                VStack(spacing: 2) {
                    Text(TimeFormat.clock(pomo.remaining))
                        .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                    Sym(name: pomo.isRunning ? "pause.fill" : "play.fill", size: 9, color: color)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .help(pomo.phase.rawValue + (pomo.isRunning ? ": click to pause" : ": click to start"))
        .accessibilityLabel(pomo.isRunning ? "Pause timer" : "Start timer")
    }
}
