import AppKit

/// Lyrics, skipping, shuffle and the rest, with made-up songs and answers: no music app and no network.
enum SelfTestMusic {
    static let sample = """
    [ar:The Sample Band]
    [00:08.00] Northern lights above the harbour
    [00:13.50] Paper boats are drifting home
    [00:19.00]
    [00:21.00] Leave the window open for me
    [00:26.00] I'll be there before the snow has settled on the rooftops of the town
    [00:35.00] Quiet hours, quiet hours
    [00:41.00] Count the colours, one by one
    """

    static func json(_ synced: String?, plain: String? = nil, duration: Double = 214, instrumental: Bool = false) -> [String: Any] {
        ["id": 1, "trackName": "Northern Lights", "artistName": "The Sample Band", "albumName": "Quiet Hours", "duration": duration,
         "instrumental": instrumental, "plainLyrics": plain ?? NSNull(), "syncedLyrics": synced ?? NSNull()]
    }

    static func data(_ o: Any) -> Data { (try? JSONSerialization.data(withJSONObject: o)) ?? Data() }

    static func run(_ parts: [String], vm: NotchViewModel) -> String {
        let np = vm.nowPlaying, store = vm.lyrics
        func check(_ name: String, _ ok: Bool, _ got: Any = "") -> String { "\(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : ": \(got)")\n" }
        switch parts.first ?? "" {
        case "answer": // what lrclib.net "says" from now on: synced | plain | none | offline | instrumental
            let kind = parts[1]
            store.send = { r, done in
                SelfTest.note(r.url?.path ?? "")
                let search = r.url?.path.hasSuffix("search") == true
                switch kind {
                case "synced": done(data(json(sample)), 200)
                case "plain": done(data(json(nil, plain: "First line\nSecond line\n\nAnother verse, with words that nobody put any times to\nThe end")), 200)
                case "instrumental": done(data(json(nil, instrumental: true)), 200)
                case "refused": search ? done(data([json(sample)]), 200) : done(nil, 400)
                case "busy": done(nil, 429)
                case "offline": done(nil, 0)
                default: search ? done(data([Any]()), 200) : done(nil, 404)
                }
            }
        case "at": np.debugSet(position: Double(parts[1]), playing: parts.count < 3)
        case "quiet": np.debugSet(playing: false)
        case "lit": // lit <words>: the line on screen starts with this
            let want = parts.dropFirst().joined(separator: " ")
            return check("\(vm.isExpanded ? "open" : "closed"), \(Int(np.position(at: Date()))) s in: \(want)", LyricsView.seen.hasPrefix(want), LyricsView.seen)
        case "title": np.debugSet(title: parts.dropFirst().joined(separator: " "))
        case "open": vm.setLyricsOpen(parts[1] == "on")
        case "cover": vm.coverClicked()
        case "read":
            let l = Lyrics(lines: Lyrics.parse(sample), isSynced: true), t = l.lines.map(\.text)
            let two = Lyrics.parse("[offset:+500]\n[00:10.00][00:20.00] Again\n[00:12.00] <00:12.00>Word <00:12.50>times\n[00:15.00] [Chorus] sing")
            let words = "I'll be there before the snow has settled on the rooftops of the town"
            let pieces = Lyrics.parts(words, most: 40)
            var out = check("lyrics are read, with a pause for the intro", l.lines.count == 8 && l.lines[0].text.isEmpty && l.lines[0].time == 0 && l.lines[1].time == 8, t)
            out += check("the right line is lit", l.index(at: 14) == 2 && l.index(at: 7) == 0 && l.index(at: 500) == 7)
            out += check("a pause shows a note", l.caption(at: 19.5, most: 40) == "♪")
            out += check("a line sung twice, shifted times, word times, and [Chorus]", two.map(\.text) == ["", "Again", "Word times", "[Chorus] sing", "Again"] && two[1].time == 9.5, two)
            out += check("a long line is split at spaces", pieces.joined(separator: " ") == words && pieces.count == 2 && pieces.allSatisfy { $0.count <= 40 }, pieces)
            var late: [Double] = []
            for most in [12, 28, 40] {
                let turns = l.turns(most: most)
                for k in 1...6000 { // every hundredth of a second for a minute
                    let was = Double(k - 1) / 100, t = Double(k) / 100
                    if l.caption(at: t, most: most) != l.caption(at: was, most: most), !turns.contains(where: { $0 > was - 0.0001 && $0 <= t + 0.0001 }) { late.append(t) }
                }
            }
            out += check("the words wake up for every change", late.isEmpty && l.turns().count == 8, late.prefix(4))
            out += check("its first half comes first", l.caption(at: 26.2, most: 40) == pieces[0] && l.caption(at: 34, most: 40) == pieces[1])
            out += check("a file with no times gives nothing", Lyrics.parse("just words\nmore words").isEmpty)
            return out
        case "ask":
            let u = LyricsStore.exact(.init(title: "Rock + Roll & More", artist: "AC/DC", album: "Über", seconds: 200))?.absoluteString ?? ""
            let titles = [("Song - 2011 Remaster", "Song"), ("Song (feat. Someone)", "Song"), ("Anti-Hero", "Anti-Hero"), ("Alive", "Alive"), ("Love (Sweet Love)", "Love (Sweet Love)")]
            let found = LyricsStore.best(data([json(sample, duration: 300), json(nil, plain: "words", duration: 213), json(sample, duration: 215)]), seconds: 214)
            var out = check("only the song is sent", u == "https://lrclib.net/api/get?track_name=Rock%20%2B%20Roll%20%26%20More&artist_name=AC/DC&album_name=%C3%9Cber&duration=200", u)
            out += check("titles are tidied for the search", titles.allSatisfy { LyricsStore.plainTitle($0.0) == $0.1 }, titles.map { LyricsStore.plainTitle($0.0) })
            out += check("a search picks the same length, with times", found?.isSynced == true)
            out += check("nothing of the right length is no answer", LyricsStore.best(data([json(sample, duration: 300)]), seconds: 214) == nil)
            return out
        case "expect": // expect <state> <asked how many times> [closed]
            let asked = SelfTest.notes.count; SelfTest.notes = []
            let is_: String
            switch store.state {
            case .idle: is_ = "idle"
            case .loading: is_ = "loading"
            case .found(let l): is_ = l.isInstrumental ? "instrumental" : l.isSynced ? "synced" : "plain"
            case .missing: is_ = "none"
            case .offline: is_ = "offline"
            }
            return check("\(parts.dropFirst(3).joined(separator: " ")): \(is_), asked \(asked)", is_ == parts[1] && asked == Int(parts[2]), "expected \(parts[1]) \(parts[2])")
        case "camera": return check("the camera is off while the words are shown", vm.camera.isVisible == (parts[1] == "on"))
        case "swipecover": // swipecover <points>: two fingers over the cover
            let f = vm.coverSwipe.frame, p = CGPoint(x: f.midX, y: f.midY), dx = Double(parts[1]) ?? 0
            var skipped = 0
            let was = vm.coverSwipe.skip
            vm.coverSwipe.skip = { skipped = $0 }
            defer { vm.coverSwipe.skip = was }
            _ = vm.handleScroll(at: p, deltaX: 0, deltaY: 0, began: true, ended: false, momentum: false)
            var used = false
            for _ in 0..<5 { used = vm.handleScroll(at: p, deltaX: dx / 5, deltaY: 0, began: false, ended: false, momentum: false) }
            _ = vm.handleScroll(at: p, deltaX: 0, deltaY: 0, began: false, ended: true, momentum: false)
            return check("swiping the cover by \(Int(dx)) skips \(parts[2])", used && skipped == Int(parts[2]), "\(skipped) used \(used) \(f)")
        case "buttons":
            let shuffle = np.shuffle; np.toggleShuffle()
            var seen: [String] = []
            for _ in 0..<3 { np.cycleRepeat(); seen.append(np.repeats?.rawValue ?? "-") }
            let fav = np.favorite; np.toggleFavorite()
            np.seek(to: 100); let there = abs(np.position(at: Date()) - 100) < 1
            np.seek(to: 9999); let end = np.position(at: Date()) == np.duration
            return check("shuffle turns on", shuffle == false && np.shuffle == true) + check("repeat goes round", seen == ["one", "off", "all"], seen)
                + check("favorite turns off", fav == true && np.favorite == false) + check("jumping goes there, and never past the end", there && end)
        case "scripts": // Does the Music app on this Mac know every word? Only reads them; runs nothing.
            var log = "", known = 0
            func compiles(_ s: String) -> Bool { var e: NSDictionary?; return NSAppleScript(source: s)?.compileAndReturnError(&e) == true }
            func told(_ s: String) -> String { "tell application \"Music\" to \(s)" }
            for word in ["favorited", "loved"] where compiles(PlayerScript.extras(.music, favorite: word)) && compiles(told(PlayerScript.favorite(true, word: word))) { known += 1 }
            log += check("Music knows about favorites", known > 0)
            for s in [PlayerScript.shuffle(.music, true), PlayerScript.repeats(.music, .off), PlayerScript.repeats(.music, .one), PlayerScript.repeats(.music, .all), PlayerScript.seek(61.5)] {
                log += check("Music understands: \(s)", compiles(told(s)))
            }
            return log
        default: return "unknown music \(parts)\n"
        }
        return ""
    }
}
