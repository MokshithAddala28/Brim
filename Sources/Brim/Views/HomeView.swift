import SwiftUI

struct HomeView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var settings = Settings.shared

    var body: some View {
        switch settings.panelSize {
        case .small:
            // One short row: the whole island stays small.
            HStack(spacing: 10) {
                NowPlayingCard(vm: vm, np: vm.nowPlaying, mini: true)
                if !vm.lyricsShown {
                    Hairline()
                    if settings.compactCard == .camera {
                        CameraCard(camera: vm.camera).frame(width: 112)
                    } else {
                        MiniTimerCard(pomo: vm.pomodoro).frame(width: 98)
                    }
                }
            }
        case .medium:
            // Music and a square camera mirror; the calendar has its own tab.
            HStack(spacing: 16) {
                NowPlayingCard(vm: vm, np: vm.nowPlaying)
                if !vm.lyricsShown {
                    CameraCard(camera: vm.camera).frame(width: 100, height: 100)
                        .transition(.melt(scale: 0.8, shift: CGSize(width: 40, height: 0)))
                }
            }
        }
    }
}

/// Timer ring and a start/pause button side by side, for the Compact page.
struct MiniTimerCard: View {
    @ObservedObject var pomo: PomodoroTimer

    var body: some View {
        HStack(spacing: 6) {
            TimerRing(pomo: pomo, size: 60, lineWidth: 4)
            IconButton(symbol: pomo.isRunning ? "pause.fill" : "play.fill", size: 13) { pomo.toggle() }
                .accessibilityLabel(pomo.isRunning ? "Pause timer" : (pomo.isActive ? "Resume timer" : "Start timer"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(pomo.phase.rawValue)
    }
}

struct NowPlayingCard: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var np: NowPlaying
    /// Compact page: one row with a thin progress bar.
    var mini = false

    var body: some View {
        Card {
            if np.hasTrack {
                HStack(spacing: mini ? 9 : 12) {
                    CoverView(vm: vm, swipe: vm.coverSwipe, size: mini ? 64 : 80, badge: mini ? nil : playerIcon)
                    if vm.lyricsShown {
                        LyricsView(vm: vm, store: vm.lyrics).padding(.leading, 4)
                            .compositingGroup()
                            .transition(.asymmetric(insertion: .melt(scale: 0.92, shift: CGSize(width: 24, height: 0), anchor: .leading).animation(Motion.page.delay(0.1)),
                                                    removal: .opacity.animation(.easeOut(duration: 0.1))))
                    } else if mini {
                        miniDetails.transition(Self.words)
                    } else {
                        details.transition(Self.words)
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .contextMenu { menu }
            } else if mini {
                HStack(spacing: 8) {
                    Sym(name: "music.note.list", size: 15, weight: .regular, color: .white.opacity(0.4))
                    Text("Nothing playing").font(.system(size: 12, weight: .semibold)).foregroundColor(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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

    /// Out of the way before the lyrics come in, and back once they've gone.
    private static var words: AnyTransition {
        .asymmetric(insertion: .melt(scale: 0.95, anchor: .leading).animation(Motion.page.delay(0.1)),
                    removal: .melt(scale: 0.95, anchor: .leading).animation(.easeOut(duration: 0.1)))
    }

    private var miniDetails: some View {
        Group {
            VStack(alignment: .leading, spacing: 2) {
                Text(np.title).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Text(np.artist).font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                SongScrubber(np: np)
            }
            HStack(spacing: 2) { transport }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A long title gets a second line where the album would be.
            ViewThatFits(in: .vertical) {
                names(titleLines: 1, album: true)
                names(titleLines: 2, album: false)
                names(titleLines: 1, album: false)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            SongScrubber(np: np, showsTimes: true)
            HStack(spacing: 0) {
                IconButton(symbol: "shuffle", size: 10, color: tint(np.shuffle == true)) { np.toggleShuffle() }
                    .help("Shuffle").accessibilityLabel("Shuffle").accessibilityValue(np.shuffle == true ? "on" : "off")
                Spacer(minLength: 0)
                transport
                Spacer(minLength: 0)
                IconButton(symbol: np.repeats == .one ? "repeat.1" : "repeat", size: 10, color: tint((np.repeats ?? .off) != .off)) { np.cycleRepeat() }
                    .help(repeatText).accessibilityLabel(repeatText)
                if let f = np.favorite {
                    IconButton(symbol: f ? "heart.fill" : "heart", size: 10, color: f ? .pink : .white.opacity(0.45)) { np.toggleFavorite() }
                        .help(f ? "One of your favorites" : "Add to your favorites").accessibilityLabel("Favorite").accessibilityValue(f ? "yes" : "no")
                }
            }
            .padding(.horizontal, -7)
        }
        .padding(.vertical, 1)
    }

    /// Fixed heights, so `ViewThatFits` picks by what the title needs.
    private func names(titleLines: Int, album: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(np.title).font(.system(size: 13, weight: .bold)).lineLimit(titleLines)
            Text(np.artist).font(.system(size: 11.5, weight: .medium)).foregroundColor(.white.opacity(0.75)).lineLimit(1)
            if album, !np.album.isEmpty {
                Text(np.album).font(.system(size: 11)).foregroundColor(.white.opacity(0.45)).lineLimit(1)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var transport: some View {
        IconButton(symbol: "backward.end.fill", size: 11) { np.previous() }.accessibilityLabel("Previous song")
        IconButton(symbol: np.isPlaying ? "pause.fill" : "play.fill", size: 14) { np.playPause() }.accessibilityLabel(np.isPlaying ? "Pause" : "Play")
        IconButton(symbol: "forward.end.fill", size: 11) { np.next() }.accessibilityLabel("Next song")
    }

    private func tint(_ on: Bool) -> Color { on ? .pink : .white.opacity(0.45) }

    private var repeatText: String {
        switch np.repeats ?? .off {
        case .off: return "Repeat is off"
        case .all: return "Repeating everything"
        case .one: return "Repeating this song"
        }
    }

    /// Everything the buttons do, also in Compact, where there's no room for them all.
    @ViewBuilder private var menu: some View {
        Button(np.shuffle == true ? "Turn Off Shuffle" : "Shuffle") { np.toggleShuffle() }
        Button(repeatText) { np.cycleRepeat() }
        if let f = np.favorite { Button(f ? "Remove from Favorites" : "Add to Favorites") { np.toggleFavorite() } }
        Divider()
        if vm.settings.lyrics != .off { Button(vm.lyricsShown ? "Hide Lyrics" : "Show Lyrics") { vm.setLyricsOpen(!vm.lyricsShown) } }
        Button("Open \(np.player?.rawValue ?? "Music")") { np.openPlayer() }
    }

    /// The playing app's icon, badged on the artwork.
    private var playerIcon: NSImage? {
        guard let id = np.player?.bundleID,
              !SelfTest.noIcons, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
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
                    SwapSym(name: camera.access == .noCamera || camera.access == .denied ? "video.slash.fill" : "web.camera.fill",
                        size: 16, color: .white.opacity(0.55))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .animation(Motion.page, value: camera.isRunning)
        .disabled(camera.access == .noCamera)
        .help(camera.problem ?? (camera.access == .noCamera ? "No camera found" : buttonTitle + " the mirror"))
        .accessibilityLabel("Camera mirror, " + buttonTitle)
    }

    private var buttonTitle: String {
        if camera.isRunning || camera.wantsOn { return "Turn off" }
        return camera.access == .denied ? "Open Settings" : "Turn on"
    }
}
