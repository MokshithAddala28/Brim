import AppKit
import Combine

/// Finds the link to a video call in a calendar event.
enum MeetingLink {
    /// Where video calls live. A link anywhere else in an event is just a link.
    private static let hosts = ["zoom.us", "zoomgov.com", "meet.google.com", "teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft",
                                "webex.com", "facetime.apple.com", "whereby.com", "meet.jit.si", "gotomeeting.com", "meet.goto.com",
                                "bluejeans.com", "chime.aws", "ringcentral.com", "meet.proton.me", "8x8.vc"]

    static func isCall(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// The first call link in these, in order: the event's link, place and notes.
    static func find(in texts: [String?]) -> URL? {
        guard let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for t in texts.compactMap({ $0 }) where !t.isEmpty {
            let all = finder.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap(\.url).filter(isCall)
            // Invitations also link to help and settings pages; those are on the front page or under /u/ and the like.
            if let best = all.first(where: { $0.path.count > 1 && !["/u/", "/hc/", "/meetingOptions", "/tel"].contains(where: $0.path.hasPrefix) }) { return best }
        }
        return nil
    }
}

/// Watches the calendar for what's about to start, so the closed notch can count down to it.
/// It looks when the calendar changes and sets one timer for the next moment that matters; in between it does nothing.
final class NextEvent: ObservableObject {
    /// How long before the start it shows up, and how long after the start it stays.
    static let before: TimeInterval = 10 * 60, after: TimeInterval = 2 * 60

    @Published private(set) var current: CalendarStore.Event?
    /// Told when an event comes up (true) and when it starts (false).
    var announce: (CalendarStore.Event, Bool) -> Void = { _, _ in }
    /// What's coming in the next day; empty while it isn't wanted or allowed.
    var upcoming: () -> [CalendarStore.Event] = { [] }

    /// The next day's events, as of the last look.
    private(set) var coming: [CalendarStore.Event] = []

    private var timer: Timer?
    private var told = Set<String>()
    private var bag = Set<AnyCancellable>()

    init() {
        guard !SelfTest.isActive else { return }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemClockDidChange))
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.look() }.store(in: &bag)
    }

    /// Which event to show at `now`, and when to look again.
    static func pick(_ events: [CalendarStore.Event], at now: Date) -> (show: CalendarStore.Event?, again: Date?) {
        let timed = events.filter { !$0.isAllDay && $0.start.addingTimeInterval(after) > now }.sorted { $0.start < $1.start }
        let near = timed.filter { $0.start.addingTimeInterval(-before) <= now }
        // One that hasn't started yet matters more than one that just did.
        let show = near.first { $0.start > now } ?? near.last
        let moments = timed.flatMap { [$0.start.addingTimeInterval(-before), $0.start, $0.start.addingTimeInterval(after)] }
        return (show, moments.filter { $0 > now }.min())
    }

    func look(at now: Date = Date()) {
        coming = upcoming()
        let (show, again) = Self.pick(coming, at: now)
        if show != current { current = show }
        if let e = show {
            let started = e.start <= now
            if told.insert("\(e.id) \(e.start.timeIntervalSince1970) \(started)").inserted { announce(e, !started) }
        }
        timer?.invalidate()
        // Tomorrow's events come into view later, so look again after half a day at most.
        let t = Timer(fire: min(again ?? .distantFuture, now.addingTimeInterval(12 * 3600)).addingTimeInterval(0.2), interval: 0, repeats: false) { [weak self] _ in self?.look() }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// "8 min", then "Now".
    static func countdown(to start: Date, at now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        return minutes > 0 ? "\(minutes) min" : "Now"
    }
}
