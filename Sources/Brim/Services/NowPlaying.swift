import AppKit

enum Script {
    /// macOS waits two minutes for an app that doesn't answer, and Brim with it.
    static func limited(_ source: String) -> String { "with timeout of 2 seconds\n\(source)\nend timeout" }

    @discardableResult
    static func run(_ source: String) -> NSAppleEventDescriptor? {
        if SelfTest.isActive { return nil } // tests never control the real music apps
        if Setup.isPending { return nil } // the setup window asks first
        var error: NSDictionary?
        let result = NSAppleScript(source: limited(source))?.executeAndReturnError(&error)
        return error == nil ? result : nil
    }
}

/// What Brim says to the music apps beyond play and skip.
enum PlayerScript {
    /// Shuffle, repeat, and whether the song is a favorite ("" if it can't be one).
    /// Apple renamed "loved" to "favorited" in macOS 14, and a script with a word the app doesn't know won't run at all.
    static func extras(_ p: NowPlaying.Player, favorite word: String) -> String {
        switch p {
        case .music:
            return """
            tell application "Music"
                set f to ""
                try
                    set f to (\(word) of current track) as string
                end try
                return {shuffle enabled, (song repeat as string), f}
            end tell
            """
        case .spotify:
            return "tell application \"Spotify\" to return {shuffling, repeating}"
        }
    }

    static func shuffle(_ p: NowPlaying.Player, _ on: Bool) -> String {
        "set \(p == .music ? "shuffle enabled" : "shuffling") to \(on)"
    }

    static func repeats(_ p: NowPlaying.Player, _ r: NowPlaying.Repeat) -> String {
        p == .music ? "set song repeat to \(r.rawValue)" : "set repeating to \(r != .off)"
    }

    static func favorite(_ on: Bool, word: String) -> String { "set \(word) of current track to \(on)" }

    /// In thousandths, so no Mac's decimal comma gets in the way.
    static func seek(_ seconds: Double) -> String { "set player position to (\(Int(max(0, seconds) * 1000)) / 1000)" }
}

/// Tracks Apple Music and Spotify. Updates are event-driven: both apps post a
/// distributed notification when playback changes, so nothing polls.
final class NowPlaying: ObservableObject {
    enum Player: String {
        case music = "Music", spotify = "Spotify"
        var bundleID: String { self == .music ? "com.apple.Music" : "com.spotify.client" }
    }

    @Published private(set) var player: Player?
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var album = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var duration: Double = 0
    @Published private(set) var basePosition: Double = 0
    @Published private(set) var baseDate = Date()
    private var artworkKey = ""

    enum Repeat: String { case off, all, one }
    /// nil until the player has said. Only read while the notch is open.
    @Published private(set) var shuffle: Bool?
    @Published private(set) var repeats: Repeat?
    /// Apple Music only; nil for a song that can't be a favorite.
    @Published private(set) var favorite: Bool?
    private var favoriteWord = "favorited"
    /// Set by the view model while the notch is open.
    var isWatched = false {
        didSet { if isWatched, !oldValue { DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self.refreshExtras() } } }
    }

    var hasTrack: Bool { player != nil && !title.isEmpty }

    private var isSample = false

    /// Self-test only: show a made-up track.
    func debugSample() {
        isSample = true
        player = .music; title = "Northern Lights"; artist = "The Sample Band"; album = "Quiet Hours"; isPlaying = true
        duration = 214; basePosition = 63; baseDate = Date()
        shuffle = false; repeats = .all; favorite = true
        artwork = NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in
            NSGradient(colors: [.systemTeal, .systemIndigo])?.draw(in: r, angle: -45); return true
        }
    }

    /// Self-test only.
    func debugSet(title: String? = nil, album: String? = nil, position: Double? = nil, playing: Bool? = nil) {
        if let title { self.title = title }
        if let album { self.album = album }
        if let position { basePosition = position; baseDate = Date() }
        if let playing { isPlaying = playing }
    }

    init() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(musicChanged), name: .init("com.apple.Music.playerInfo"), object: nil)
        dnc.addObserver(self, selector: #selector(spotifyChanged), name: .init("com.spotify.client.PlaybackStateChanged"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appQuit(_:)),
                                                          name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        DispatchQueue.main.async { self.resync() }
    }

    @objc private func musicChanged() { refresh(.music) }
    @objc private func spotifyChanged() { refresh(.spotify) }
    @objc private func appQuit(_ n: Notification) {
        let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let p = player, app?.bundleIdentifier == p.bundleID { clear() }
    }

    func position(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        let p = isPlaying ? basePosition + date.timeIntervalSince(baseDate) : basePosition
        return min(max(0, p), duration)
    }

    /// Re-read state from whichever players are running (never launches one).
    func resync() {
        if isSample { return }
        if let p = player { refresh(p) } else {
            refresh(.spotify)
            if !isPlaying { refresh(.music) }
        }
    }

    private func isRunning(_ p: Player) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: p.bundleID).isEmpty
    }

    private func refresh(_ p: Player) {
        guard isRunning(p) else { if player == p { clear() }; return }
        let src = """
        tell application "\(p.rawValue)"
            if player state is stopped then return {"", "", "stopped", 0, 0, ""}
            set t to current track
            return {name of t, artist of t, (player state as string), duration of t, player position, album of t}
        end tell
        """
        guard let d = Script.run(src), d.numberOfItems >= 5 else { return }
        let state = d.atIndex(3)?.stringValue ?? ""
        if state == "stopped" { if player == p { clear() }; return }
        let playing = state == "playing"
        // Don't let a paused app steal the island from one that's playing.
        if !playing, let cur = player, cur != p, isPlaying { return }

        player = p
        title = d.atIndex(1)?.stringValue ?? ""
        artist = d.atIndex(2)?.stringValue ?? ""
        album = d.numberOfItems >= 6 ? d.atIndex(6)?.stringValue ?? "" : ""
        isPlaying = playing
        var dur = d.atIndex(4)?.doubleValue ?? 0
        if p == .spotify { dur /= 1000 }
        duration = dur
        basePosition = d.atIndex(5)?.doubleValue ?? 0
        baseDate = Date()

        let key = "\(p.rawValue)|\(title)|\(artist)"
        if key != artworkKey {
            artworkKey = key
            artwork = nil
            favorite = nil
            loadArtwork(p, key: key)
        }
        if isWatched { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.refreshExtras() } }
    }

    private func refreshExtras() {
        guard isWatched, let p = player, isRunning(p) else { return }
        var d = Script.run(PlayerScript.extras(p, favorite: favoriteWord))
        if d == nil, p == .music {
            let other = favoriteWord == "favorited" ? "loved" : "favorited"
            d = Script.run(PlayerScript.extras(p, favorite: other))
            if d != nil { favoriteWord = other }
        }
        guard let d, d.numberOfItems >= 2 else { return }
        // Only what changed, so the island isn't drawn again for nothing.
        let s = d.atIndex(1)?.booleanValue
        let r: Repeat? = p == .music ? d.atIndex(2)?.stringValue.flatMap { Repeat(rawValue: $0) } : d.atIndex(2)?.booleanValue == true ? .all : .off
        let f: Bool? = p == .music ? d.atIndex(3)?.stringValue.flatMap { Bool($0) } : nil
        if shuffle != s { shuffle = s }
        if repeats != r { repeats = r }
        if favorite != f { favorite = f }
    }

    private func loadArtwork(_ p: Player, key: String) {
        switch p {
        case .music:
            let src = """
            tell application "Music"
                try
                    return raw data of artwork 1 of current track
                end try
            end tell
            """
            if let data = Script.run(src)?.data, let img = NSImage(data: data) { artwork = img }
        case .spotify:
            guard let s = Script.run("tell application \"Spotify\" to return artwork url of current track")?.stringValue,
                  let url = URL(string: s) else { return }
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let data, let img = NSImage(data: data) else { return }
                DispatchQueue.main.async {
                    if self?.artworkKey == key { self?.artwork = img }
                }
            }.resume()
        }
    }

    private func clear() {
        player = nil; title = ""; artist = ""; album = ""; isPlaying = false
        artwork = nil; artworkKey = ""; duration = 0; basePosition = 0
        shuffle = nil; repeats = nil; favorite = nil
    }

    // MARK: Controls

    private func send(_ command: String) {
        guard let p = player, isRunning(p) else { return }
        Script.run("tell application \"\(p.rawValue)\" to \(command)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.refresh(p) }
    }

    func playPause() { send("playpause") }
    func next() { send("next track") }
    func previous() { send("previous track") }

    // These show the new state right away; the player's own answer follows.

    func seek(to seconds: Double) {
        basePosition = min(max(0, seconds), duration); baseDate = Date()
        send(PlayerScript.seek(basePosition))
    }

    func toggleShuffle() {
        guard let p = player else { return }
        let on = !(shuffle ?? false)
        shuffle = on
        send(PlayerScript.shuffle(p, on))
    }

    /// Off, all, one. Spotify only knows on and off.
    func cycleRepeat() {
        guard let p = player else { return }
        let next: Repeat
        switch repeats ?? .off {
        case .off: next = .all
        case .all: next = p == .music ? .one : .off
        case .one: next = .off
        }
        repeats = next
        send(PlayerScript.repeats(p, next))
    }

    func toggleFavorite() {
        guard player == .music, let f = favorite else { return }
        favorite = !f
        send(PlayerScript.favorite(!f, word: favoriteWord))
    }

    func openPlayer() {
        guard let id = player?.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
