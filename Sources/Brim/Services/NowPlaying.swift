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

    var hasTrack: Bool { player != nil && !title.isEmpty }

    /// Self-test only: show a made-up track.
    func debugSample() {
        player = .music; title = "Northern Lights"; artist = "The Sample Band"; album = "Quiet Hours"; isPlaying = true
        duration = 214; basePosition = 63; baseDate = Date()
        artwork = NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in
            NSGradient(colors: [.systemTeal, .systemIndigo])?.draw(in: r, angle: -45); return true
        }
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
            loadArtwork(p, key: key)
        }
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
}
