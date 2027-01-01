import SwiftUI

/// What the Timer tab shows. Focus comes first; the rest is one click away.
enum TimerPage: String, CaseIterable, Identifiable {
    case focus, countdown, stopwatch, week
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .focus: return "brain.head.profile"
        case .countdown: return "hourglass"
        case .stopwatch: return "stopwatch"
        case .week: return "chart.bar.fill"
        }
    }
    var title: String {
        switch self {
        case .focus: return "Focus"
        case .countdown: return "Timer"
        case .stopwatch: return "Stopwatch"
        case .week: return "Your week"
        }
    }
}

struct TimerTab: View {
    @ObservedObject var vm: NotchViewModel
    @Namespace private var pages

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 1) {
                ForEach(TimerPage.allCases) { p in
                    let on = vm.timerPage == p
                    Button { withAnimation(Motion.page) { vm.timerPage = p } } label: {
                        Sym(name: p.symbol, size: 10.5, color: on ? .white : .white.opacity(0.45))
                            .frame(width: 26, height: 22)
                            .pops(on: on, by: on ? 0.24 : 0)
                            .background { if on { Capsule().fill(Color.white.opacity(0.16)).matchedGeometryEffect(id: "page", in: pages) } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverCapsuleStyle(enabled: !on))
                    .help(p.title).accessibilityLabel(p.title)
                }
            }
            ZStack {
                Group {
                    switch vm.timerPage {
                    case .focus: TimerView(pomo: vm.pomodoro, settings: vm.settings)
                    case .countdown: CountdownView(timer: vm.countdown)
                    case .stopwatch: StopwatchView(watch: vm.stopwatch)
                    case .week: FocusWeekView(log: vm.focusLog)
                    }
                }
                .id(vm.timerPage)
                .transition(.asymmetric(insertion: .melt(scale: 0.88, blur: 7),
                                        removal: .melt(scale: 0.94, blur: 7).animation(.easeOut(duration: 0.14))))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The big round button of a clock.
private struct GoButton: View {
    var symbol: String
    var color: Color
    var label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            SwapSym(name: symbol, size: 17, color: .black).frame(width: 44, height: 44)
                .background(Circle().fill(color)).contentShape(Circle())
        }
        .buttonStyle(GoStyle())
        .help(label).accessibilityLabel(label)
    }
}

/// Swells under the pointer and gives way when pressed.
struct GoStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Go(configuration: configuration) }
    private struct Go: View {
        let configuration: Configuration
        @StateObject private var hover = HoverFlag()
        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.86 : hover.on ? 1.07 : 1)
                .animation(Motion.snap, value: configuration.isPressed)
                .animation(Motion.snap, value: hover.on)
                .pointerHover(hover)
        }
    }
}

extension Color {
    static let countdown = Color(red: 1, green: 0.72, blue: 0.25)
    static let stopwatch = Color(red: 0.35, green: 0.78, blue: 1)
}

struct CountdownView: View {
    @ObservedObject var timer: Countdown
    private static let choices = [1, 3, 5, 10, 15, 20, 30, 60]

    var body: some View {
        ZStack {
            if timer.isActive { running.transition(.melt(scale: 0.8)) } else { idle.transition(.melt(scale: 0.9)) }
        }
        .animation(Motion.page, value: timer.isActive)
    }

    private var idle: some View {
        VStack(spacing: 9) {
            Text("How long?").font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.8))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(Self.choices, id: \.self) { m in
                    Button { timer.start(TimeInterval(m * 60)) } label: {
                        Text(m == 60 ? "1 hr" : "\(m) min").font(.system(size: 12, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity).frame(height: 27)
                            .background(Color.countdown.opacity(0.18), in: Capsule())
                            .foregroundColor(.countdown)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                }
            }
        }
        .padding(.horizontal, 6)
    }

    private var running: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !timer.isRunning)) { ctx in
            let left = timer.remaining(at: ctx.date)
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.countdown.opacity(0.2), lineWidth: 6)
                    Circle().trim(from: 0, to: max(0.001, timer.length > 0 ? left / timer.length : 0))
                        .stroke(Color.countdown, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text(TimeFormat.clock(left)).font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                        .rolls(TimeFormat.clock(left))
                        .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 9)
                }
                .frame(width: 88, height: 88)
                VStack(alignment: .leading, spacing: 4) {
                    Text(timer.name.isEmpty ? "Timer" : timer.name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    Text(timer.isRunning ? "Until \(ctx.date.addingTimeInterval(left).formatted(date: .omitted, time: .shortened))" : "Paused")
                        .font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.55)).lineLimit(1)
                    Button("+1 min") { timer.add(60) }.buttonStyle(FilledPillStyle(color: .white.opacity(0.12), small: true)).padding(.top, 2)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    IconButton(symbol: "xmark", size: 13) { timer.cancel() }.help("Cancel").accessibilityLabel("Cancel timer")
                    GoButton(symbol: timer.isRunning ? "pause.fill" : "play.fill", color: .countdown, label: timer.isRunning ? "Pause" : "Go on") { timer.toggle() }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

struct StopwatchView: View {
    @ObservedObject var watch: Stopwatch

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                TimelineView(.animation(minimumInterval: 0.1, paused: !watch.isRunning)) { ctx in
                    Text(Stopwatch.shown(watch.elapsed(at: ctx.date)))
                        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                }
                if watch.laps.isEmpty {
                    Text(watch.isRunning ? "Counting" : watch.isActive ? "Stopped" : "Ready when you are")
                        .font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.5))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !watch.laps.isEmpty {
                FadingScroll {
                    VStack(spacing: 3) {
                        ForEach(watch.laps.indices, id: \.self) { i in
                            HStack {
                                Text("Lap \(watch.laps.count - i)").foregroundColor(.white.opacity(0.5))
                                Spacer()
                                // The lap itself: since the one before.
                                Text(Stopwatch.shown(watch.laps[i] - (i + 1 < watch.laps.count ? watch.laps[i + 1] : 0)))
                            }
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(width: 96)
            }
            HStack(spacing: 6) {
                if watch.isRunning {
                    IconButton(symbol: "flag.fill", size: 13) { watch.lap() }.help("Lap").accessibilityLabel("Lap")
                } else {
                    IconButton(symbol: "arrow.counterclockwise", size: 13, color: .white.opacity(watch.isActive ? 1 : 0.3)) { watch.reset() }
                        .disabled(!watch.isActive).help("Back to zero").accessibilityLabel("Reset stopwatch")
                }
                GoButton(symbol: watch.isRunning ? "pause.fill" : "play.fill", color: .stopwatch, label: watch.isRunning ? "Stop" : "Start") { watch.toggle() }
            }
        }
        .padding(.leading, 6)
        .frame(maxHeight: .infinity)
    }
}

/// The last seven days of focus, and how many in a row.
struct FocusWeekView: View {
    @ObservedObject var log: FocusLog
    @StateObject private var arrival = Arrival()

    var body: some View {
        let week = log.week(), total = week.reduce(0) { $0 + $1.minutes }, streak = log.streak()
        let top = Double(max(60, week.map(\.minutes).max() ?? 0))
        let red = PomodoroTimer.Phase.focus.color
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Sym(name: "flame.fill", size: 17, color: streak > 0 ? .orange : .white.opacity(0.3))
                    Text("\(streak)").font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                }
                Text(streak == 1 ? "day in a row" : "days in a row").font(.system(size: 11.5, weight: .semibold))
                Text(total > 0 ? "\(Durations.shown(TimeInterval(total * 60))) this week" : "Finish one to begin")
                    .font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(0.5))
            }
            .lineLimit(1).fixedSize()
            .help("Days in a row with a finished focus session. A weekend off doesn't break it.")
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(week.indices, id: \.self) { i in
                    let d = week[i], today = i == week.count - 1
                    VStack(spacing: 4) {
                        Spacer(minLength: 0)
                        if d.minutes > 0 {
                            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(red.opacity(today ? 1 : 0.5))
                                .frame(height: arrival.here ? max(6, 66 * Double(d.minutes) / top) : 6)
                                // One after the other, up to today.
                                .animation(Motion.fill.delay(Double(i) * 0.04), value: arrival.here)
                        } else {
                            Circle().fill(Color.white.opacity(0.18)).frame(width: 5, height: 5)
                        }
                        Text(d.day, format: .dateTime.weekday(.narrow)).font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.white.opacity(today ? 0.9 : 0.4))
                    }
                    .frame(maxWidth: 26)
                    .help(d.minutes > 0 ? Durations.shown(TimeInterval(d.minutes * 60)) : "Nothing yet")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(d.day.formatted(.dateTime.weekday(.wide)))
                    .accessibilityValue("\(d.minutes) minutes")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .padding(.leading, 6).padding(.vertical, 2)
        .onAppear { arrival.now() }
    }
}
