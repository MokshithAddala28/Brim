import SwiftUI

/// The Timer tab: the Pomodoro countdown, where you are in the cycle, and all its controls.
struct TimerView: View {
    @ObservedObject var pomo: PomodoroTimer
    @ObservedObject var settings: Settings

    var body: some View {
        let color = pomo.phase.color
        HStack(spacing: 16) {
            TimerRing(pomo: pomo, size: 88, lineWidth: 6)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Sym(name: pomo.phase.symbol, size: 12, color: color)
                    Text(pomo.phase.rawValue).font(.system(size: 14, weight: .bold))
                }
                Text(detail).font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.55))
                HStack(spacing: 5) {
                    ForEach(0..<settings.sessionsBeforeLongBreak, id: \.self) { i in
                        Circle().fill(dot(i)).frame(width: 7, height: 7)
                    }
                }
                .padding(.top, 2)
                .accessibilityHidden(true)
            }
            .lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                IconButton(symbol: "arrow.counterclockwise", size: 13) { pomo.reset() }
                    .help("Start over").accessibilityLabel("Reset timer")
                Button { pomo.toggle() } label: {
                    SwapSym(name: pomo.isRunning ? "pause.fill" : "play.fill", size: 17, color: .black)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(color))
                        .contentShape(Circle())
                }
                .buttonStyle(GoStyle())
                .help(pomo.isRunning ? "Pause" : "Start")
                .accessibilityLabel(pomo.isRunning ? "Pause timer" : (pomo.isActive ? "Resume timer" : "Start timer"))
                IconButton(symbol: "forward.end.fill", size: 13) { pomo.skip() }
                    .help(pomo.phase == .focus ? "Skip to the break" : "Skip the break").accessibilityLabel("Skip")
            }
        }
        .padding(.horizontal, 6)
        .frame(maxHeight: .infinity)
    }

    private var detail: String {
        let all = settings.sessionsBeforeLongBreak
        return pomo.phase == .focus ? "Session \(pomo.sessionNumber) of \(all)" : "\(pomo.sessionNumber) of \(all) done"
    }

    /// Finished sessions are solid, the one you're in is half lit.
    private func dot(_ i: Int) -> Color {
        let focus = PomodoroTimer.Phase.focus.color
        if i < pomo.completedFocus { return focus }
        return pomo.phase == .focus && i == pomo.completedFocus ? focus.opacity(0.5) : .white.opacity(0.18)
    }
}

/// The countdown in its ring, also used on the Compact Home page.
struct TimerRing: View {
    @ObservedObject var pomo: PomodoroTimer
    var size: CGFloat
    var lineWidth: CGFloat
    @StateObject private var arrival = Arrival()

    var body: some View {
        let color = pomo.phase.color
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: lineWidth)
            Circle().trim(from: 0, to: max(0.001, arrival.here ? pomo.progress : 0))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.5), value: pomo.remaining)
                .animation(Motion.fill, value: arrival.here)
            Text(TimeFormat.clock(pomo.remaining))
                .font(.system(size: size < 70 ? 11 : 20, weight: .semibold, design: .rounded).monospacedDigit())
                .rolls(TimeFormat.clock(pomo.remaining))
                .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, lineWidth + 3)
        }
        .frame(width: size, height: size)
        .onAppear { arrival.now() }
    }
}
