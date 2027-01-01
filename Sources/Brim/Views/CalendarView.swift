import SwiftUI

struct CalendarView: View {
    @ObservedObject var cal: CalendarStore
    @ObservedObject var weather: Weather
    var join: (CalendarStore.Event) -> Void
    /// The week on the left, one list of the day's events and reminders on the right.
    var body: some View {
        if !cal.hasAnyAccess {
            AccessCard(cal: cal)
        } else if cal.isAddingEvent {
            NewEventForm(cal: cal, compact: true).frame(maxHeight: .infinity)
        } else {
            HStack(spacing: 14) {
                AgendaCard(cal: cal, weather: weather)
                DayList(cal: cal, join: join).frame(width: 178)
            }
        }
    }
}

private struct AccessCard: View {
    @ObservedObject var cal: CalendarStore
    var body: some View {
        Card {
            // The Compact panel has no room for the icon.
            ViewThatFits(in: .vertical) {
                content(icon: true)
                content(icon: false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func content(icon: Bool) -> some View {
            VStack(spacing: icon ? 8 : 5) {
                if icon { Sym(name: "calendar", size: 26, weight: .regular, color: .white.opacity(0.5)) }
                Text("See your calendar and reminders here").font(.system(size: 13, weight: .semibold))
                Text(cal.needsRequest
                     ? "Brim reads your events and reminders on this Mac. Nothing is uploaded."
                     : "Access was turned off. Turn on Brim under Calendars and Reminders in Privacy & Security.")
                    .font(.system(size: 11)).foregroundColor(.white.opacity(0.55)).multilineTextAlignment(.center)
                Button(cal.needsRequest ? "Allow Access" : "Open Privacy Settings") {
                    cal.needsRequest ? cal.requestAccess() : cal.openPrivacySettings()
                }
                .buttonStyle(FilledPillStyle(color: .blue, small: !icon))
            }
    }
}

/// The Calendar tab's left side: month, buttons and the week; the day's events are in `DayList`.
private struct AgendaCard: View {
    @ObservedObject var cal: CalendarStore
    @ObservedObject var weather: Weather

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(cal.selectedDay, format: .dateTime.month(.abbreviated))
                        .font(.system(size: 20, weight: .bold)).fixedSize()
                    Text(cal.selectedDay, format: .dateTime.year())
                        .font(.system(size: 11, weight: .semibold)).foregroundColor(.white.opacity(0.4))
                        .fixedSize().padding(.leading, 3)
                    Spacer(minLength: 2)
                    smallIcon("plus") { cal.isAddingEvent ? cal.cancelAddEvent() : cal.beginAddEvent() }
                        .help("Add an event")
                    smallIcon("chevron.left") { cal.page(by: -1) }
                    Button("Today") { cal.goToToday() }
                        .buttonStyle(FilledPillStyle(color: .white.opacity(0.12), small: true))
                    smallIcon("chevron.right") { cal.page(by: 1) }
                }
                WeekStrip(cal: cal)
                if let d = weather.day(cal.selectedDay) { WeatherLine(day: d).padding(.leading, 4) }
            }
        }
    }

    private func smallIcon(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Sym(name: name, size: 9.5).frame(width: 20, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// Last, this, and next week side by side; the visible one is in the middle. A
/// two-finger swipe over it moves day by day (see `NotchViewModel.handleScroll`),
/// so the neighbouring week slides into view.
struct WeekStrip: View {
    @ObservedObject var cal: CalendarStore
    static let blue = Color(red: 0.04, green: 0.52, blue: 1)

    var body: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                ForEach(-1...1, id: \.self) { i in
                    weekRow(cal.weekStart(offsetBy: i)).frame(width: g.size.width)
                }
            }
            .offset(x: -g.size.width + cal.pageOffset)
        }
        .frame(height: 38)
        .clipped()
        // Soft edges while weeks slide in and out.
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                                     .init(color: .black, location: 0.96), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .contentShape(Rectangle())
        .background(GeometryReader { g in
            Color.clear
                .onAppear { cal.stripFrame = g.frame(in: .global) }
                .onChange(of: g.frame(in: .global)) { f in cal.stripFrame = f }
        })
        .help("Two-finger swipe here to change the day")
    }

    private func weekRow(_ start: Date) -> some View {
        HStack(spacing: 4) {
            ForEach(cal.weekDays(from: start), id: \.self) { day in
                let selected = Calendar.current.isDate(day, inSameDayAs: cal.selectedDay)
                let today = Calendar.current.isDateInToday(day)
                Button {
                    cal.selectedDay = day
                } label: {
                    VStack(spacing: 1) {
                        Text(day, format: .dateTime.weekday(.abbreviated))
                            .font(.system(size: 9, weight: .semibold)).textCase(.uppercase)
                            .foregroundColor(selected ? WeekStrip.blue : .white.opacity(0.4))
                        Text(day, format: .dateTime.day())
                            .font(.system(size: 15, weight: .bold).monospacedDigit())
                            .foregroundColor(selected ? WeekStrip.blue : (today ? Color(red: 1, green: 0.42, blue: 0.4) : .white))
                        Circle().fill(cal.hasEvents(on: day) ? WeekStrip.blue : .clear)
                            .frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                    .background(selected ? WeekStrip.blue.opacity(0.16) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .animation(Motion.glow, value: selected)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
            }
        }
    }
}

private struct NewEventForm: View {
    @ObservedObject var cal: CalendarStore
    /// Compact: Cancel and Add sit at the end of the time row, so the form is two rows.
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 6) {
            TextField("New event on \(cal.selectedDay.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))",
                      text: $cal.eventTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .onSubmit { cal.saveEvent() }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous))
            HStack(spacing: 4) {
                if cal.eventLength != .allDay {
                    stepButton("minus") { cal.nudgeStart(minutes: -15) }
                    Text(cal.eventStart, format: .dateTime.hour().minute())
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .frame(minWidth: 62)
                    stepButton("plus") { cal.nudgeStart(minutes: 15) }
                }
                Spacer(minLength: 4)
                ForEach(CalendarStore.EventLength.allCases) { l in
                    Button(l.rawValue) { cal.eventLength = l }
                        .buttonStyle(FilledPillStyle(color: cal.eventLength == l ? .teal : .white.opacity(0.1),
                                                     textColor: cal.eventLength == l ? .black : .white.opacity(0.75), small: true))
                }
                if compact {
                    Spacer(minLength: 8)
                    buttons
                }
            }
            if let err = cal.lastError {
                Text(err).font(.system(size: 10)).foregroundColor(.red).lineLimit(compact ? 1 : 2)
            }
            if !compact {
                HStack(spacing: 6) {
                    Spacer()
                    buttons
                }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
                Button("Cancel") { cal.cancelAddEvent() }
                    .buttonStyle(FilledPillStyle(color: .white.opacity(0.12), small: true))
                Button("Add Event") { cal.saveEvent() }
                    .buttonStyle(FilledPillStyle(color: cal.eventTitle.trimmingCharacters(in: .whitespaces).isEmpty ? .white.opacity(0.12) : .teal,
                                                 textColor: cal.eventTitle.trimmingCharacters(in: .whitespaces).isEmpty ? .white.opacity(0.4) : .black,
                                                 small: true))
                    .disabled(cal.eventTitle.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func stepButton(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Sym(name: name, size: 9).frame(width: 20, height: 20)
                .background(Color.white.opacity(0.1), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// Compact: the selected day's events, then reminders, in one list under an add field.
private struct DayList: View {
    @ObservedObject var cal: CalendarStore
    var join: (CalendarStore.Event) -> Void
    private let all0 = CalendarStore.Due.allCases[0]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if cal.reminderAccess == .granted {
                HStack(spacing: 6) {
                    TextField("Add a reminder…", text: $cal.draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .onSubmit { cal.addReminder() }
                    if !cal.draft.isEmpty {
                        // Due choice while typing, in the field's own row: each tap picks the next one.
                        Button(cal.draftDue.rawValue) {
                            let all = CalendarStore.Due.allCases
                            let i = all.firstIndex(of: cal.draftDue) ?? 0
                            cal.draftDue = all[(i + 1) % all.count]
                        }
                        .buttonStyle(FilledPillStyle(color: cal.draftDue == all0 ? .white.opacity(0.12) : .orange,
                                                     textColor: cal.draftDue == all0 ? .white.opacity(0.75) : .black, small: true))
                        .help("When it's due: click to change")
                    }
                    Button { cal.addReminder() } label: {
                        Sym(name: "plus.circle.fill", size: 14, weight: .regular, color: cal.draft.isEmpty ? .white.opacity(0.3) : .orange)
                    }
                    .buttonStyle(PressScaleStyle())
                    .disabled(cal.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Add reminder")
                }
                .padding(.horizontal, 8).frame(height: 22)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous))
            }
            let events = cal.eventAccess == .granted ? cal.eventsForSelectedDay : []
            let reminders = cal.reminderAccess == .granted ? cal.reminders : []
            if events.isEmpty && reminders.isEmpty && cal.draft.isEmpty {
                Text("Nothing on \(cal.selectedDay.formatted(.dateTime.weekday(.abbreviated).day()))")
                    .font(.system(size: 11)).foregroundColor(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FadingScroll {
                    VStack(spacing: 0) {
                        ForEach(events) { e in
                            EventRow(event: e) { join(e) }
                        }
                        ForEach(reminders) { r in ReminderRow(reminder: r) { cal.complete(r) } }
                    }
                }
            }
            if let err = cal.lastError {
                Text(err).font(.system(size: 9.5)).foregroundColor(.red).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct EventRow: View {
    let event: CalendarStore.Event
    let onJoin: () -> Void
    var body: some View {
        let over = event.end <= Date()
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5).fill(event.color).frame(width: 3, height: 13)
                .frame(width: 18)
            Text(event.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 4)
            if event.canJoin() {
                Button("Join", action: onJoin).buttonStyle(FilledPillStyle(color: .blue, small: true))
                    .help("Open the video call").accessibilityLabel("Join \(event.title)")
            } else if event.link != nil, !over {
                Button(action: onJoin) {
                    Sym(name: "video.fill", size: 9.5, color: .white.opacity(0.5)).frame(width: 18, height: 14).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle()).help("Open the video call").accessibilityLabel("Open the video call for \(event.title)")
            }
            // Join says "now"; the title needs the room more than the time does.
            if !event.canJoin() {
                Text(event.isAllDay ? "All day" : event.start.formatted(.dateTime.hour().minute()))
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit()).foregroundColor(.white.opacity(0.5))
                    .fixedSize()
            }
        }
        .padding(.vertical, event.canJoin() ? 1 : 2)
        .opacity(over ? 0.45 : 1)
    }
}

private struct WeatherLine: View {
    let day: Weather.Day
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: day.sky.symbol).symbolRenderingMode(.multicolor).font(.system(size: 12))
                .frame(width: 18)
            Text(Weather.degrees(day.now ?? day.high)).font(.system(size: 12, weight: .bold).monospacedDigit())
            Text(day.now == nil ? Weather.degrees(day.low) : "\(Weather.degrees(day.high)) / \(Weather.degrees(day.low))")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundColor(.white.opacity(0.45))
            Text(day.advice).font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(0.7))
                .lineLimit(1).padding(.leading, 2)
        }
        .frame(height: 16)
        .accessibilityElement(children: .combine)
        .help("\(day.sky.words). Weather data by Open-Meteo.com")
    }
}

private struct ReminderRow: View {
    let reminder: CalendarStore.Reminder
    let onComplete: () -> Void
    var body: some View {
        HStack(spacing: 7) {
            Button(action: onComplete) {
                Sym(name: "circle", size: 13, weight: .regular, color: reminder.color)
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help("Mark as done")
            Text(reminder.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            if let due = reminder.due {
                Text(dueText(due)).font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(reminder.isOverdue() ? .red : .white.opacity(0.45))
            }
        }
        .padding(.vertical, 2)
    }

    private func dueText(_ d: Date) -> String {
        let cal = Calendar.current
        let time = d.formatted(.dateTime.hour().minute())
        if cal.isDateInToday(d) { return reminder.isAllDay ? "Today" : time }
        if cal.isDateInTomorrow(d) { return "Tomorrow" }
        return d.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// Capsule button with a filled background.
struct FilledPillStyle: ButtonStyle {
    var color: Color
    var textColor: Color = .white
    var small = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 10 : 12, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundColor(textColor)
            .padding(.horizontal, small ? 7 : 14)
            .padding(.vertical, small ? 3 : 6)
            .background(color, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.snap, value: configuration.isPressed)
    }
}
