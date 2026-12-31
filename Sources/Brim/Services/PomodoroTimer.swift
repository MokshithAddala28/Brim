import AppKit
import SwiftUI

enum TimeFormat {
    /// How far into a song: 1:03, rounded down.
    static func song(_ t: Double) -> String { clock(max(0, t).rounded(.down)) }

    /// 4:05, or 1:02:03 past an hour.
    static func clock(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Pomodoro: focus → short break, repeating, with a long break after N focus sessions.
/// Lengths, sound and auto-start come from Settings.
final class PomodoroTimer: ObservableObject {
    enum Phase: String {
        case focus = "Focus", shortBreak = "Short break", longBreak = "Long break"
        var color: Color { self == .focus ? Color(red: 1, green: 0.38, blue: 0.32) : Color(red: 0.3, green: 0.85, blue: 0.5) }
        var symbol: String { self == .focus ? "brain.head.profile" : "cup.and.saucer.fill" }
    }

    @Published private(set) var phase: Phase = .focus
    @Published private(set) var isRunning = false
    /// Time left in the current phase (kept while paused).
    @Published private(set) var remaining: TimeInterval
    /// The full length the current phase was loaded with (so a settings change can tell
    /// an untouched phase from one in progress).
    private var loadedLength: TimeInterval = 0
    /// Focus sessions finished in the current cycle.
    @Published private(set) var completedFocus = 0
    /// Set for a few seconds after a phase ends.
    @Published private(set) var justFinished: Phase?

    private var endDate: Date?
    private var ticker: Timer?
    /// Held while counting, so macOS doesn't slow Brim down in the background and the end comes late.
    private var onTime: NSObjectProtocol?
    /// When a focus session ends, and when a break ends.
    static let sounds = ["Glass", "Hero"]
    private let settings: Settings
    /// A focus session was finished: how many minutes it had.
    var focusDone: (Int) -> Void = { _ in }

    init(settings: Settings = .shared) {
        self.settings = settings
        remaining = TimeInterval(settings.focusMinutes * 60)
        loadedLength = remaining
    }

    var phaseLength: TimeInterval {
        switch phase {
        case .focus: return TimeInterval(settings.focusMinutes * 60)
        case .shortBreak: return TimeInterval(settings.shortBreakMinutes * 60)
        case .longBreak: return TimeInterval(settings.longBreakMinutes * 60)
        }
    }

    /// Against the length it started with: Settings may have changed since.
    var progress: Double { loadedLength > 0 ? min(1, max(0, 1 - remaining / loadedLength)) : 0 }
    /// True once this phase has been started (running, or paused partway).
    var isActive: Bool { isRunning || remaining < loadedLength - 0.5 }
    /// Which focus session this is, 1-based, for "Focus 2 of 4".
    var sessionNumber: Int { min(completedFocus + (phase == .focus ? 1 : 0), settings.sessionsBeforeLongBreak) }

    func start() {
        guard !isRunning else { return }
        justFinished = nil
        endDate = Date().addingTimeInterval(remaining)
        isRunning = true
        stopTicking()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common) // also while a menu is open or a slider is dragged
        ticker = t
        onTime = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Pomodoro is counting")
    }

    private func stopTicking() {
        ticker?.invalidate(); ticker = nil
        if let onTime { ProcessInfo.processInfo.endActivity(onTime) }
        onTime = nil
    }

    func pause() {
        guard isRunning else { return }
        tick()
        isRunning = false
        endDate = nil
        stopTicking()
    }

    func toggle() { isRunning ? pause() : start() }

    /// Jump to the next phase without counting the current one as done.
    func skip() { advance(countFocus: false, autoStart: isRunning) }

    /// Back to the start of a fresh cycle.
    func reset() {
        pause()
        phase = .focus
        completedFocus = 0
        justFinished = nil
        remaining = phaseLength; loadedLength = remaining
    }

    /// Lengths changed in Settings: refresh a phase that hasn't been started.
    func settingsChanged() {
        if !isActive { remaining = phaseLength; loadedLength = remaining }
    }

    private func tick() {
        guard let end = endDate else { return }
        let r = max(0, end.timeIntervalSinceNow)
        if Int(r) != Int(remaining) || r == 0 { remaining = r }
        if r <= 0 { finishPhase() }
    }

    private func finishPhase() {
        let ended = phase
        if settings.pomodoroSound { NSSound(named: Self.sounds[ended == .focus ? 0 : 1])?.play() }
        Haptic.pomodoroPhaseEnded()
        if ended == .focus { focusDone(max(1, Int((loadedLength / 60).rounded()))) }
        advance(countFocus: true, autoStart: settings.autoStartNext)
        justFinished = ended
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if self?.justFinished == ended { self?.justFinished = nil }
        }
    }

    private func advance(countFocus: Bool, autoStart: Bool) {
        stopTicking()
        isRunning = false
        endDate = nil
        switch phase {
        case .focus:
            if countFocus { completedFocus += 1 }
            phase = completedFocus >= settings.sessionsBeforeLongBreak ? .longBreak : .shortBreak
        case .shortBreak:
            phase = .focus
        case .longBreak:
            phase = .focus
            completedFocus = 0
        }
        remaining = phaseLength; loadedLength = remaining
        if autoStart { start() }
    }

    /// Self-test only: shorten the current phase.
    func debugSetRemaining(_ seconds: TimeInterval) {
        remaining = seconds
        if isRunning { endDate = Date().addingTimeInterval(seconds) }
    }
}
