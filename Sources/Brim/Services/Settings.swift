import AppKit
import ServiceManagement

/// Everything the user can change, saved in UserDefaults.
final class Settings: ObservableObject {
    static let shared = Settings()

    enum HapticStrength: String, CaseIterable, Identifiable {
        case off = "Off", light = "Light", medium = "Medium", strong = "Strong"
        var id: String { rawValue }
        var pattern: NSHapticFeedbackManager.FeedbackPattern? {
            switch self {
            case .off: return nil
            case .light: return .alignment
            case .medium: return .generic
            case .strong: return .levelChange
            }
        }
    }

    enum OpenDelay: String, CaseIterable, Identifiable {
        case instant = "Instant", short = "Short", long = "Long"
        var id: String { rawValue }
        var seconds: Double { self == .instant ? 0 : (self == .short ? 0.15 : 0.4) }
    }

    enum StartTab: String, CaseIterable, Identifiable {
        case home = "Home", last = "Last used"
        var id: String { rawValue }
    }

    private let d = UserDefaults.standard
    private let prefix = SelfTest.isActive ? "selftest." : ""

    // Haptics
    @Published var hapticStrength: HapticStrength { didSet { save(hapticStrength.rawValue, "hapticStrength") } }
    @Published var hapticOnPomodoro: Bool { didSet { save(hapticOnPomodoro, "hapticOnPomodoro") } }
    @Published var hapticOnScroll: Bool { didSet { save(hapticOnScroll, "hapticOnScroll") } }

    // Opening and closing
    @Published var openDelay: OpenDelay { didSet { save(openDelay.rawValue, "openDelay") } }
    @Published var startTab: StartTab { didSet { save(startTab.rawValue, "startTab") } }

    // Live activities in the closed notch
    @Published var activityMusic: Bool { didSet { save(activityMusic, "activityMusic") } }
    @Published var activityPomodoro: Bool { didSet { save(activityPomodoro, "activityPomodoro") } }
    @Published var activityCharging: Bool { didSet { save(activityCharging, "activityCharging") } }

    // Tabs and Home cards
    @Published var showCalendar: Bool { didSet { save(showCalendar, "showCalendar") } }
    @Published var showClipboard: Bool { didSet { save(showClipboard, "showClipboard") } }
    @Published var showShelf: Bool { didSet { save(showShelf, "showShelf") } }
    @Published var showAI: Bool { didSet { save(showAI, "showAI") } }
    @Published var showCamera: Bool { didSet { save(showCamera, "showCamera") } }

    // Pomodoro
    @Published var focusMinutes: Int { didSet { save(focusMinutes, "focusMinutes") } }
    @Published var shortBreakMinutes: Int { didSet { save(shortBreakMinutes, "shortBreakMinutes") } }
    @Published var longBreakMinutes: Int { didSet { save(longBreakMinutes, "longBreakMinutes") } }
    @Published var sessionsBeforeLongBreak: Int { didSet { save(sessionsBeforeLongBreak, "sessionsBeforeLongBreak") } }
    @Published var autoStartNext: Bool { didSet { save(autoStartNext, "autoStartNext") } }
    @Published var pomodoroSound: Bool { didSet { save(pomodoroSound, "pomodoroSound") } }

    // Clipboard
    @Published var clipboardLimit: Int { didSet { save(clipboardLimit, "clipboardLimit") } }

    // Updates
    @Published var autoCheckUpdates: Bool { didSet { save(autoCheckUpdates, "autoCheckUpdates") } }

    private init() {
        let d = UserDefaults.standard
        let p = SelfTest.isActive ? "selftest." : ""
        func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: p + k) as? Bool ?? def }
        func i(_ k: String, _ def: Int) -> Int { d.object(forKey: p + k) as? Int ?? def }
        func s(_ k: String) -> String? { d.string(forKey: p + k) }

        // Migrate the old on/off haptics switch.
        let legacyOff = (d.object(forKey: "haptics.enabled") as? Bool) == false
        hapticStrength = HapticStrength(rawValue: s("hapticStrength") ?? "") ?? (legacyOff ? .off : .strong)
        hapticOnPomodoro = b("hapticOnPomodoro", false)
        hapticOnScroll = b("hapticOnScroll", true)
        openDelay = OpenDelay(rawValue: s("openDelay") ?? "") ?? .instant
        startTab = StartTab(rawValue: s("startTab") ?? "") ?? .last
        activityMusic = b("activityMusic", true)
        activityPomodoro = b("activityPomodoro", true)
        activityCharging = b("activityCharging", true)
        showCalendar = b("showCalendar", true)
        showClipboard = b("showClipboard", true)
        showShelf = b("showShelf", true)
        showAI = b("showAI", true)
        showCamera = b("showCamera", true)
        focusMinutes = i("focusMinutes", 25)
        shortBreakMinutes = i("shortBreakMinutes", 5)
        longBreakMinutes = i("longBreakMinutes", 15)
        sessionsBeforeLongBreak = i("sessionsBeforeLongBreak", 4)
        autoStartNext = b("autoStartNext", false)
        pomodoroSound = b("pomodoroSound", true)
        clipboardLimit = i("clipboardLimit", 40)
        autoCheckUpdates = b("autoCheckUpdates", true)
    }

    private func save(_ v: Any, _ key: String) {
        d.set(v, forKey: prefix + key)
        objectWillChange.send()
    }

    func isVisible(_ tab: NotchTab) -> Bool {
        switch tab {
        case .home: return true
        case .calendar: return showCalendar
        case .clipboard: return showClipboard
        case .shelf: return showShelf
        case .ai: return showAI
        }
    }

    // Launch at login lives with the system, not in UserDefaults.
    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { newValue ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch {}
            objectWillChange.send()
        }
    }

    func resetToDefaults() {
        hapticStrength = .strong; hapticOnPomodoro = false; hapticOnScroll = true
        openDelay = .instant; startTab = .last
        activityMusic = true; activityPomodoro = true; activityCharging = true
        showCalendar = true; showClipboard = true; showShelf = true; showAI = true; showCamera = true
        focusMinutes = 25; shortBreakMinutes = 5; longBreakMinutes = 15; sessionsBeforeLongBreak = 4
        autoStartNext = false; pomodoroSound = true; clipboardLimit = 40
        autoCheckUpdates = true
    }
}
