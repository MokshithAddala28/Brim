import AppKit

/// A plain countdown: tea, laundry, a break. Counts by the clock, so nothing runs until it's done.
final class Countdown: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var name = ""
    /// The full length, 0 when there's no timer.
    @Published private(set) var length: TimeInterval = 0
    private var left: TimeInterval = 0
    private var end: Date?
    private var timer: Timer?
    private var onTime: NSObjectProtocol?
    private var woke: NSObjectProtocol?
    var finished: (String) -> Void = { _ in }

    init() {
        // A timer stands still while the Mac sleeps; the clock doesn't.
        woke = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.isRunning == true { self?.schedule() }
        }
    }

    deinit { if let woke { NSWorkspace.shared.notificationCenter.removeObserver(woke) } }

    /// Self-test only: as if the Mac had slept this long.
    func debugSlept(_ seconds: TimeInterval) { end = end?.addingTimeInterval(-seconds) }

    var isActive: Bool { length > 0 }

    func remaining(at now: Date = Date()) -> TimeInterval { max(0, end.map { $0.timeIntervalSince(now) } ?? left) }

    func start(_ seconds: TimeInterval, name: String = "") {
        cancel()
        self.name = name
        length = seconds; left = seconds
        run()
    }

    func toggle() { isRunning ? pause() : run() }

    private func run() {
        guard isActive, !isRunning else { return }
        end = Date().addingTimeInterval(left)
        isRunning = true
        schedule()
        onTime = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "A timer is counting")
    }

    private func schedule() {
        timer?.invalidate()
        let t = Timer(timeInterval: max(0.01, remaining()), repeats: false) { [weak self] _ in self?.finish() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() {
        timer?.invalidate(); timer = nil
        if let onTime { ProcessInfo.processInfo.endActivity(onTime) }
        onTime = nil
        end = nil
        isRunning = false
    }

    func pause() {
        guard isRunning else { return }
        left = remaining()
        stop()
    }

    func add(_ seconds: TimeInterval) {
        guard isActive else { return }
        length += seconds
        if isRunning { end = end?.addingTimeInterval(seconds); schedule() } else { left += seconds }
        objectWillChange.send()
    }

    func cancel() {
        stop()
        left = 0; name = ""; length = 0
    }

    private func finish() {
        // The Mac slept through some of it, or a minute was added: not yet.
        if remaining() > 0.2 { schedule(); return }
        let name = name
        cancel()
        finished(name)
    }
}

final class Stopwatch: ObservableObject {
    @Published private(set) var isRunning = false
    /// Total time at each press of Lap, newest first.
    @Published private(set) var laps: [TimeInterval] = []
    private var before: TimeInterval = 0
    @Published private var since: Date?

    var isActive: Bool { isRunning || before > 0 }
    func elapsed(at now: Date = Date()) -> TimeInterval { before + max(0, since.map { now.timeIntervalSince($0) } ?? 0) }

    func toggle() {
        if isRunning { before = elapsed(); since = nil } else { since = Date() }
        isRunning.toggle()
    }

    func lap() { if isRunning { laps.insert(elapsed(), at: 0) } }

    func reset() { before = 0; since = nil; isRunning = false; laps = [] }

    /// 0:07.4, or 1:02:03 past an hour.
    static func shown(_ t: TimeInterval) -> String {
        let tenths = Int((t * 10).rounded(.down)), s = tenths / 10
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d.%d", s / 60, s % 60, tenths % 10)
    }
}

/// Minutes of finished focus sessions per day, kept on this Mac, for the streak and the week chart.
final class FocusLog: ObservableObject {
    @Published private(set) var days: [String: Int]
    private let key = SelfTest.isActive ? "selftest.focusDays" : "focusDays"

    init() { days = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:] }

    static func name(_ d: Date, _ cal: Calendar = .current) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func add(minutes: Int, on day: Date = Date()) {
        days[Self.name(day), default: 0] += minutes
        UserDefaults.standard.set(days, forKey: key)
    }

    func clear() {
        days = [:]
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// The last seven days, today last.
    func week(to today: Date = Date()) -> [(day: Date, minutes: Int)] {
        (0..<7).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }.map { ($0, days[Self.name($0)] ?? 0) }
    }

    func streak(to today: Date = Date()) -> Int { Self.streak(days, to: today) }

    /// Days in a row with a finished session. Today still counts as open, and a weekend off doesn't break it.
    static func streak(_ days: [String: Int], to today: Date, _ cal: Calendar = .current) -> Int {
        var n = 0, d = today
        for back in 0..<4000 {
            if days[name(d, cal)] ?? 0 > 0 { n += 1 } else if back > 0, !cal.isDateInWeekend(d) { break }
            guard let y = cal.date(byAdding: .day, value: -1, to: d) else { break }
            d = y
        }
        return n
    }
}
