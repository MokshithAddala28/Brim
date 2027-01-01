import AppKit
import SwiftUI

/// Trackpad haptics (Force Touch trackpads). Fired when the pointer reaches the notch
/// and it opens, for each day a swipe moves the calendar, and optionally when a Pomodoro
/// phase ends. Clicks already give their
/// own trackpad feedback, so buttons don't add one. Strength is set in Settings.
enum Haptic {
    /// What fired, for the self-test log.
    static var fired: [String] = []

    static func notchOpened() { perform("open") }

    static func pomodoroPhaseEnded() {
        guard Settings.shared.hapticOnPomodoro else { return }
        perform("pomodoro")
    }

    /// One tick for each day a trackpad swipe moves the calendar.
    static func dayScrolled() {
        guard Settings.shared.hapticOnScroll else { return }
        perform("day")
    }

    /// The cover is pulled far enough: letting go skips the song.
    static func coverSkips() { perform("cover") }

    /// Lets Settings preview the chosen strength.
    static func preview() { perform("preview") }

    private static func perform(_ name: String) {
        let strength = Settings.shared.hapticStrength
        guard let pattern = strength.pattern else { return }
        // One pulse per event; ignore repeats within 0.6s (e.g. the pointer
        // skimming the notch's edge so it opens, closes and opens again).
        if name == "open" {
            if let last = lastOpen, Date().timeIntervalSince(last) < 0.6 { return }
            lastOpen = Date()
        }
        if SelfTest.isActive { fired.append("\(name):\(strength.rawValue)") }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
    private static var lastOpen: Date?
}

/// Plain press style.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.snap, value: configuration.isPressed)
    }
}

/// Round icon button: no fill at rest, a soft circle under the pointer.
struct CircleHighlightStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Circ(configuration: configuration) }
    private struct Circ: View {
        let configuration: Configuration
        @StateObject private var hover = HoverFlag()
        var body: some View {
            configuration.label
                .background(Circle().fill(Color.white.opacity(configuration.isPressed ? 0.24 : (hover.on ? 0.14 : 0)))
                    .scaleEffect(hover.on ? 1 : 0.6))
                .scaleEffect(configuration.isPressed ? 0.84 : hover.on ? 1.08 : 1)
                .animation(Motion.snap, value: configuration.isPressed)
                .animation(Motion.snap, value: hover.on)
                .pointerHover(hover)
        }
    }
}
