import AppKit
import EventKit
import SwiftUI

/// Calendar events and Reminders through EventKit (the same data as the
/// Calendar and Reminders apps, including iCloud/Google accounts set up there).
final class CalendarStore: ObservableObject {
    enum Access { case unknown, granted, denied }

    struct Event: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let color: Color
        /// The video call it happens in.
        var link: URL?

        /// Time to join: from a little before it starts until it ends.
        func canJoin(at now: Date = Date()) -> Bool { link != nil && now > start.addingTimeInterval(-NextEvent.before) && now < end }
    }

    struct Reminder: Identifiable {
        let id: String
        let title: String
        let due: Date?
        /// Due on a day, at no particular time.
        var isAllDay = false
        let color: Color

        func isOverdue(at now: Date = Date()) -> Bool {
            guard let due else { return false }
            return isAllDay ? due < Calendar.current.startOfDay(for: now) : due < now
        }
    }

    enum Due: String, CaseIterable, Identifiable {
        case none = "No date", hour = "In 1 hr", tonight = "Tonight", tomorrow = "Tomorrow"
        var id: String { rawValue }
        func date(from now: Date = Date()) -> Date? {
            let cal = Calendar.current
            switch self {
            case .none: return nil
            case .hour: return now.addingTimeInterval(3600)
            case .tonight:
                let t = cal.date(bySettingHour: 20, minute: 0, second: 0, of: now) ?? now
                return t > now ? t : now.addingTimeInterval(3600)
            case .tomorrow:
                let d = cal.date(byAdding: .day, value: 1, to: now) ?? now
                return cal.date(bySettingHour: 9, minute: 0, second: 0, of: d)
            }
        }
    }

    @Published private(set) var eventAccess: Access = .unknown
    @Published private(set) var reminderAccess: Access = .unknown
    @Published private(set) var weekStart: Date
    @Published var selectedDay: Date {
        didSet {
            // Keep a new event's time when its day changes.
            guard isAddingEvent, !Calendar.current.isDate(selectedDay, inSameDayAs: eventStart) else { return }
            let c = Calendar.current.dateComponents([.hour, .minute], from: eventStart)
            eventStart = Calendar.current.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: selectedDay) ?? selectedDay
        }
    }
    @Published private(set) var events: [Event] = []
    @Published private(set) var reminders: [Reminder] = []
    @Published var draft = ""
    @Published var draftDue: Due = .none
    @Published private(set) var lastError: String?

    // New event form
    enum EventLength: String, CaseIterable, Identifiable {
        case half = "30 min", hour = "1 hr", two = "2 hr", allDay = "All day"
        var id: String { rawValue }
        var minutes: Int { switch self { case .half: return 30; case .hour: return 60; case .two: return 120; case .allDay: return 0 } }
    }
    @Published var isAddingEvent = false
    @Published var eventTitle = ""
    @Published private(set) var eventStart = Date()
    @Published var eventLength: EventLength = .hour
    /// The week strip's frame in the panel, for the two-finger swipe (not published).
    var stripFrame: CGRect = .zero

    // MARK: Week pager
    /// How far the date row is dragged sideways (points). 0 = resting on `weekStart`;
    /// negative shows the next week coming in from the right.
    @Published var pageOffset: CGFloat = 0
    var pageWidth: CGFloat { max(stripFrame.width, 1) }
    /// Width of one day in the row.
    var dayWidth: CGFloat { pageWidth / 7 }

    /// Move the visible dates AND the selected day by `n` days (the selection keeps
    /// its place in the row while the dates slide under it).
    func shiftDays(_ n: Int) {
        let cal = Calendar.current
        weekStart = cal.date(byAdding: .day, value: n, to: weekStart) ?? weekStart
        selectedDay = cal.date(byAdding: .day, value: n, to: selectedDay) ?? selectedDay
        reloadEvents()
    }

    /// Back to today's date and week, e.g. when the notch closes after browsing other days.
    /// Leaves a half-filled new-event form alone.
    func resetToToday() {
        guard !isAddingEvent else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let week = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        guard !cal.isDate(selectedDay, inSameDayAs: today) || weekStart != week || pageOffset != 0 else { return }
        finishSettle()
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            pageOffset = 0
            selectedDay = today
            weekStart = week
        }
        reloadEvents()
    }

    /// Mid-swipe: the row moved half a day over, so step one day and keep the rest
    /// of the drag (no visible jump in the dates).
    func stepDay(_ n: Int) {
        finishSettle()
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            shiftDays(n)
            pageOffset += n > 0 ? dayWidth : -dayWidth
        }
    }

    /// Let go: glide back onto the day that's in place.
    func snapToDay() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { pageOffset = 0 }
    }
    private var settleWork: DispatchWorkItem?

    func weekDays(from start: Date) -> [Date] {
        (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
    }
    func weekStart(offsetBy n: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: 7 * n, to: weekStart) ?? weekStart
    }

    /// Slide to the next (1) or previous (-1) week with an animation.
    func page(by n: Int) {
        finishSettle()
        let target: CGFloat = n > 0 ? -pageWidth : pageWidth
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { pageOffset = target }
        let work = DispatchWorkItem { [weak self] in self?.settle(n) }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }



    /// If a slide is still finishing, finish it now.
    func finishSettle() {
        guard let w = settleWork else { return }
        w.cancel(); settleWork = nil
        let n = pageOffset < 0 ? 1 : -1
        if abs(pageOffset) > pageWidth / 2 { settle(n) }
    }

    private func settle(_ n: Int) {
        settleWork = nil
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            shiftDays(7 * n)
            pageOffset = 0
        }
    }

    private let store = EKEventStore()
    private var sampleMode = false

    init() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        selectedDay = today
        weekStart = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        updateStatus()
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.reload()
        }
        reload()
    }

    var hasAnyAccess: Bool { eventAccess == .granted || reminderAccess == .granted }
    var needsRequest: Bool { eventAccess == .unknown || reminderAccess == .unknown }

    var weekDays: [Date] {
        (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: weekStart) }
    }

    /// The day's events: what's still to come first, today's finished ones after that.
    var eventsForSelectedDay: [Event] {
        let cal = Calendar.current, now = Date()
        let isToday = cal.isDate(selectedDay, inSameDayAs: now)
        func order(_ e: Event) -> Int { isToday && e.end <= now ? 2 : e.isAllDay ? 0 : 1 }
        let dayEnd = cal.date(byAdding: .day, value: 1, to: selectedDay) ?? selectedDay
        return events.filter { $0.start < dayEnd && $0.end > selectedDay }
            .sorted { (order($0), $0.start) < (order($1), $1.start) }
    }

    func hasEvents(on day: Date) -> Bool {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day
        return events.contains { $0.start < end && $0.end > day }
    }

    // MARK: Access

    static func access(for type: EKEntityType) -> Access {
        let s = EKEventStore.authorizationStatus(for: type)
        if s == .notDetermined { return .unknown }
        if #available(macOS 14.0, *) { return s == .fullAccess ? .granted : .denied }
        return s == .authorized ? .granted : .denied
    }

    private func updateStatus() {
        guard !sampleMode else { return }
        eventAccess = Self.access(for: .event)
        reminderAccess = Self.access(for: .reminder)
    }

    func requestAccess() {
        NSApp.activate(ignoringOtherApps: true) // so the system prompt comes to the front
        let done: (Bool, Error?) -> Void = { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateStatus(); self?.reload() }
        }
        if #available(macOS 14.0, *) {
            store.requestFullAccessToEvents { granted, err in
                done(granted, err)
                self.store.requestFullAccessToReminders(completion: done)
            }
        } else {
            store.requestAccess(to: .event) { granted, err in
                done(granted, err)
                self.store.requestAccess(to: .reminder, completion: done)
            }
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Week navigation

    func shiftWeek(_ by: Int) {
        let cal = Calendar.current
        weekStart = cal.date(byAdding: .day, value: 7 * by, to: weekStart) ?? weekStart
        let today = cal.startOfDay(for: Date())
        selectedDay = weekDays.contains(today) ? today : weekStart
        reload()
    }

    func goToToday() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        weekStart = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        selectedDay = today
        reload()
    }

    // MARK: Loading

    /// Events for the visible dates plus a week either side (so dates sliding in
    /// already show their dots).
    func reloadEvents() {
        guard !sampleMode else { return }
        if eventAccess == .granted {
            let cal = Calendar.current
            let start = cal.date(byAdding: .day, value: -7, to: weekStart) ?? weekStart
            let end = cal.date(byAdding: .day, value: 14, to: weekStart) ?? weekStart
            let pred = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            events = store.events(matching: pred).map(Self.event)
        } else {
            events = []
        }
    }

    private static func event(_ e: EKEvent) -> Event {
        Event(id: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "Untitled",
              start: e.startDate, end: e.endDate, isAllDay: e.isAllDay,
              color: Color(nsColor: e.calendar?.color ?? .systemBlue),
              link: MeetingLink.find(in: [e.url?.absoluteString, e.location, e.notes]))
    }

    /// The next day's events that are really going to happen: not cancelled, and not turned down.
    func upcoming(from now: Date = Date()) -> [Event] {
        if sampleMode { return events.filter { $0.link != nil && $0.end > now } }
        guard eventAccess == .granted else { return [] }
        let pred = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(24 * 3600), calendars: nil)
        return store.events(matching: pred).filter { e in
            e.status != .canceled && !(e.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
        }.map(Self.event)
    }

    /// Told when the calendar changed, or access to it did.
    var changed: () -> Void = {}

    func reload() {
        defer { changed() }
        guard !sampleMode else { return }
        updateStatus()
        reloadEvents()
        if reminderAccess == .granted {
            let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            store.fetchReminders(matching: pred) { [weak self] items in
                let mapped: [Reminder] = (items ?? []).map {
                    Reminder(id: $0.calendarItemIdentifier, title: $0.title ?? "Untitled",
                             due: $0.dueDateComponents?.date ?? $0.dueDateComponents.flatMap { Calendar.current.date(from: $0) },
                             isAllDay: $0.dueDateComponents.map { $0.hour == nil } ?? false,
                             color: Color(nsColor: $0.calendar?.color ?? .systemOrange))
                }
                .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
                DispatchQueue.main.async { self?.reminders = Array(mapped.prefix(50)) }
            }
        } else {
            reminders = []
        }
    }

    // MARK: Events

    func beginAddEvent() {
        let cal = Calendar.current
        let now = Date()
        if cal.isDate(selectedDay, inSameDayAs: now) {
            // Next full hour today.
            eventStart = Self.nextFullHour(after: now)
            if !cal.isDate(eventStart, inSameDayAs: selectedDay) { eventStart = cal.date(bySettingHour: 23, minute: 0, second: 0, of: selectedDay) ?? now }
        } else {
            eventStart = cal.date(bySettingHour: 9, minute: 0, second: 0, of: selectedDay) ?? selectedDay
        }
        eventTitle = ""
        eventLength = .hour
        lastError = nil
        isAddingEvent = true
    }

    static func nextFullHour(after t: Date) -> Date {
        Calendar.current.nextDate(after: t, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? t
    }

    func cancelAddEvent() { isAddingEvent = false }

    /// Move the start time in 15-minute steps, staying on the selected day.
    func nudgeStart(minutes: Int) {
        let cal = Calendar.current
        guard let t = cal.date(byAdding: .minute, value: minutes, to: eventStart),
              cal.isDate(t, inSameDayAs: selectedDay) else { return }
        eventStart = t
    }

    func saveEvent() {
        let title = eventTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let cal = Calendar.current
        let allDay = eventLength == .allDay
        let start = allDay ? cal.startOfDay(for: selectedDay) : eventStart
        let end = allDay ? (cal.date(byAdding: .day, value: 1, to: start) ?? start)
                         : start.addingTimeInterval(TimeInterval(eventLength.minutes * 60))
        if sampleMode {
            events.append(Event(id: UUID().uuidString, title: title, start: start, end: end, isAllDay: allDay, color: .teal))
        } else {
            guard eventAccess == .granted, let calendar = store.defaultCalendarForNewEvents else {
                lastError = "Brim needs access to Calendar (and a calendar to add to)."
                return
            }
            let e = EKEvent(eventStore: store)
            e.title = title
            e.startDate = start
            e.endDate = end
            e.isAllDay = allDay
            e.calendar = calendar
            do {
                try store.save(e, span: .thisEvent, commit: true)
                lastError = nil
            } catch {
                lastError = error.localizedDescription
                return
            }
            reload()
        }
        isAddingEvent = false
        eventTitle = ""
    }

    // MARK: Reminders

    func addReminder() {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let due = draftDue.date()
        if sampleMode {
            reminders.insert(Reminder(id: UUID().uuidString, title: title, due: due, color: .orange), at: 0)
        } else {
            guard reminderAccess == .granted else { lastError = "Brim needs access to Reminders."; return }
            let r = EKReminder(eventStore: store)
            r.title = title
            r.calendar = store.defaultCalendarForNewReminders()
            if let due {
                r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
                r.addAlarm(EKAlarm(absoluteDate: due))
            }
            do {
                try store.save(r, commit: true)
                lastError = nil
            } catch {
                lastError = error.localizedDescription
                return
            }
            reload()
        }
        draft = ""
        draftDue = .none
    }

    func complete(_ reminder: Reminder) {
        if sampleMode {
            reminders.removeAll { $0.id == reminder.id }
            return
        }
        guard let r = store.calendarItem(withIdentifier: reminder.id) as? EKReminder else { return }
        lastError = Self.finish(r, in: store)
        guard lastError == nil else { return }
        withAnimation { reminders.removeAll { $0.id == reminder.id } }
    }

    /// Ticks it off; if macOS won't save that, leaves it as it was and says why.
    static func finish(_ r: EKReminder, in store: EKEventStore) -> String? {
        r.isCompleted = true
        do { try store.save(r, commit: true); return nil } catch {
            r.isCompleted = false
            return error.localizedDescription
        }
    }

    func openCalendarApp() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
    }

    // MARK: Self-test

    /// Self-test only: an event with a video call, starting this many seconds from now.
    func addSample(_ title: String, in seconds: TimeInterval) {
        let start = Date().addingTimeInterval(seconds)
        events.append(Event(id: title, title: title, start: start, end: start.addingTimeInterval(1800), isAllDay: false, color: .orange,
                            link: URL(string: "https://zoom.us/j/123456789")))
        changed()
    }

    func loadSample() {
        sampleMode = true
        eventAccess = .granted
        reminderAccess = .granted
        let cal = Calendar.current
        func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
            let d = cal.date(byAdding: .day, value: day, to: selectedDay) ?? selectedDay
            return cal.date(bySettingHour: h, minute: m, second: 0, of: d) ?? d
        }
        events = [
            Event(id: "1", title: "Team stand-up", start: at(0, 9, 30), end: at(0, 10), isAllDay: false, color: .blue),
            Event(id: "2", title: "Lunch with Sam", start: at(0, 12, 30), end: at(0, 13, 30), isAllDay: false, color: .green),
            Event(id: "3", title: "Design review", start: at(0, 15), end: at(0, 16), isAllDay: false, color: .purple),
            Event(id: "4", title: "Holiday", start: at(1, 0), end: at(2, 0), isAllDay: true, color: .red),
        ]
        reminders = [
            Reminder(id: "a", title: "Buy groceries", due: at(0, 18), color: .orange),
            Reminder(id: "b", title: "Call the dentist", due: at(1, 9), color: .orange),
            Reminder(id: "c", title: "Read chapter 4", due: nil, color: .blue),
        ]
    }
}
