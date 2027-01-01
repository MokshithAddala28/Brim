import SwiftUI

/// The song's cover. Click it to turn it over and read the words; swipe it (two fingers, or drag) to skip.
struct CoverView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var swipe: CoverSwipe
    var size: CGFloat
    /// The playing app's icon, in the corner.
    var badge: NSImage?
    @StateObject private var hover = HoverFlag()

    var body: some View {
        let shown = vm.lyricsShown
        ZStack(alignment: .bottomTrailing) {
            ArtworkView(image: vm.nowPlaying.artwork, size: size, radius: NotchViewModel.innerRadius)
                // Leans in while it plays, and sits back when it's paused.
                .scaleEffect(vm.nowPlaying.isPlaying || shown ? 1 : 0.9)
                .animation(Motion.calm ? nil : .spring(response: 0.5, dampingFraction: 0.58), value: vm.nowPlaying.isPlaying)
                .overlay {
                    // Says what a click does, only while the pointer is on it.
                    ZStack {
                        Color.black.opacity(0.45)
                        Sym(name: shown ? "music.note" : vm.settings.lyrics == .off ? "arrow.up.forward" : "quote.bubble.fill", size: size * 0.24)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous))
                    .opacity(hover.on && swipe.offset == 0 ? 1 : 0)
                    .scaleEffect(hover.on ? 1 : 0.94)
                    .animation(Motion.glow, value: hover.on)
                }
                .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
                .rotation3DEffect(.degrees(shown ? 360 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            if let badge, !shown {
                Image(nsImage: badge).resizable().frame(width: 24, height: 24)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .offset(x: 6, y: 6)
            }
        }
        .offset(x: swipe.offset)
        .opacity(1 - min(0.85, Double(abs(swipe.offset) / size)))
        .contentShape(Rectangle())
        .onTapGesture { vm.coverClicked() }
        .gesture(DragGesture(minimumDistance: 5).onChanged { swipe.drag(to: $0.translation.width) }.onEnded { _ in swipe.letGo() })
        .background(GeometryReader { g in
            Color.clear
                .onAppear { swipe.frame = g.frame(in: .global) }
                .onChange(of: g.frame(in: .global)) { f in if swipe.offset == 0 { swipe.frame = f } }
        })
        .pointerHover(hover)
        .help(shown ? "Back to the song" : vm.settings.lyrics == .off ? "Open \(vm.nowPlaying.player?.rawValue ?? "the music app")" : "Turn it over for the words")
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(shown ? "Hide lyrics" : vm.settings.lyrics == .off ? "Open music app" : "Show lyrics")
    }
}

/// Follows the fingers over the cover, and skips once it's far enough.
final class CoverSwipe: ObservableObject {
    @Published private(set) var offset: CGFloat = 0
    /// Where the cover is in the panel, for the two-finger swipe.
    var frame: CGRect = .zero
    /// 1: next song, -1: the one before.
    var skip: (Int) -> Void = { _ in }
    static let enough: CGFloat = 32
    private var pull: CGFloat = 0
    /// Two fingers are on the trackpad, and they started on the cover.
    private(set) var isActive = false

    func begin(at p: CGPoint, allowed: Bool) { isActive = allowed && frame.contains(p) }
    func move(by dx: CGFloat) { drag(to: pull + dx) }

    func drag(to x: CGFloat) {
        let was = abs(pull) >= Self.enough
        pull = x
        // Heavier past the point where it skips.
        offset = abs(x) <= Self.enough ? x : (x < 0 ? -1 : 1) * (Self.enough + (abs(x) - Self.enough) * 0.25)
        if !was, abs(x) >= Self.enough { Haptic.coverSkips() }
    }

    func letGo() {
        isActive = false
        let way = pull <= -Self.enough ? 1 : pull >= Self.enough ? -1 : 0
        pull = 0
        guard way != 0 else {
            withAnimation(Motion.snap) { offset = 0 }
            return
        }
        skip(way)
        // Out on one side, the next one in from the other.
        withAnimation(.easeIn(duration: 0.12)) { offset = CGFloat(-way) * 70 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { self.offset = CGFloat(way) * 50 }
            withAnimation(Motion.island) { self.offset = 0 }
        }
    }
}

/// The other side of the cover: the words, following the song. Click a line to jump to it.
struct LyricsView: View {
    /// For the self-test: the words lit up right now.
    static var seen = ""
    @StateObject private var turns = SongTurns()
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var store: LyricsStore

    var body: some View {
        Group {
            if vm.settings.lyrics != .on {
                question
            } else {
                switch store.state {
                case .idle, .loading: message("Looking for the words…")
                case .missing: message("No words found for this one", "Maybe hum along?")
                case .offline:
                    VStack(spacing: 6) {
                        message("Couldn't reach lrclib.net").frame(maxHeight: 20)
                        Button("Try Again") { store.retry() }.buttonStyle(FilledPillStyle(color: .white.opacity(0.14), small: true))
                    }
                case .found(let l):
                    if l.isInstrumental { message("No words in this one", "Just the music.") } else if l.isSynced { synced(l) } else { plain(l) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Asked once, right where the words will be. Nothing goes online before someone says yes.
    private var question: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Sing along?").font(.system(size: 14, weight: .bold))
            Text("Brim can look up the words at lrclib.net, a free lyrics library. It sends the song, artist, album and length, and nothing about you.")
                .font(.system(size: 11)).foregroundColor(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Show Lyrics") { vm.settings.lyrics = .on }.buttonStyle(FilledPillStyle(color: .white, textColor: .black, small: true))
                Button("No Thanks") { vm.settings.lyrics = .off; vm.setLyricsOpen(false) }.buttonStyle(FilledPillStyle(color: .white.opacity(0.14), small: true))
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func message(_ title: String, _ detail: String? = nil) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.8))
            if let detail { Text(detail).font(.system(size: 11)).foregroundColor(.white.opacity(0.5)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func synced(_ l: Lyrics) -> some View {
        let _ = turns.wait(for: l.turns(), in: vm.nowPlaying)
        return LyricLines(lyrics: l, now: l.index(at: vm.nowPlaying.position(at: Date()))) { vm.nowPlaying.seek(to: $0) }
            .equatable()
    }

    private func plain(_ l: Lyrics) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            Text(l.lines.map(\.text).joined(separator: "\n"))
                .font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.85)).lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
        }
        .mask(LyricLines.fade)
    }
}

/// Wakes its view exactly when the next words begin, and not in between.
private final class SongTurns: ObservableObject {
    private var timer: Timer?

    /// Call it from the view's body: anything that changes about the song draws the view again, and so sets this again.
    func wait(for turns: [Double], in np: NowPlaying) {
        timer?.invalidate()
        timer = nil
        let at = np.position(at: Date())
        guard np.isPlaying, let next = turns.first(where: { $0 > at }) else { return }
        // A hair later, so the words have surely begun by then.
        let t = Timer(timeInterval: next - at + 0.005, repeats: false) { [weak self] _ in self?.objectWillChange.send() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit { timer?.invalidate() }
}

/// Every line, with the one being sung lit up in the middle.
private struct LyricLines: View, Equatable {
    let lyrics: Lyrics
    let now: Int?
    let jump: (Double) -> Void

    /// Drawn again only when the line changes, not at every tick.
    static func == (a: LyricLines, b: LyricLines) -> Bool { a.now == b.now && a.lyrics == b.lyrics }

    static let fade = LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.28),
                                             .init(color: .black, location: 0.72), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom)

    var body: some View {
        let _ = LyricsView.seen = now.map { lyrics.lines[$0].text } ?? ""
        ScrollViewReader { scroll in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(lyrics.lines.indices, id: \.self) { i in line(i).id(i) }
                }
                .padding(.vertical, 40)
            }
            .onAppear { scroll.scrollTo(now ?? 0, anchor: .center) }
            .onChange(of: now) { i in withAnimation(Motion.calm ? .easeOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.8)) { scroll.scrollTo(i ?? 0, anchor: .center) } }
        }
        .mask(Self.fade)
    }

    private func line(_ i: Int) -> some View {
        let sung = i == now
        return Button { jump(lyrics.lines[i].time) } label: {
            Text(lyrics.lines[i].text.isEmpty ? "♪" : lyrics.lines[i].text)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.white.opacity(sung ? 1 : 0.32))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(sung ? 1 : 0.93, anchor: .leading)
        .animation(Motion.calm ? .easeOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.7), value: sung)
    }
}

/// The line being sung, under the closed notch.
struct LyricCaption: View {
    @ObservedObject var vm: NotchViewModel
    @StateObject private var turns = SongTurns()
    @ObservedObject var store: LyricsStore

    var body: some View {
        // About how many letters fit between the island's edges.
        let most = max(12, Int((vm.collapsedSize.width - 2 * max(0, vm.topRadius) - 32) / 6.4))
        let _ = turns.wait(for: store.lyrics?.turns(most: most) ?? [], in: vm.nowPlaying)
        let words = store.lyrics?.caption(at: vm.nowPlaying.position(at: Date()), most: most) ?? "♪"
        let _ = LyricsView.seen = words
        Text(words)
            .font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            .id(words)
            .transition(.asymmetric(insertion: .melt(scale: 0.9, blur: 4, shift: CGSize(width: 0, height: 9)),
                                    removal: .melt(scale: 0.9, blur: 4, shift: CGSize(width: 0, height: -9))))
            .frame(maxWidth: .infinity)
            .animation(Motion.page, value: words)
    }
}

/// How far into the song it is. Drag it, or click anywhere on it, to go there.
struct SongScrubber: View {
    @ObservedObject var np: NowPlaying
    var showsTimes = false
    @StateObject private var hand = Hand()
    @StateObject private var hover = HoverFlag()

    final class Hand: ObservableObject { @Published var at: Double? }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let at = hand.at ?? np.position(at: ctx.date)
            HStack(spacing: 6) {
                if showsTimes { time(at, .leading) }
                bar(at)
                if showsTimes { time(np.duration, .trailing) }
            }
        }
        .frame(height: 12)
        .opacity(np.duration > 0 ? 1 : 0) // radio has no end
        .allowsHitTesting(np.duration > 0)
    }

    private func bar(_ at: Double) -> some View {
        GeometryReader { g in
            let w = max(1, g.size.width)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(Color.white).frame(width: np.duration > 0 ? w * at / np.duration : 0)
            }
            .frame(height: hand.at != nil ? 9 : hover.on ? 7 : 4)
            .animation(Motion.snap, value: hover.on)
            .animation(Motion.snap, value: hand.at != nil)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in hand.at = Double(min(1, max(0, v.location.x / w))) * np.duration }
                .onEnded { _ in if let t = hand.at { np.seek(to: t) }; hand.at = nil })
        }
        .pointerHover(hover)
        .accessibilityElement()
        .accessibilityLabel("Song position")
        .accessibilityValue("\(TimeFormat.song(at)) of \(TimeFormat.song(np.duration))")
        .accessibilityAdjustableAction { np.seek(to: at + ($0 == .increment ? 10 : -10)) }
    }

    private func time(_ t: Double, _ side: Alignment) -> some View {
        Text(TimeFormat.song(t))
            .font(.system(size: 9.5, weight: .medium).monospacedDigit()).foregroundColor(.white.opacity(0.45))
            .lineLimit(1).fixedSize()
            .frame(minWidth: 22, alignment: side)
    }
}
