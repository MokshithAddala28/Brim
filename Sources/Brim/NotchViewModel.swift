import AppKit
import Combine
import SwiftUI

enum NotchTab: String, CaseIterable, Identifiable {
    case home, calendar, system, sound, clipboard, shelf, ai, drives
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .calendar: return "calendar"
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
        case .airdrop: return "Send to a nearby device"
        case .convert: return "Change the file type"
        case .shelf: return "Park it for later"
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
    case timerDone, timer, charging, music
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

    private var bag = Set<AnyCancellable>()

    init() {
        let publishers: [ObservableObjectPublisher] = [
            nowPlaying.objectWillChange, pomodoro.objectWillChange, battery.objectWillChange, settings.objectWillChange,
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
                self.updateCamera()
                self.system.keepsHistory = self.settings.showSystem || self.settings.showPet
                if !self.isVisible(self.tab) { self.tab = .home }
            }
            .store(in: &bag)
        // The last drive was ejected while the Drives tab was open: go home.
        drives.$drives
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isVisible(self.tab) else { return }
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { self.tab = .home }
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
                self.system.isActive = expanded && (tab == .system || (tab == .home && size == .large))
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
        settings.compactCard == .camera
    }

    private func updateCamera() {
        camera.isVisible = isExpanded && tab == .home && cameraOnHome
    }

    /// Tabs shown in the strip. Drives only appears while there's something to eject.
    func isVisible(_ t: NotchTab) -> Bool {
        settings.isVisible(t) && (t != .drives || !drives.drives.isEmpty)
    }

    var visibleTabs: [NotchTab] { NotchTab.allCases.filter(isVisible) }

    var activity: LiveActivity? {
        if settings.activityPomodoro {
            if pomodoro.justFinished != nil { return .timerDone }
            if pomodoro.isRunning { return .timer }
        }
        if settings.activityCharging && battery.flash { return .charging }
        if settings.activityMusic && nowPlaying.isPlaying { return .music }
        return nil
    }

    func expand() {
        guard !isExpanded else { return }
        // Reopened before it finished closing: stay on the day being viewed.
        calendarResetWork?.cancel(); calendarResetWork = nil
        if settings.startTab == .home && !isDragging { tab = .home }
        isExpanded = true
        Haptic.notchOpened()
        nowPlaying.resync()
        if tab == .ai { ai.refresh() }
        if tab == .calendar || (tab == .home && panelSize != .small) { calendar.reload() }
        if tab == .sound { audio.reload(); appVolumes.recheckAccess() }
        if tab == .drives { drives.reload() }
        camera.refreshAccess()
    }

    func collapse() {
        guard isExpanded else { return }
        isExpanded = false
        isDragging = false
        hoveredZone = nil
        // A finished or untouched conversion goes away; one still running stays.
        if let c = convert, !c.isWorking { convert = nil }
        // Browsed to another day? Open on today next time, but only switch once the
        // notch has finished closing, so the date doesn't visibly jump on the way out.
        let work = DispatchWorkItem { [weak self] in self?.calendar.resetToToday() }
        calendarResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeDuration, execute: work)
    }

    /// How long the closing animation (`brimSpring`) takes to settle.
    private static let closeDuration: Double = 0.6
    private var calendarResetWork: DispatchWorkItem?

    // MARK: Geometry

    var topRadius: CGFloat { hasNotch ? 8 : 0 }
    var collapsedBottomRadius: CGFloat { hasNotch ? 10 : notchSize.height / 2 }

    var wingWidth: CGFloat {
        let forActivity: CGFloat
        switch activity {
        case nil: forActivity = 0
        case .music: forActivity = max(notchSize.height + 6, 38)
        case .timer, .timerDone, .charging: forActivity = 64
        }
        return petMood() != nil ? max(forActivity, petHeight * PetCanvas.aspect + 8) : forActivity
    }

    /// Brick fills the wing's height, less a little room above and below.
    var petHeight: CGFloat { max(notchSize.height - 6, 16) }

    var collapsedSize: CGSize {
        CGSize(width: notchSize.width + 2 * wingWidth + 2 * topRadius, height: notchSize.height)
    }

    /// The strip beside the camera: tabs on the left, status on the right.
    var headerHeight: CGFloat { max(notchSize.height, 28) }
    var panelSize: Settings.PanelSize { settings.panelSize }

    /// Height of the tab's content under the header.
    var contentHeight: CGFloat {
        switch panelSize {
        case .small: return 96 // same for every tab, so switching tabs never changes the island's shape
        case .medium: return 118
        case .large: return 230
        }
    }

    /// Room for one tab icon in the strip, and the extra the selected tab needs for its name.
    static let tabSlot: CGFloat = 23
    static let tabTitleExtra: CGFloat = 62
    /// Even margin between the content and the panel's edges; inner corner radii are
    /// the outer radius minus this, so rounded shapes sit concentric to the panel.
    static let margin: CGFloat = 12
    static let outerRadius: CGFloat = 20
    static var innerRadius: CGFloat { outerRadius - margin }

    /// Compact and Standard put tabs on both sides of the camera, the gear after them, and
    /// leave out the clock and battery (the menu bar shows those), so the island stays narrow.
    var headerTabs: (left: [NotchTab], right: [NotchTab]) {
        let t = visibleTabs
        guard panelSize != .large else { return (t, []) }
        let k = (t.count + 1) / 2
        return (Array(t.prefix(k)), Array(t.dropFirst(k)))
    }

    /// Split header only: an update is waiting, so the right side shows its button too.
    var splitUpdateShown: Bool {
        let u = UpdateChecker.shared
        return panelSize != .large && (u.availableVersion != nil || u.state == .downloading || u.state == .installing)
    }

    var expandedSize: CGSize {
        let base: CGFloat
        switch panelSize {
        case .small: base = max(460, notchSize.width + 270) // 460 x 144: picked from side-by-side renders
        case .medium: base = max(680, notchSize.width + 490)
        case .large: base = max(760, notchSize.width + 570)
        }
        // Never too narrow for the tab icons beside the camera.
        let h = headerTabs
        let tabs = panelSize == .large
            ? CGFloat(visibleTabs.count) * Self.tabSlot
            : CGFloat(max(h.left.count, h.right.count + 1 + (splitUpdateShown ? 1 : 0))) * Self.tabSlot
                + (panelSize == .medium ? Self.tabTitleExtra : 0)
        let needed = 2 * (tabs + 8 + 8) + notchSize.width + 2 * topRadius + 2 * Self.margin
        return CGSize(width: max(base, needed).rounded(), height: headerHeight + 4 + contentHeight + Self.margin)
    }

    /// Width of each side of the header, left and right of the camera.
    var headerWingWidth: CGFloat {
        let inner = expandedSize.width - 2 * topRadius - 2 * Self.margin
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
        var files: [URL] = []
        var links: [URL] = []
        var texts: [String] = []
        var images: [NSImage] = []
        var isEmpty: Bool { files.isEmpty && links.isEmpty && texts.isEmpty && images.isEmpty }
        var shareItems: [Any] {
            var a: [Any] = []
            a += files; a += links; a += texts; a += images
            return a
        }
    }

    func handleDrop(_ providers: [NSItemProvider], zone: DropZone) -> Bool {
        guard !providers.isEmpty else { return false }
        Self.load(providers) { [weak self] payload in self?.deliver(payload, to: zone) }
        isDragging = false
        hoveredZone = nil
        return true
    }

    static func load(_ providers: [NSItemProvider], completion: @escaping (Payload) -> Void) {
        var payload = Payload()
        let group = DispatchGroup()
        let lock = NSLock()
        for p in providers {
            group.enter()
            if p.canLoadObject(ofClass: URL.self) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    lock.lock()
                    if let url { if url.isFileURL { payload.files.append(url) } else { payload.links.append(url) } }
                    lock.unlock(); group.leave()
                }
            } else if p.canLoadObject(ofClass: NSImage.self) {
                _ = p.loadObject(ofClass: NSImage.self) { img, _ in
                    lock.lock(); if let img = img as? NSImage { payload.images.append(img) }; lock.unlock(); group.leave()
                }
            } else if p.canLoadObject(ofClass: NSString.self) {
                _ = p.loadObject(ofClass: NSString.self) { str, _ in
                    lock.lock(); if let str = str as? String { payload.texts.append(str) }; lock.unlock(); group.leave()
                }
            } else {
                group.leave()
            }
        }
        group.notify(queue: .main) { completion(payload) }
    }

    /// Sends a loaded drop to the chosen place. `airDropper` is swapped out by the self-test.
    var airDropper: ([Any]) -> Void = { items in
        NSApp.activate(ignoringOtherApps: true) // AirDrop's picker needs Brim in front
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: items)
    }

    func deliver(_ p: Payload, to zone: DropZone) {
        guard !p.isEmpty else { return }
        switch zone {
        case .airdrop:
            airDropper(p.shareItems)
            showToast("Opening AirDrop…")
        case .convert:
            if p.files.isEmpty { showToast("Drop a file to convert it"); return }
            guard let session = ConvertSession(urls: p.files) else { showToast("Brim can't convert that kind of file"); return }
            convert = session
        case .shelf:
            p.files.forEach { shelf.add($0) }
            tab = .shelf
            showToast(p.files.isEmpty ? "Only files can go on the Shelf" : "Added to Shelf")
        }
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            if self?.toast == text { self?.toast = nil }
        }
    }
}
