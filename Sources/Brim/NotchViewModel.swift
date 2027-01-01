import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

enum NotchTab: String, CaseIterable, Identifiable {
    case home, calendar, timer, system, sound, clipboard, shelf, ai, drives
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .calendar: return "calendar"
        case .timer: return "timer"
        case .system: return "cpu"
        case .sound: return "speaker.wave.2.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .shelf: return "tray.full.fill"
        case .ai: return "sparkles"
        case .drives: return "externaldrive.fill"
        }
    }
    var title: String {
        switch self {
        case .home: return "Home"
        case .calendar: return "Calendar"
        case .timer: return "Timer"
        case .system: return "System"
        case .sound: return "Sound"
        case .clipboard: return "Clipboard"
        case .shelf: return "Shelf"
        case .ai: return "AI usage"
        case .drives: return "Drives"
        }
    }
}

/// Where something dragged up to the notch can go.
enum DropZone: String, CaseIterable, Identifiable {
    case airdrop, convert, shelf
    var id: String { rawValue }
    var title: String {
        switch self {
        case .airdrop: return "AirDrop"
        case .convert: return "Convert"
        case .shelf: return "Shelf"
        }
    }
    var subtitle: String {
        switch self {
        case .airdrop: return "To a nearby device"
        case .convert: return "To almost any format"
        case .shelf: return "Keep anything here"
        }
    }
    var symbol: String {
        switch self {
        case .airdrop: return "airplayaudio"
        case .convert: return "arrow.triangle.2.circlepath"
        case .shelf: return "tray.and.arrow.down.fill"
        }
    }
}

/// What the collapsed island shows in its "wings" either side of the notch.
enum LiveActivity: Equatable {
    case popup(Popups.Kind), timerDone, timer, countdown, stopwatch, charging, event, music
}

final class NotchViewModel: ObservableObject {
    @Published var isExpanded = false
    /// Self-test only: shows the pet in this mood whatever the Mac is doing.
    @Published var petTestMood: PetMood?
    @Published var tab: NotchTab = .home
    /// True while something is being dragged onto the notch: shows the drop chooser.
    @Published var isDragging = false
    /// The drop zone the drag is currently over.
    @Published var hoveredZone: DropZone?
    /// A file dropped on Convert, waiting for a format or being converted.
    @Published var convert: ConvertSession?
    /// Shown briefly after a drop lands ("Copied to Clipboard", ...).
    @Published private(set) var toast: String?
    @Published private(set) var hasNotch = true
    @Published private(set) var notchSize = CGSize(width: 190, height: 32)

    let nowPlaying = NowPlaying()
    let lyrics = LyricsStore()
    let popups = Popups()
    let command = CommandBar()
    let pins = Pins()
    let countdown = Countdown()
    let stopwatch = Stopwatch()
    let focusLog = FocusLog()
    let nextEvent = NextEvent()
    let weather = Weather.shared
    @Published var timerPage = TimerPage.focus
    /// Set by the window controller: gives the keyboard back to the app in front, and says where the pointer is.
    var releaseKeyboard: () -> Void = {}
    var isPointerInside: () -> Bool = { true }
    /// Opened from the keyboard: stays open this long even with the pointer somewhere else.
    private(set) var heldOpenUntil = Date.distantPast
    private var brightness: BrightnessMonitor?
    /// When the sound last moved to another device: its own volume settling isn't worth a pop-up.
    private var outputSwitched = Date.distantPast
    let coverSwipe = CoverSwipe()
    /// The cover is turned over: Home shows the words.
    @Published private(set) var lyricsOpen = false
    let clipboard = ClipboardHistory()
    let shelf = Shelf()
    let pomodoro = PomodoroTimer()
    let camera = CameraPreview()
    let settings = Settings.shared
    /// Opens the Settings window (set by the app delegate).
    var openSettings: () -> Void = {}
    let battery = BatteryMonitor()
    let ai = AIUsage()
    let calendar = CalendarStore()
    let system = SystemMonitor()
    let audio = AudioDevices()
    let appVolumes = AppVolumes.shared
    let drives = Drives()

    /// Held while the Mac should stay awake. macOS drops it by itself if Brim quits.
    private var awake: NSObjectProtocol?
    private var awakeEnds: Timer?
    var canStayAwake: Bool { settings.showSystem && settings.showKeepAwake }

    private var bag = Set<AnyCancellable>()

    init() {
        let publishers: [ObservableObjectPublisher] = [
            popups.objectWillChange, countdown.objectWillChange, stopwatch.objectWillChange, nextEvent.objectWillChange, nowPlaying.objectWillChange, pomodoro.objectWillChange, battery.objectWillChange, settings.objectWillChange,
            drives.objectWillChange, UpdateChecker.shared.objectWillChange
        ]
        for p in publishers {
            p.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        }
        // Settings changed: refresh the Pomodoro lengths and leave any tab that was hidden.
        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.pomodoro.settingsChanged()
                // No button left to stop it with: don't keep counting (and ringing) out of sight.
                if !self.settings.showTimer, self.settings.panelSize != .small || self.settings.compactCard != .timer { self.pomodoro.pause() }
                self.updateCamera()
                self.updateAwake()
                self.system.keepsHistory = self.settings.showSystem || self.settings.showPet
                if !self.isVisible(self.tab) { self.tab = .home }
            }
            .store(in: &bag)
        updateAwake()
        // Its timer stood still while the Mac slept (with the lid closed, say).
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateAwake() }.store(in: &bag)
        watchForPopups()
        setUpTools()
        watchForEvents()
        coverSwipe.skip = { [weak self] way in if way > 0 { self?.nowPlaying.next() } else { self?.nowPlaying.previous() } }
        // A new song, or lyrics switched on or off.
        Publishers.Merge(nowPlaying.objectWillChange, settings.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.updateLyrics(); self?.updateCamera() }
            .store(in: &bag)
        // The closed island grows once the words are there.
        lyrics.$state.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in withAnimation(Motion.island) { self?.objectWillChange.send() } }
            .store(in: &bag)
        // The last drive was ejected while the Drives tab was open: go home.
        drives.$drives
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isVisible(self.tab) else { return }
                withAnimation(Motion.page) { self.tab = .home }
            }
            .store(in: &bag)
        // Per-app volume switched off: every app back to full volume.
        settings.$appVolumes
            .dropFirst()
            .sink { [weak self] on in if !on { self?.appVolumes.resetAll() } }
            .store(in: &bag)
        // Gauges and the app list only update while they're on screen.
        Publishers.CombineLatest3($isExpanded, $tab, settings.$panelSize)
            .sink { [weak self] expanded, tab, size in
                guard let self else { return }
                self.system.isActive = expanded && tab == .system
                self.system.keepsHistory = self.settings.showSystem || self.settings.showPet // the pet watches the CPU
                self.appVolumes.isVisible = expanded && tab == .sound
            }
            .store(in: &bag)
        // The camera may only run while its card is on screen.
        Publishers.CombineLatest($isExpanded, $tab)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.updateCamera() }
            .store(in: &bag)
    }

    func apply(_ g: NotchGeometry) {
        hasNotch = g.hasNotch
        notchSize = g.notchSize
    }

    // MARK: State

    /// Whether Home shows the camera at the current size.
    var cameraOnHome: Bool {
        panelSize == .medium || settings.compactCard == .camera
    }

    /// Stops the Mac going to sleep when nobody uses it. The screen still turns off as usual.
    private func updateAwake() {
        awakeEnds?.invalidate(); awakeEnds = nil
        if settings.staysAwake, settings.awakeUntil > 0 {
            let end = Date(timeIntervalSinceReferenceDate: settings.awakeUntil)
            if end <= Date() { settings.letSleep(); return }
            let t = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in self?.settings.letSleep() }
            RunLoop.main.add(t, forMode: .common)
            awakeEnds = t
        }
        if settings.staysAwake, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Keep awake is on in Brim")
        } else if !settings.staysAwake, let a = awake {
            ProcessInfo.processInfo.endActivity(a)
            awake = nil
        }
    }

    private func updateCamera() {
        camera.isVisible = isExpanded && tab == .home && cameraOnHome && !lyricsShown
    }

    // MARK: Pop-ups

    var popup: Popups.Popup? { popups.current }

    private func show(_ p: Popups.Popup, for seconds: Double = 1.6) {
        if !isExpanded { popups.show(p, for: seconds) }
    }

    private func watchForPopups() {
        audio.$output
            .scan((AudioDevices.Side(), AudioDevices.Side())) { ($0.1, $1) }
            .dropFirst() // how it was at launch
            .sink { [weak self] old, new in self?.soundChanged(from: old, to: new) }
            .store(in: &bag)
        battery.changed = { [weak self] old, new in
            guard let self, self.settings.popupBattery, let p = Popups.battery(from: old, to: new) else { return }
            self.show(p, for: 5)
        }
        // Only listens while it's wanted.
        settings.$popupBrightness
            .sink { [weak self] on in
                if !on { self?.brightness = nil; return }
                guard self?.brightness == nil, !SelfTest.isActive else { return }
                self?.brightness = BrightnessMonitor { [weak self] level in self?.show(Popups.brightness(level)) }
            }
            .store(in: &bag)
    }

    func soundChanged(from old: AudioDevices.Side, to new: AudioDevices.Side) {
        if old.current?.uid != new.current?.uid { outputSwitched = Date() }
        guard let p = Popups.sound(from: old, to: new) else { return }
        if p.kind == .volume {
            if settings.popupVolume, Date().timeIntervalSince(outputSwitched) > 2 { show(p) }
            return
        }
        guard settings.popupHeadphones, let device = new.current else { return }
        show(p, for: 5)
        if SelfTest.isActive { return }
        // They tell the Mac how full they are a moment after connecting.
        for wait in [1.0, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard self?.popup?.kind == .headphones, self?.popup?.level == nil else { return }
                HeadphoneBattery.read(device.name) { level in
                    guard let self, let level, self.popup?.kind == .headphones, self.popup?.title == device.name else { return }
                    self.show(Popups.headphones(device, battery: level), for: 3)
                }
            }
        }
    }

    // MARK: Command bar and clocks

    private func setUpTools() {
        command.find = { [weak self] in self?.commands(for: $0) ?? [] }
        // Once it has really changed: the page underneath has to make way.
        command.$isOpen.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in withAnimation(Motion.page) { self?.objectWillChange.send() } }.store(in: &bag)
        pomodoro.focusDone = { [weak self] in self?.focusLog.add(minutes: $0) }
        countdown.finished = { [weak self] name in
            guard let self else { return }
            let words = name.isEmpty ? "Time's up" : "\(name): time's up"
            if self.isExpanded { self.showToast(words) }
            self.show(.init(kind: .timer, symbol: "bell.fill", text: "Done", title: words, tint: .countdown), for: 8)
            Haptic.pomodoroPhaseEnded()
            guard self.settings.pomodoroSound, !SelfTest.isActive else { return }
            for i in 0..<3 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.4) { NSSound(named: PomodoroTimer.sounds[0])?.play() } }
        }
    }

    private func watchForEvents() {
        nextEvent.upcoming = { [weak self] in
            guard let self, self.settings.activityEvents, self.settings.showCalendar else { return [] }
            return self.calendar.upcoming()
        }
        nextEvent.announce = { [weak self] e, isComing in
            guard let self else { return }
            self.show(.init(kind: .event, symbol: e.link == nil ? "calendar" : "video.fill", text: isComing ? NextEvent.countdown(to: e.start, at: Date()) : "Now",
                            title: e.title, tint: e.color), for: isComing ? 5 : 8)
        }
        calendar.changed = { [weak self] in self?.nextEvent.look() }
        nextEvent.look()
        settings.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.refreshWeather() }.store(in: &bag)
        settings.$activityEvents.merge(with: settings.$showCalendar).dropFirst(2).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.nextEvent.look() }.store(in: &bag)
    }

    /// The Calendar tab came into view.
    func calendarOpened() {
        calendar.reload()
        refreshWeather()
    }

    /// Goes online only while weather is on, a city is chosen, and the Calendar tab is open.
    private func refreshWeather() {
        if !settings.weather || settings.weatherCity == nil { weather.refresh(nil) } else if isExpanded, tab == .calendar { weather.refresh(settings.weatherCity) }
    }

    func join(_ e: CalendarStore.Event) {
        guard let link = e.link else { return }
        if SelfTest.isActive { SelfTest.note("join \(link.absoluteString)") } else { NSWorkspace.shared.open(link) }
        collapse()
    }

    /// The keyboard shortcut: opens the bar, or closes it again.
    func toggleCommandBar() {
        if command.isOpen { closeCommandBar(); return }
        if !isExpanded { expand() }
        withAnimation(Motion.page) { command.open() }
    }

    /// Return, or a click on a result.
    func runCommand() {
        guard command.run() else { return }
        closeCommandBar(after: toast == nil ? 0 : 1)
    }

    func closeCommandBar(after wait: Double = 0) {
        withAnimation(Motion.page) { command.close() }
        releaseKeyboard()
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, !self.command.isOpen, !self.isPointerInside() else { return }
            self.collapse()
        }
    }

    /// Goes to a tab from the keyboard, and stays long enough to look or to bring the pointer over.
    func show(_ t: NotchTab) {
        withAnimation(Motion.page) { tab = t; command.close() }
        releaseKeyboard()
        if t == .calendar { calendarOpened() }
        heldOpenUntil = Date().addingTimeInterval(5)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.1) { [weak self] in
            guard let self, Date() >= self.heldOpenUntil, !self.command.isOpen, !self.isPointerInside() else { return }
            self.collapse()
        }
    }

    // MARK: Lyrics

    /// The words (or the question whether to look them up) take over Home.
    var lyricsShown: Bool { lyricsOpen && nowPlaying.hasTrack }

    /// The line being sung is shown under the closed notch.
    var lyricsUnderNotch: Bool {
        activity == .music && settings.lyrics == .on && settings.lyricsWhenClosed && lyrics.lyrics?.isSynced == true
    }

    func coverClicked() {
        if settings.lyrics == .off { nowPlaying.openPlayer() } else { setLyricsOpen(!lyricsShown) }
    }

    func setLyricsOpen(_ open: Bool) {
        withAnimation(Motion.page) { lyricsOpen = open }
        updateLyrics()
        updateCamera()
    }

    /// Looks the words up only when they're about to be seen.
    private func updateLyrics() {
        let np = nowPlaying
        if settings.lyrics == .off, lyricsOpen { lyricsOpen = false }
        guard settings.lyrics == .on, np.hasTrack else { lyrics.forget(); return }
        guard lyricsShown || (settings.lyricsWhenClosed && np.isPlaying) else { return }
        lyrics.load(.init(title: np.title, artist: np.artist, album: np.album, seconds: Int(np.duration.rounded())))
    }

    /// Tabs shown in the strip. Drives only appears while there's something to eject.
    func isVisible(_ t: NotchTab) -> Bool {
        settings.isVisible(t) && (t != .drives || !drives.drives.isEmpty)
    }

    var visibleTabs: [NotchTab] { NotchTab.allCases.filter(isVisible) }

    var activity: LiveActivity? {
        if let p = popup { return .popup(p.kind) }
        if settings.activityPomodoro {
            if pomodoro.justFinished != nil { return .timerDone }
            if pomodoro.isRunning { return .timer }
            if countdown.isRunning { return .countdown }
            if stopwatch.isRunning { return .stopwatch }
        }
        if settings.activityCharging && battery.flash { return .charging }
        if nextEvent.current != nil { return .event }
        if settings.activityMusic && nowPlaying.isPlaying { return .music }
        return nil
    }

    func expand() {
        guard !isExpanded else { return }
        // Reopened before it finished closing: stay on the day being viewed. Otherwise start on
        // today, which may have changed since it closed.
        if let w = calendarResetWork { w.cancel(); calendarResetWork = nil } else { calendar.resetToToday() }
        if settings.startTab == .home && !isDragging { tab = .home }
        // Counting down to an event: show it, with its Join button.
        if nextEvent.current != nil && !isDragging { tab = .calendar }
        isExpanded = true
        Haptic.notchOpened()
        nowPlaying.isWatched = true
        popups.clear()
        nowPlaying.resync()
        if tab == .ai { ai.refresh() }
        if tab == .calendar { calendarOpened() }
        if tab == .sound { audio.reload(); appVolumes.recheckAccess() }
        if tab == .drives { drives.reload() }
        camera.refreshAccess()
    }

    func collapse() {
        guard isExpanded else { return }
        isExpanded = false
        nowPlaying.isWatched = false
        command.close()
        isDragging = false
        hoveredZone = nil
        // A finished or untouched conversion goes away; one still running stays.
        if let c = convert, !c.isWorking { convert = nil }
        // Browsed to another day? Open on today next time, but only switch once the
        // notch has finished closing, so the date doesn't visibly jump on the way out.
        let work = DispatchWorkItem { [weak self] in self?.calendarResetWork = nil; self?.calendar.resetToToday() }
        calendarResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeDuration, execute: work)
    }

    /// How long the closing animation (`Motion.height`) takes to settle.
    private static let closeDuration: Double = 0.6
    private var calendarResetWork: DispatchWorkItem?

    // MARK: Geometry

    /// The look to draw. A real notch is always drawn as a notch.
    var style: Settings.IslandStyle { hasNotch ? .notch : settings.islandStyle }
    /// Nothing to show in the closed island, so the slim styles can shrink away.
    private var isIdle: Bool { wingWidth == 0 }

    /// The concave curve where the island meets the menu bar; wider when open, so the
    /// panel flows out of the bar like part of macOS. Below zero: round corners (see NotchShape).
    var topRadius: CGFloat {
        guard isExpanded else { return closedTopRadius }
        return style == .pill ? -Self.outerRadius : openTopRadius
    }
    var openTopRadius: CGFloat { style == .pill || style == .halfPill ? 0 : 16 }
    private var closedTopRadius: CGFloat {
        switch style {
        case .notch: return 8
        case .halfPill: return 0
        case .pill: return -closedHeight / 2
        case .indent: return isIdle ? 5 : 8
        case .hidden: return isIdle ? 0 : 8
        }
    }
    var collapsedBottomRadius: CGFloat {
        switch style {
        // Idle, it hugs the real notch. Showing something, it's a rounder shape of its own.
        case .notch, .hidden: return isIdle ? 10 : lipHeight > 0 ? 18 : 14
        case .halfPill, .pill: return closedHeight / 2
        case .indent: return isIdle ? 4 : lipHeight > 0 ? 18 : 14
        }
    }
    /// Only the pill floats: this far below the top of the screen.
    var topGap: CGFloat { style == .pill ? (isExpanded ? 6 : 2) : 0 }
    /// Room for what hangs under the closed island's row (see `NotchLip`).
    var lipHeight: CGFloat {
        if let p = popup { return (p.title == nil ? 0 : 18) + (p.level == nil ? 0 : 8) + (p.title != nil && p.level == nil ? 3 : 0) }
        if activity == .charging, battery.percent != nil { return 8 }
        return lyricsUnderNotch ? 20 : 0
    }
    /// Height of what the closed island shows; with its gap the pill still fits the menu bar.
    var closedHeight: CGFloat { style == .pill ? notchSize.height - 2 : notchSize.height }
    /// The closed island's middle, between the wings. Without a camera to go round it can be short.
    private var closedBody: CGFloat {
        if hasNotch { return notchSize.width }
        switch style {
        case .halfPill: return notchSize.width
        case .notch: return 170
        case .pill: return isIdle ? 110 : 60
        case .indent: return 66
        case .hidden: return isIdle ? 120 : 66
        }
    }

    var wingWidth: CGFloat {
        let forActivity: CGFloat
        switch activity {
        case nil: forActivity = 0
        case .music: forActivity = max(notchSize.height + 6, 38)
        case .popup, .timer, .timerDone, .countdown, .stopwatch, .charging, .event: forActivity = 64
        }
        return petMood() != nil ? max(forActivity, petHeight * PetCanvas.aspect + 8) : forActivity
    }

    /// Brick fills the wing's height, less a little room above and below.
    var petHeight: CGFloat { max(notchSize.height - 6, 16) }

    var collapsedSize: CGSize {
        let height: CGFloat
        switch style {
        case .indent where isIdle: height = 9
        case .hidden where isIdle: height = 0
        default: height = closedHeight + lipHeight
        }
        return CGSize(width: closedBody + 2 * wingWidth + 2 * max(0, closedTopRadius), height: height)
    }

    /// The strip beside the camera: tabs on the left, status on the right.
    var headerHeight: CGFloat { max(notchSize.height, 28) }
    var panelSize: Settings.PanelSize { settings.panelSize }

    /// Height of the tab's content under the header.
    var contentHeight: CGFloat {
        // The same for every tab, so switching tabs never changes the island's shape.
        panelSize == .small ? 96 : 100
    }

    /// Room for one tab icon in the strip, and the extra the selected tab needs for its name.
    static let tabSlot: CGFloat = 23
    static let tabTitleExtra: CGFloat = 62
    /// Even margin between the content and the panel's edges; inner corner radii are
    /// the outer radius minus this, so rounded shapes sit concentric to the panel.
    static let margin: CGFloat = 12
    static let outerRadius: CGFloat = 32
    static var innerRadius: CGFloat { outerRadius - margin }

    /// Tabs on both sides of the camera, the gear after them; no clock or battery
    /// (the menu bar shows those), so the island stays narrow.
    var headerTabs: (left: [NotchTab], right: [NotchTab]) {
        let t = visibleTabs
        let k = (t.count + 1) / 2
        return (Array(t.prefix(k)), Array(t.dropFirst(k)))
    }

    /// Split header only: an update is waiting, so the right side shows its button too.
    var splitUpdateShown: Bool {
        let u = UpdateChecker.shared
        return (u.availableVersion != nil || u.state == .downloading || u.state == .installing)
    }

    var expandedSize: CGSize {
        let base: CGFloat
        switch panelSize {
        case .small: base = max(460, notchSize.width + 270) // 460 x 144: picked from side-by-side renders
        case .medium: base = max(450, notchSize.width + 260) // music and a square mirror: picked from side-by-side renders // about the size of the reference pictures
        }
        // Never too narrow for the tab icons beside the camera. A drawn notch gets room for its curves.
        let h = headerTabs
        let tabs = CGFloat(max(h.left.count, h.right.count + 1 + (splitUpdateShown ? 1 : 0))) * Self.tabSlot
        let needed = 2 * (tabs + 8 + 8) + notchSize.width + 2 * openTopRadius + 2 * Self.margin
        return CGSize(width: max(base + (hasNotch ? 0 : 2 * openTopRadius), needed).rounded(), height: headerHeight + 4 + contentHeight + Self.margin)
    }

    /// Width of each side of the header, left and right of the camera.
    var headerWingWidth: CGFloat {
        let inner = expandedSize.width - 2 * openTopRadius - 2 * Self.margin
        return max(0, (inner - notchSize.width) / 2 - 8)
    }

    /// The selected tab shows its name only when the strip has room for it.
    var showsTabTitles: Bool {
        let h = headerTabs
        let icons = CGFloat(max(h.left.count, h.right.count + (h.right.isEmpty ? 0 : 1))) * Self.tabSlot
        return panelSize != .small && headerWingWidth >= icons + Self.tabTitleExtra
    }

    // MARK: Two-finger swipe on the calendar's week strip

    /// The week strip's frame in the panel (top-left origin), reported by the view.
    var weekStripFrame: CGRect { calendar.stripFrame }
    private var swipeActive = false
    private var swipeLocked = false

    /// Horizontal two-finger scrolls over the date row move through the days: the dates
    /// follow the fingers, each day that passes gives a haptic tick and selects the next
    /// day, a flick keeps coasting, and it always comes to rest exactly on a day.
    /// Returns true if the event was used.
    func handleScroll(at point: CGPoint, deltaX: CGFloat, deltaY: CGFloat, began: Bool, ended: Bool, momentum: Bool) -> Bool {
        if began { coverSwipe.begin(at: point, allowed: isExpanded && tab == .home && nowPlaying.hasTrack && !isDragging && convert == nil) }
        if coverSwipe.isActive {
            if ended { coverSwipe.letGo() } else if !momentum { coverSwipe.move(by: deltaX) }
            return true
        }
        let cal = calendar
        if began {
            snapWork?.cancel(); snapWork = nil
            swipeActive = isExpanded && tab == .calendar && !isDragging
                && weekStripFrame.insetBy(dx: -6, dy: -10).contains(point)
            if swipeActive { cal.finishSettle(); swipeLocked = false }
        }
        if momentum {
            // The coast after a flick: keep moving, then rest on a day when it ends.
            guard coasting else { return false }
            snapWork?.cancel(); snapWork = nil
            moveDays(by: deltaX * 0.9)
            scheduleSnap(after: 0.12)
            return true
        }
        guard swipeActive else { return false }
        if !ended {
            // Decide once per gesture whether it's sideways (ours) or up/down (not ours).
            if !swipeLocked && (abs(deltaX) > 0.5 || abs(deltaY) > 0.5) {
                if abs(deltaY) > abs(deltaX) * 1.2 { swipeActive = false; cal.snapToDay(); return false }
                swipeLocked = true
            }
            moveDays(by: deltaX)
            return true
        }
        // Fingers lifted: a coast may follow; if none comes, rest on the nearest day.
        swipeActive = false
        coasting = swipeLocked
        scheduleSnap(after: 0.08)
        return true
    }

    private var snapWork: DispatchWorkItem?
    private var coasting = false

    private func moveDays(by dx: CGFloat) {
        let cal = calendar
        cal.pageOffset += dx
        let half = cal.dayWidth / 2
        while cal.pageOffset <= -half { cal.stepDay(1); Haptic.dayScrolled() }
        while cal.pageOffset >= half { cal.stepDay(-1); Haptic.dayScrolled() }
    }

    private func scheduleSnap(after s: Double) {
        snapWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            self?.coasting = false
            self?.calendar.snapToDay()
        }
        snapWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    // MARK: Drops

    /// What a drop carried, once loaded.
    struct Payload {
        /// Real files, and Brim's own copies of things that came without one, like a photo out of an app.
        var files: [URL] = []
        var links: [URL] = []
        var texts: [String] = []
        var isEmpty: Bool { files.isEmpty && links.isEmpty && texts.isEmpty }
        var shareItems: [Any] { files as [Any] + links + texts }
    }

    func handleDrop(_ providers: [NSItemProvider], zone: DropZone) -> Bool {
        guard !providers.isEmpty else { return false }
        Self.load(providers) { [weak self] payload in self?.deliver(payload, to: zone) }
        isDragging = false
        hoveredZone = nil
        return true
    }

    static func load(_ providers: [NSItemProvider], completion: @escaping (Payload) -> Void) {
        // One slot each, so several things keep the order they were dragged in.
        var parts = [Payload](repeating: Payload(), count: providers.count)
        let group = DispatchGroup()
        let lock = NSLock()
        for (i, p) in providers.enumerated() {
            group.enter()
            func done(_ change: ((inout Payload) -> Void)?) {
                lock.lock(); change?(&parts[i]); lock.unlock()
                group.leave()
            }
            /// Tries each way in turn until one gives something.
            func attempt(_ ways: ArraySlice<Way>) {
                guard let way = ways.first else { return done(nil) }
                let next = { attempt(ways.dropFirst()) }
                switch way {
                case .url:
                    guard p.canLoadObject(ofClass: URL.self) else { return next() }
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return next() }
                        done { if url.isFileURL { $0.files.append(url) } else { $0.links.append(url) } }
                    }
                case .text:
                    guard p.canLoadObject(ofClass: NSString.self) else { return next() }
                    _ = p.loadObject(ofClass: NSString.self) { s, _ in
                        guard let s = s as? String, !s.isEmpty else { return next() }
                        done { $0.texts.append(s) }
                    }
                case .content(let type):
                    p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                        // The file is gone once this returns, so copy it now.
                        guard let url, let kept = try? keep(url, type, p.suggestedName) else { return next() }
                        done { $0.files.append(kept) }
                    }
                }
            }
            attempt(ways(p)[...])
        }
        group.notify(queue: .main) {
            completion(parts.reduce(into: Payload()) { $0.files += $1.files; $0.links += $1.links; $0.texts += $1.texts })
        }
    }

    private enum Way { case url, text, content(String) }

    /// How to read something dropped, best first: the file itself, then a picture, film or other
    /// content, then a link, then text, then whatever else it is.
    private static func ways(_ p: NSItemProvider) -> [Way] {
        // Types only the app they came from knows have no UTType.
        let types = p.registeredTypeIdentifiers.map { (id: $0, type: UTType($0)) }
        func any(_ kinds: [UTType], _ t: UTType?) -> Bool { kinds.contains { t?.conforms(to: $0) == true } }
        let media = types.filter { any([.image, .audiovisualContent, .pdf, .archive], $0.type) }.map(\.id)
        let rest = types.filter { !media.contains($0.id) && !any([.url], $0.type) }.map(\.id)
        let hasFile = types.contains { any([.fileURL], $0.type) }
        return (hasFile ? [.url] : []) + media.map(Way.content) + (hasFile ? [] : [.url]) + [.text] + rest.map(Way.content)
    }

    private static func keep(_ url: URL, _ type: String, _ name: String?) throws -> URL {
        var file = name ?? url.lastPathComponent
        if UTType(filenameExtension: (file as NSString).pathExtension) == nil {
            let ext = url.pathExtension.isEmpty ? UTType(type)?.preferredFilenameExtension : url.pathExtension
            if let ext { file += "." + ext }
        }
        let out = try Shelf.arrival(file)
        try FileManager.default.copyItem(at: url, to: out)
        return out
    }

    /// Sends a loaded drop to the chosen place. `airDropper` is swapped out by the self-test.
    var airDropper: ([Any]) -> Void = { items in
        NSApp.activate(ignoringOtherApps: true) // AirDrop's picker needs Brim in front
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: items)
    }

    func deliver(_ p: Payload, to zone: DropZone) {
        guard !p.isEmpty else { showToast("That couldn't be read"); return }
        switch zone {
        case .airdrop:
            airDropper(p.shareItems)
            showToast("Opening AirDrop…")
        case .convert:
            let files = p.files + p.texts.compactMap { try? Shelf.saveText($0) }
            if files.isEmpty { showToast("Drop a file to convert it"); return }
            // A new one would take its place, and with it the progress and where the files went.
            if convert?.isWorking == true { showToast("Still converting. Try again when it's done"); return }
            guard let session = ConvertSession(urls: files) else { showToast("Brim can't convert that kind of file"); return }
            convert = session
        case .shelf:
            let made = p.links.compactMap { try? Shelf.saveLink($0) } + p.texts.compactMap { try? Shelf.saveText($0) }
            let kept = (p.files + made).filter { shelf.add($0) }.count
            tab = .shelf
            if convert?.isWorking == false { convert = nil }
            showToast(kept == p.files.count + p.links.count + p.texts.count ? "Added to Shelf" : "Couldn't keep everything")
        }
    }

    func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            if self?.toast == text { self?.toast = nil }
        }
    }
}
