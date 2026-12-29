import AppKit

/// `pomotest`: the whole Pomodoro cycle on a timer of its own, with phases cut to a fraction of a second.
enum SelfTestPomodoro {
    static func run() -> String {
        var log = ""
        func check(_ name: String, _ ok: Bool) { log += (ok ? "PASS " : "FAIL ") + name + "\n" }
        func wait(_ s: Double, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(s)
            while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        }
        let s = Settings.shared
        s.resetToDefaults(); s.pomodoroSound = false
        let p = PomodoroTimer(settings: s)
        /// Runs the current phase to its end, really counting down.
        func finish() { p.start(); p.debugSetRemaining(0.3); let was = p.phase; wait(3) { p.phase != was } }

        check("starts as 25:00 of focus, stopped", p.phase == .focus && p.remaining == 1500 && !p.isRunning && !p.isActive)
        p.start(); let began = Date(); wait(3.2)
        check("counts down in real time", abs((1500 - p.remaining) - Date().timeIntervalSince(began)) < 1.2 && p.remaining < 1498)
        p.pause(); let held = p.remaining; wait(1.5)
        check("pause holds the time", p.remaining == held && !p.isRunning && p.isActive)
        p.start(); wait(1.2)
        check("resume carries on from there", p.remaining < held && p.remaining > held - 2.5)
        let before = p.progress; s.focusMinutes = 50; p.settingsChanged()
        check("changing the length doesn't disturb a running phase", p.remaining > 1400 && abs(p.progress - before) < 0.01)
        p.reset()
        check("reset uses the new length", p.remaining == 3000 && !p.isRunning && p.progress == 0)
        s.focusMinutes = 25; p.settingsChanged()
        check("a new length shows at once when not started", p.remaining == 1500)
        for i in 1...4 {
            finish()
            check("focus \(i) ends in a \(i < 4 ? "short" : "long") break", p.phase == (i < 4 ? .shortBreak : .longBreak) && p.completedFocus == i && !p.isRunning && p.justFinished == .focus)
            check("break \(i) has its full length", p.remaining == (i < 4 ? 300 : 900) && p.progress == 0)
            finish()
        }
        check("after the long break a new cycle begins", p.phase == .focus && p.completedFocus == 0 && p.sessionNumber == 1)
        p.skip(); check("skip goes to the break without counting", p.phase == .shortBreak && p.completedFocus == 0 && !p.isRunning)
        p.start(); p.skip(); check("skip while running keeps running", p.phase == .focus && p.isRunning)
        p.reset(); s.autoStartNext = true; finish()
        check("starts the next phase by itself when asked to", p.phase == .shortBreak && p.isRunning)
        // Menus and slider drags put the run loop in another mode; the timer must not stall there.
        p.reset(); s.autoStartNext = false; p.start(); p.debugSetRemaining(0.3)
        let end = Date().addingTimeInterval(2)
        while p.phase == .focus, Date() < end { RunLoop.current.run(mode: .eventTracking, before: Date().addingTimeInterval(0.05)) }
        check("finishes while a menu is open", p.phase == .shortBreak)
        check("the finished note goes away", { wait(7) { p.justFinished == nil }; return p.justFinished == nil }())
        check("both sounds exist on this Mac", PomodoroTimer.sounds.allSatisfy { NSSound(named: $0) != nil })
        p.reset(); s.resetToDefaults()
        return log
    }
}
