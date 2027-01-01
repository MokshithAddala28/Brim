import Foundation

/// The words of a song. With times they follow along; without, they're text to scroll through.
struct Lyrics: Equatable {
    struct Line: Equatable {
        let time: Double
        /// Empty while only the music plays.
        let text: String
    }

    var lines: [Line] = []
    var isSynced = false
    var isInstrumental = false

    /// Reads the usual lyrics format: "[01:23.45] words", one line each.
    static func parse(_ lrc: String) -> [Line] {
        var out: [Line] = [], sooner = 0.0
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var rest = raw.drop(while: \.isWhitespace), times: [Double] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<end]
                if let t = seconds(tag) {
                    times.append(t)
                } else if tag.hasPrefix("offset:") {
                    sooner = (Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)) ?? 0) / 1000
                } else if !tag.contains(":") {
                    break // "[Chorus]" belongs to the words
                }
                rest = rest[rest.index(after: end)...]
            }
            let words = withoutWordTimes(rest).trimmingCharacters(in: .whitespaces)
            out += times.map { Line(time: $0, text: words) }
        }
        // Same time twice: keep the order they came in.
        out = out.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
            .map { Line(time: max(0, $0.element.time - sooner), text: $0.element.text) }
        // One pause is enough, and a long intro is one too.
        var tidy: [Line] = []
        for l in out where !(l.text.isEmpty && tidy.last?.text.isEmpty == true) { tidy.append(l) }
        if let first = tidy.first, !first.text.isEmpty, first.time > 3 { tidy.insert(Line(time: 0, text: ""), at: 0) }
        return tidy.contains { !$0.text.isEmpty } ? tidy : []
    }

    /// "03:25.72" as seconds.
    private static func seconds(_ tag: Substring) -> Double? {
        let p = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, let m = Double(p[0]), let s = Double(p[1]), m >= 0, s >= 0 else { return nil }
        return m * 60 + s
    }

    /// Some files also time each word: "<00:12.30>".
    private static func withoutWordTimes(_ s: Substring) -> String {
        guard s.contains("<") else { return String(s) }
        return s.replacingOccurrences(of: "<[0-9:.]+>", with: "", options: .regularExpression)
    }

    /// A line lights up a moment before it's sung.
    private static let early = 0.15

    /// The line being sung at `t`; nil before the first one.
    func index(at t: Double) -> Int? {
        guard isSynced else { return nil }
        return lines.lastIndex { $0.time <= t + Self.early }
    }

    /// The words for the closed notch. A long line is shown in parts, each for its share of the time.
    func caption(at t: Double, most: Int) -> String {
        guard let i = index(at: t), !lines[i].text.isEmpty else { return "♪" }
        let parts = pieces(of: i, most: most)
        return (parts.first { t < $0.until } ?? parts[parts.count - 1]).text
    }

    /// One line's parts, and how far into the song each lasts.
    private func pieces(of i: Int, most: Int) -> [(text: String, until: Double)] {
        let next = i + 1 < lines.count ? lines[i + 1].time : .infinity
        let letters = Double(lines[i].text.count)
        // A long gap before the next line isn't spent singing.
        let sung = max(0.1, min(next - lines[i].time, letters * 0.09 + 1.5))
        var passed = 0
        return Self.parts(lines[i].text, most: most).map { p in
            passed += p.count + 1
            return (p, lines[i].time + sung * Double(passed) / max(1, letters))
        }
    }

    /// Every moment in the song at which other words are shown. With `most`, also the parts of a long line.
    func turns(most: Int? = nil) -> [Double] {
        guard isSynced else { return [] }
        return lines.indices.flatMap { i in
            [lines[i].time - Self.early] + (most.map { pieces(of: i, most: $0).dropLast().map(\.until) } ?? [])
        }.sorted()
    }

    /// Splits at spaces into pieces of about the same length, none longer than `most` if it can be helped.
    static func parts(_ s: String, most: Int) -> [String] {
        guard s.count > most, most > 0 else { return [s] }
        let goal = s.count / Int((Double(s.count) / Double(most)).rounded(.up))
        var out = [""]
        for w in s.split(separator: " ") {
            let last = out[out.count - 1]
            if !last.isEmpty, last.count >= goal || last.count + w.count + 1 > most { out.append(String(w)) }
            else { out[out.count - 1] = last.isEmpty ? String(w) : last + " " + w }
        }
        return out
    }
}

/// Finds the words at lrclib.net, a free library that needs no account. Only ever asked while lyrics are
/// switched on and on screen. It's told the song, artist, album and length: nothing about the Mac or its owner.
/// What it answers is kept in memory until Brim quits, so a song is looked up once.
final class LyricsStore: ObservableObject {
    enum State: Equatable { case idle, loading, found(Lyrics), missing, offline }

    struct Song: Hashable {
        var title: String, artist: String, album: String
        var seconds: Int
    }

    @Published private(set) var state: State = .idle
    private var song: Song?
    private var known: [Song: State] = [:]

    var lyrics: Lyrics? { if case .found(let l) = state { return l } else { return nil } }

    /// How a request is sent; the self-test puts its own answers here, so tests never go online.
    var send: (URLRequest, @escaping (Data?, Int) -> Void) -> Void = { request, done in
        if SelfTest.isActive { return }
        LyricsStore.session.dataTask(with: request) { data, response, _ in
            done(data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }.resume()
    }

    /// No cookies, nothing saved to disk.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 12
        return URLSession(configuration: c)
    }()

    func load(_ s: Song) {
        guard s != song else { return }
        song = s
        if let had = known[s] { state = had; return }
        state = .loading
        ask(Self.exact(s)) { [weak self] data, code in
            if code == 200, let l = Self.read(data) { self?.finish(s, .found(l)); return }
            guard code == 200 || Self.isNo(code) else { self?.finish(s, .offline); return }
            // Not under exactly this name (a remaster, a different album), or a length it won't take: search for it.
            self?.ask(Self.search(s)) { data, code in
                guard code == 200 else { self?.finish(s, Self.isNo(code) ? .missing : .offline); return }
                self?.finish(s, Self.best(data, seconds: s.seconds).map(State.found) ?? .missing)
            }
        }
    }

    /// It answered, just not with a song. "Too many questions" (429) is worth another try later.
    private static func isNo(_ code: Int) -> Bool { (400..<500).contains(code) && code != 429 }

    func forget() {
        song = nil
        if state != .idle { state = .idle }
    }

    func retry() {
        guard let s = song else { return }
        song = nil
        load(s)
    }

    private func ask(_ url: URL?, _ done: @escaping (Data?, Int) -> Void) {
        guard let url else { done(nil, 0); return }
        var r = URLRequest(url: url)
        r.setValue("Brim (a notch app for the Mac)", forHTTPHeaderField: "User-Agent")
        send(r) { data, code in DispatchQueue.main.async { done(data, code) } }
    }

    private func finish(_ s: Song, _ new: State) {
        if new != .offline {
            if known.count > 60 { known.removeAll() }
            known[s] = new
        }
        if song == s { state = new }
    }

    // MARK: Requests and answers

    static func exact(_ s: Song) -> URL? {
        url("get", [("track_name", s.title), ("artist_name", s.artist), ("album_name", s.album), ("duration", "\(s.seconds)")])
    }

    static func search(_ s: Song) -> URL? {
        url("search", [("track_name", plainTitle(s.title)), ("artist_name", s.artist)])
    }

    private static func url(_ path: String, _ query: [(String, String)]) -> URL? {
        var c = URLComponents(string: "https://lrclib.net/api/" + path)
        c?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        // A plus sign would arrive as a space.
        let encoded = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c?.percentEncodedQuery = encoded
        return c?.url
    }

    /// "Song - 2011 Remaster" and "Song (feat. Someone)" are both "Song".
    static func plainTitle(_ t: String) -> String {
        let cut = t.replacingOccurrences(of: #"\s+-\s+.*(remaster|version|edit|mono|stereo|live|mix).*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\s*[\(\[](feat|ft|with|remaster|\d{4} remaster)[^\)\]]*[\)\]]"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? t : cut
    }

    private struct Reply: Decodable {
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?

        var lyrics: Lyrics? {
            if let s = syncedLyrics {
                let lines = Lyrics.parse(s)
                if !lines.isEmpty { return Lyrics(lines: lines, isSynced: true) }
            }
            if let p = plainLyrics, !p.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return Lyrics(lines: p.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)
                    .map { Lyrics.Line(time: 0, text: $0) })
            }
            return instrumental == true ? Lyrics(isInstrumental: true) : nil
        }
    }

    static func read(_ data: Data?) -> Lyrics? {
        data.flatMap { try? JSONDecoder().decode(Reply.self, from: $0) }?.lyrics
    }

    /// From a search: the same length of song, with times if any has them.
    static func best(_ data: Data?, seconds: Int) -> Lyrics? {
        guard let all = data.flatMap({ try? JSONDecoder().decode([Reply].self, from: $0) }) else { return nil }
        let same = all.filter { seconds == 0 || abs(($0.duration ?? 0) - Double(seconds)) <= 3 }.compactMap(\.lyrics)
        return same.first { $0.isSynced } ?? same.first
    }
}
