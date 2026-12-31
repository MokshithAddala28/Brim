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

    /// How big the panel is when the notch opens.
    enum PanelSize: String, CaseIterable, Identifiable {
        case small = "Compact", medium = "Standard"
        var id: String { rawValue }
        var detail: String {
            self == .small ? "Music with a timer or mirror" : "Music and the camera mirror"
        }
    }

    /// What sits next to Now Playing on the Compact Home page.
    enum CompactCard: String, CaseIterable, Identifiable {
        case timer = "Timer", camera = "Camera mirror"
        var id: String { rawValue }
    }

    /// The closed island's look on a screen without a notch.
    enum IslandStyle: String, CaseIterable, Identifiable {
        case halfPill = "Half pill", pill = "Pill", notch = "Notch", indent = "Small indent", hidden = "Hidden"
        var id: String { rawValue }
        var detail: String {
            switch self {
            case .halfPill: return "Hangs down"
            case .pill: return "Like an iPhone"
            case .notch: return "Like a MacBook"
            case .indent: return "Barely there"
            case .hidden: return "Until needed"
            }
        }
    }

    enum StartTab: String, CaseIterable, Identifiable {
        case home = "Home", last = "Last used"
        var id: String { rawValue }
    }

    /// Lyrics go online, so Brim asks first: once, when someone turns over a song's cover.
    enum LyricsChoice: String { case ask, on, off }

    private let d = UserDefaults.standard
    private let prefix = SelfTest.isActive ? "selftest." : ""

    // Haptics
    @Published var hapticStrength: HapticStrength { didSet { save(hapticStrength.rawValue, "hapticStrength") } }
    @Published var hapticOnPomodoro: Bool { didSet { save(hapticOnPomodoro, "hapticOnPomodoro") } }
    @Published var hapticOnScroll: Bool { didSet { save(hapticOnScroll, "hapticOnScroll") } }

    // Opening and closing
    @Published var openDelay: OpenDelay { didSet { save(openDelay.rawValue, "openDelay") } }
    @Published var startTab: StartTab { didSet { save(startTab.rawValue, "startTab") } }
    @Published var panelSize: PanelSize { didSet { save(panelSize.rawValue, "panelSize") } }
    @Published var islandStyle: IslandStyle { didSet { save(islandStyle.rawValue, "islandStyle") } }
    @Published var compactCard: CompactCard { didSet { save(compactCard.rawValue, "compactCard") } }

    // Live activities in the closed notch
    @Published var activityMusic: Bool { didSet { save(activityMusic, "activityMusic") } }
    @Published var activityPomodoro: Bool { didSet { save(activityPomodoro, "activityPomodoro") } }
    @Published var activityCharging: Bool { didSet { save(activityCharging, "activityCharging") } }
    /// Counts down to the next calendar event.
    @Published var activityEvents: Bool { didSet { save(activityEvents, "activityEvents") } }
    // Pop-ups in the closed notch
    @Published var popupVolume: Bool { didSet { save(popupVolume, "popupVolume") } }
    @Published var popupBrightness: Bool { didSet { save(popupBrightness, "popupBrightness") } }
    @Published var popupBattery: Bool { didSet { save(popupBattery, "popupBattery") } }
    @Published var popupHeadphones: Bool { didSet { save(popupHeadphones, "popupHeadphones") } }
    @Published var showPet: Bool { didSet { save(showPet, "showPet") } }

    // Lyrics
    @Published var lyrics: LyricsChoice { didSet { save(lyrics.rawValue, "lyrics") } }
    /// Also the line being sung, under the closed notch.
    @Published var lyricsWhenClosed: Bool { didSet { save(lyricsWhenClosed, "lyricsWhenClosed") } }

    // Weather
    @Published var weather: Bool { didSet { save(weather, "weather") } }
    @Published var weatherCity: Weather.City? { didSet { save(weatherCity.flatMap { try? JSONEncoder().encode($0) } ?? Data(), "weatherCity") } }

    // Tabs and Home cards
    @Published var showCalendar: Bool { didSet { save(showCalendar, "showCalendar") } }
    @Published var showTimer: Bool { didSet { save(showTimer, "showTimer") } }
    @Published var showClipboard: Bool { didSet { save(showClipboard, "showClipboard") } }
    @Published var showShelf: Bool { didSet { save(showShelf, "showShelf") } }
    @Published var showAI: Bool { didSet { save(showAI, "showAI") } }
    @Published var showSystem: Bool { didSet { save(showSystem, "showSystem") } }
    @Published var showSound: Bool { didSet { save(showSound, "showSound") } }
    @Published var showDrives: Bool { didSet { save(showDrives, "showDrives") } }

    // Keep awake: the switch on the System tab, and whether that switch is shown at all.
    @Published var keepAwake: Bool { didSet { save(keepAwake, "keepAwake") } }
    @Published var showKeepAwake: Bool { didSet { save(showKeepAwake, "showKeepAwake") } }
    /// Never on without a switch in the notch to see it and turn it off.
    var staysAwake: Bool { keepAwake && showKeepAwake && showSystem }

    /// When keep awake ends by itself (seconds since 2001), or 0 for never.
    @Published private(set) var awakeUntil: Double { didSet { save(awakeUntil, "awakeUntil") } }
    /// Keep awake for a while, or until it's switched off.
    func stayAwake(for seconds: TimeInterval?) {
        awakeUntil = seconds.map { Date().addingTimeInterval($0).timeIntervalSinceReferenceDate } ?? 0
        keepAwake = true
    }
    func letSleep() { keepAwake = false; awakeUntil = 0 }

    // Command bar and notes
    @Published var commandKey: HotKey.Choice { didSet { save(commandKey.rawValue, "commandKey") } }
    @Published var showNotes: Bool { didSet { save(showNotes, "showNotes") } }

    // Sound
    /// Per-app volume (needs macOS 14.4 and the System Audio Recording permission). Off until turned on.
    @Published var appVolumes: Bool { didSet { save(appVolumes, "appVolumes") } }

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
        panelSize = PanelSize(rawValue: s("panelSize") ?? "") ?? .medium
        islandStyle = IslandStyle(rawValue: s("islandStyle") ?? "") ?? .halfPill
        compactCard = CompactCard(rawValue: s("compactCard") ?? "") ?? .timer
        activityMusic = b("activityMusic", true)
        activityPomodoro = b("activityPomodoro", true)
        activityCharging = b("activityCharging", true)
        activityEvents = b("activityEvents", true)
        popupVolume = b("popupVolume", true)
        popupBrightness = b("popupBrightness", true)
        popupBattery = b("popupBattery", true)
        popupHeadphones = b("popupHeadphones", true)
        showPet = b("showPet", true)
        lyrics = LyricsChoice(rawValue: s("lyrics") ?? "") ?? .ask
        lyricsWhenClosed = b("lyricsWhenClosed", false)
        weather = b("weather", false)
        weatherCity = d.data(forKey: p + "weatherCity").flatMap { try? JSONDecoder().decode(Weather.City.self, from: $0) }
        showCalendar = b("showCalendar", true)
        showTimer = b("showTimer", true)
        showClipboard = b("showClipboard", true)
        showShelf = b("showShelf", true)
        showAI = b("showAI", true)
        showSystem = b("showSystem", true)
        showSound = b("showSound", true)
        showDrives = b("showDrives", true)
        keepAwake = b("keepAwake", false)
        showKeepAwake = b("showKeepAwake", true)
        awakeUntil = d.double(forKey: p + "awakeUntil")
        commandKey = HotKey.Choice(rawValue: s("commandKey") ?? "") ?? .b
        showNotes = b("showNotes", true)
        appVolumes = b("appVolumes", false)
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

    /// Whether the user wants this tab (Drives also needs a drive plugged in: see the view model).
    func isVisible(_ tab: NotchTab) -> Bool {
        switch tab {
        case .home: return true
        case .calendar: return showCalendar
        case .timer: return showTimer
        case .clipboard: return showClipboard
        case .shelf: return showShelf
        case .ai: return showAI
        case .system: return showSystem
        case .sound: return showSound
        case .drives: return showDrives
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
        openDelay = .instant; startTab = .last; panelSize = .medium; compactCard = .timer; islandStyle = .halfPill
        activityMusic = true; activityPomodoro = true; activityCharging = true; activityEvents = true; showPet = true
        lyrics = .ask; lyricsWhenClosed = false; weather = false; weatherCity = nil
        popupVolume = true; popupBrightness = true; popupBattery = true; popupHeadphones = true
        showCalendar = true; showTimer = true; showClipboard = true; showShelf = true; showAI = true
        showSystem = true; showSound = true; showDrives = true; appVolumes = false
        letSleep(); showKeepAwake = true; commandKey = .b; showNotes = true
        focusMinutes = 25; shortBreakMinutes = 5; longBreakMinutes = 15; sessionsBeforeLongBreak = 4
        autoStartNext = false; pomodoroSound = true; clipboardLimit = 40
        autoCheckUpdates = true
    }
}
