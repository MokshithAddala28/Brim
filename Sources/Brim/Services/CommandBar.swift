import AppKit
import SwiftUI

/// The field that opens with a keyboard shortcut: type a few letters, press Return.
final class CommandBar: ObservableObject {
    struct Result: Identifiable {
        /// What happens to the bar after Return.
        enum After { case close, stay, fill(String) }
        var id: String { symbol + title }
        var symbol: String
        var title: String
        /// On the right: what Return does.
        var hint: String
        var app: URL?
        var color: NSColor?
        var run: () -> After
    }

    @Published private(set) var isOpen = false
    @Published var text = "" { didSet { if text != oldValue { refresh() } } }
    @Published private(set) var results: [Result] = []
    @Published var selected = 0
    /// Set by the view model: everything that fits what's typed.
    var find: (String) -> [Result] = { _ in [] }
    let apps = Apps()

    private(set) var opened = Date.distantPast

    func open() {
        opened = Date()
        apps.load { [weak self] in if self?.isOpen == true { self?.refresh() } }
        text = ""
        isOpen = true
        refresh()
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        text = ""; results = []
    }

    func refresh() {
        results = Array(find(text).prefix(12))
        selected = 0
    }

    func move(_ by: Int) {
        guard !results.isEmpty else { return }
        selected = min(max(0, selected + by), results.count - 1)
    }

    /// Runs a result (the lit one if none is given). True if the bar should close.
    func run(_ i: Int? = nil) -> Bool {
        guard results.indices.contains(i ?? selected) else { return false }
        switch results[i ?? selected].run() {
        case .close: return true
        case .stay: return false
        case .fill(let s): text = s; return false
        }
    }

    // MARK: Matching

    /// How well a name fits what's typed, best first; nil if it doesn't.
    static func rank(_ query: String, _ name: String) -> Int? {
        let q = plain(query), n = plain(name)
        if q.isEmpty { return nil }
        if n == q { return 0 }
        if n.hasPrefix(q) { return 1 }
        let words = n.split { !$0.isLetter && !$0.isNumber }
        if words.contains(where: { $0.hasPrefix(q) }) { return 2 }
        if q.count > 1, String(words.compactMap(\.first)).hasPrefix(q) { return 3 } // "vsc"
        // Each word typed starts one of its words, in any order.
        let asked = q.split(separator: " ")
        if asked.count > 1, asked.allSatisfy({ a in words.contains { $0.hasPrefix(a) } }) { return 3 }
        return q.count > 2 && n.contains(q) ? 4 : nil
    }

    private static func plain(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
    }
}

/// The apps on this Mac, by name. Read when the bar opens, not kept up to date in between.
final class Apps {
    private(set) var all: [(name: String, url: URL)] = []
    private var read = Date.distantPast
    /// Self-test: made-up apps, so no pictures of real ones are drawn.
    var sample: [(name: String, url: URL)]?

    func load(_ done: @escaping () -> Void) {
        if let sample { all = sample; done(); return }
        guard !SelfTest.isActive, Date().timeIntervalSince(read) > 60 else { return }
        read = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices/Applications", NSHomeDirectory() + "/Applications"]
            var found: [(String, URL)] = [("Finder", URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))]
            func look(_ dir: URL, deeper: Bool) {
                for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [] {
                    if u.pathExtension == "app" {
                        found.append((u.deletingPathExtension().lastPathComponent, u))
                    } else if deeper, (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                        look(u, deeper: false) // "Adobe Something/Something.app"
                    }
                }
            }
            for f in folders { look(URL(fileURLWithPath: f), deeper: f == "/Applications") }
            var seen = Set<String>()
            let unique = found.filter { seen.insert($0.1.path).inserted }.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
            DispatchQueue.main.async { self.all = unique; done() }
        }
    }
}

extension NotchViewModel {
    /// Everything the command bar can do with what's typed, best first.
    func commands(for typed: String) -> [CommandBar.Result] {
        typealias R = CommandBar.Result
        let text = typed.trimmingCharacters(in: .whitespaces), lower = text.lowercased()

        func copy(_ s: String) -> () -> R.After { { [weak self] in self?.clipboard.store(text: s); self?.showToast("Copied"); return .close } }
        func timer(_ s: TimeInterval, _ name: String) -> R {
            R(symbol: "hourglass", title: name.isEmpty ? Durations.shown(s) : "\(name.capitalizedFirst), \(Durations.shown(s))", hint: "Start timer") { [weak self] in
                self?.countdown.start(s, name: name.capitalizedFirst); return .close
            }
        }

        // Nothing typed yet: a call that's starting, then examples.
        if text.isEmpty {
            let soon = nextEvent.current.map { [$0] } ?? []
            return soon.filter { $0.link != nil }.map { e in R(symbol: "video.fill", title: e.title, hint: "Join") { [weak self] in self?.join(e); return .close } } + [("hourglass", "tea 4 min", "A timer"), ("equal", "15% of 80", "A sum"), ("arrow.left.arrow.right", "10 km in miles", "Other units"),
                    ("cup.and.saucer.fill", "awake 2 hours", "Don't sleep"), ("note.text", "note Buy milk", "Jot it down")]
                .map { ex in R(symbol: ex.0, title: ex.1, hint: ex.2) { .fill(ex.1) } }
        }

        var out: [R] = []
        let first = lower.split(separator: " ").first.map(String.init) ?? ""

        if first == "note" {
            let words = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            if !words.isEmpty { return [R(symbol: "note.text", title: words, hint: "Save note") { [weak self] in self?.pins.note(words); self?.showToast("Noted"); return .close }] }
        }
        if let a = Sums.answer(text) {
            out.append(R(symbol: "equal", title: Sums.shown(a), hint: "Copy", run: copy(Sums.plain(a))))
        } else if let m = Units.convert(text) {
            out.append(R(symbol: "arrow.left.arrow.right", title: Units.shown(m), hint: "Copy", run: copy(Units.shown(m))))
        }
        if canStayAwake, lower.hasPrefix("awake") || lower.hasPrefix("keep awake") || lower.hasPrefix("stay awake") {
            let rest = lower.replacingOccurrences(of: "(keep |stay )?awake", with: "", options: .regularExpression)
            if let d = Durations.read(rest, bareMinutes: true) {
                return [R(symbol: "cup.and.saucer.fill", title: "Keep Mac awake for \(Durations.shown(d.seconds))", hint: "Start") { [weak self] in self?.settings.stayAwake(for: d.seconds); return .close }]
            }
        }
        if out.isEmpty {
            let asked = first == "timer"
            let words = asked ? String(lower.dropFirst(5)) : lower
            if let d = Durations.read(words, bareMinutes: asked), asked || d.rest.split(separator: " ").count <= 3 {
                let name = d.rest.split(separator: " ").filter { !["for", "in", "a", "an", "timer", "min", "set"].contains($0) }.joined(separator: " ")
                out.append(timer(d.seconds, name))
            }
        }
        if let c = SmartText.color(text) {
            let other = SmartText.other(c, than: text)
            out.append(R(symbol: "circle.fill", title: other, hint: "Copy", color: c, run: copy(other)))
        }

        // Things Brim can do, then apps, then copied things. Best match first within each.
        var ranked: [(rank: Int, R)] = []
        func offer(_ names: [String], _ r: R, weight: Int = 0) {
            if let best = names.compactMap({ CommandBar.rank(text, $0) }).min() { ranked.append((best * 10 + weight, r)) }
        }
        func act(_ symbol: String, _ title: String, also: [String] = [], hint: String = "Do it", _ run: @escaping () -> Void) {
            offer([title] + also, R(symbol: symbol, title: title, hint: hint) { run(); return .close }, weight: also.isEmpty ? 1 : 0)
        }
        for t in visibleTabs {
            offer([t.title], R(symbol: t.symbol, title: t.title, hint: "Go to tab") { [weak self] in self?.show(t); return .stay })
        }
        if let e = nextEvent.coming.first(where: { $0.link != nil && !$0.isAllDay }) {
            act("video.fill", "Join \(e.title)", also: ["join", e.title], hint: "Video call") { [weak self] in self?.join(e) }
        }
        if nowPlaying.hasTrack {
            let np = nowPlaying
            act(np.isPlaying ? "pause.fill" : "play.fill", np.isPlaying ? "Pause Music" : "Play Music", also: ["play", "pause"]) { np.playPause() }
            act("forward.end.fill", "Next Song", also: ["skip"]) { np.next() }
            act("backward.end.fill", "Previous Song") { np.previous() }
        }
        act(pomodoro.phase.symbol, pomodoro.isRunning ? "Pause \(pomodoro.phase.rawValue)" : "Start \(pomodoro.phase.rawValue)", also: ["pomodoro", "focus"]) { [weak self] in self?.pomodoro.toggle() }
        act("stopwatch", stopwatch.isRunning ? "Stop the Stopwatch" : "Start the Stopwatch", also: ["stopwatch"]) { [weak self] in self?.stopwatch.toggle() }
        if countdown.isActive { act("hourglass", "Cancel Timer", also: ["timer", "stop timer"]) { [weak self] in self?.countdown.cancel() } }
        if canStayAwake {
            let on = settings.keepAwake
            act("cup.and.saucer.fill", on ? "Let Mac Sleep" : "Keep Mac Awake", also: ["awake", "sleep", "coffee"]) { [weak self] in if on { self?.settings.letSleep() } else { self?.settings.stayAwake(for: nil) } }
        }
        if audio.output.canMute { act("speaker.slash.fill", audio.output.muted ? "Unmute Sound" : "Mute Sound", also: ["mute"]) { [weak self] in self?.audio.toggleMute(.output) } }
        act("eyedropper", "Pick a Color", also: ["pick a colour", "color picker", "colour picker", "eyedropper"], hint: "From the screen") { [weak self] in self?.pickColor() }
        act("gearshape.fill", "Brim Settings", also: ["settings", "preferences"], hint: "Open") { [weak self] in self?.openSettings() }
        for a in command.apps.all {
            offer([a.name], R(symbol: "app.fill", title: a.name, hint: "Open", app: a.url) {
                NSWorkspace.shared.openApplication(at: a.url, configuration: NSWorkspace.OpenConfiguration()); return .close
            }, weight: 2)
        }
        out += ranked.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element.1)

        if text.count > 1 {
            let items = pins.all.filter { $0.picture == nil }.map(pins.item) + clipboard.items.filter { !pins.isPinned($0) }
            out += items.filter { $0.kind != .image && $0.text.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }.prefix(6).map { i in
                R(symbol: i.symbol, title: i.text.oneLine, hint: "Copy again") { [weak self] in self?.clipboard.copy(i); self?.showToast("Copied"); return .close }
            }
        }
        if out.isEmpty, text.count > 2 {
            out = [R(symbol: "note.text", title: text, hint: "Save as a note") { [weak self] in self?.pins.note(text); self?.showToast("Noted"); return .close }]
        }
        return out
    }

    /// macOS's own magnifier: click anywhere on the screen. Needs no permission.
    func pickColor() {
        if SelfTest.isActive { SelfTest.note("colour picker"); return }
        collapse()
        NSColorSampler().show { [weak self] c in
            guard let self, let c else { return }
            let hex = SmartText.hex(c)
            self.clipboard.store(text: hex)
            self.popups.show(.init(kind: .color, symbol: "eyedropper", title: "\(hex) copied", tint: Color(nsColor: c)), for: 3)
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    /// For a list: no line breaks.
    var oneLine: String { trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ⏎ ") }
}
