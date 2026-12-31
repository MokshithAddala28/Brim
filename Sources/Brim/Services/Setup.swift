import AVFoundation
import AppKit
import EventKit

/// The welcome window a new user sees once: what it shows, and the permissions it asks for.
final class Setup: ObservableObject {
    // MARK: Whether to show it

    private static let key = "setupDone"

    /// True from the first launch until the window is closed. People who already used Brim before
    /// this window existed are left alone. Saved straight away, because macOS may restart Brim
    /// halfway through to apply a permission.
    static private(set) var isPending: Bool = {
        guard !SelfTest.isActive else { return false }
        let d = UserDefaults.standard
        if let done = d.object(forKey: key) as? Bool { return !done }
        let saved = d.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        let isNew = looksNew(savedKeys: Array(saved.keys),
                             asked: AVCaptureDevice.authorizationStatus(for: .video) != .notDetermined
                                || EKEventStore.authorizationStatus(for: .event) != .notDetermined)
        d.set(!isNew, forKey: key)
        return isNew
    }()

    static func looksNew(savedKeys: [String], asked: Bool) -> Bool {
        !asked && !savedKeys.contains { !$0.hasPrefix("NS") && !$0.hasPrefix("selftest.") && !$0.hasSuffix(".selftest") }
    }

    static func finish() {
        guard isPending else { return }
        isPending = false
        UserDefaults.standard.set(true, forKey: key)
    }

    // MARK: Pages

    enum Page: Int, CaseIterable { case welcome, permissions, ready }
    @Published var page = Page.welcome

    // MARK: Permissions

    enum Item: String, CaseIterable, Identifiable {
        case calendar, camera, music, spotify
        var id: String { rawValue }
        var player: NowPlaying.Player? { self == .music ? .music : self == .spotify ? .spotify : nil }
    }

    enum State: String { case ask, asking, granted, denied }

    @Published private(set) var states: [Item: State] = [:]
    let items: [Item]
    let hasNotch: Bool

    private let calendar: CalendarStore
    private let camera: CameraPreview
    private var timer: Timer?
    private var isChecking = false

    init(calendar: CalendarStore, camera: CameraPreview, hasNotch: Bool, items: [Item]? = nil) {
        self.calendar = calendar
        self.camera = camera
        self.hasNotch = hasNotch
        self.items = items ?? Item.allCases.filter {
            if $0 == .camera { return AVCaptureDevice.default(for: .video) != nil }
            guard let p = $0.player else { return true }
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: p.bundleID) != nil
        }
        guard !SelfTest.isActive else { return }
        // A player can only be checked while it's open, so start from its last known answer.
        for i in self.items where i.player != nil && UserDefaults.standard.bool(forKey: Self.savedKey(i)) { states[i] = .granted }
        check()
        // Also notices a switch flipped in System Settings.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.check() }
    }

    deinit { timer?.invalidate() }

    func state(_ i: Item) -> State { states[i] ?? .ask }

    /// The row's button.
    func press(_ i: Item) {
        if SelfTest.isActive { states[i] = .granted; return } // never ask for real permission from a test
        switch state(i) {
        case .granted, .asking: return
        case .denied: openPrivacySettings(i)
        case .ask:
            NSApp.activate(ignoringOtherApps: true) // so the system prompt comes to the front
            if let p = i.player { ask(p, for: i); return }
            if i == .calendar { calendar.requestAccess(); return }
            AVCaptureDevice.requestAccess(for: .video) { _ in
                DispatchQueue.main.async { self.camera.refreshAccess(); self.check() }
            }
        }
    }

    /// Self-test only: pretend a permission is in this state.
    func debugSet(_ i: Item, _ s: State) { states[i] = s }

    private func openPrivacySettings(_ i: Item) {
        let pane: String
        switch i {
        case .calendar: pane = Self.calendarParts.first == .granted ? "Privacy_Reminders" : "Privacy_Calendars"
        case .camera: pane = "Privacy_Camera"
        case .music, .spotify: pane = "Privacy_Automation"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }

    /// Reads every permission. Never shows a prompt.
    private func check() {
        if items.contains(.calendar) { set(.calendar, Self.both(Self.calendarParts)) }
        if items.contains(.camera) { set(.camera, Self.cameraState) }
        guard !isChecking else { return }
        isChecking = true
        let players = items.filter { $0.player != nil && state($0) != .asking }
        DispatchQueue.global(qos: .utility).async {
            let found = players.compactMap { i in Self.playerState(i.player!.bundleID, ask: false).map { (i, $0) } }
            DispatchQueue.main.async {
                self.isChecking = false
                for (i, s) in found where self.state(i) != .asking { self.set(i, s) }
            }
        }
    }

    private func set(_ i: Item, _ s: State) {
        guard state(i) != s else { return }
        states[i] = s
        if i.player != nil, s != .asking { UserDefaults.standard.set(s == .granted, forKey: Self.savedKey(i)) }
    }

    private static func savedKey(_ i: Item) -> String { "setupAllowed.\(i.rawValue)" }

    static var cameraState: State {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .notDetermined: return .ask
        default: return .denied
        }
    }

    /// Calendar, then Reminders: one row, two macOS prompts.
    static var calendarParts: [State] {
        [EKEntityType.event, .reminder].map {
            switch CalendarStore.access(for: $0) {
            case .granted: return .granted
            case .unknown: return .ask
            case .denied: return .denied
            }
        }
    }

    static func both(_ parts: [State]) -> State {
        if parts.contains(.ask) { return .ask }
        return parts.contains(.denied) ? .denied : .granted
    }

    // MARK: Music apps

    private static func isOpen(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// macOS only asks about an app that's open, so a closed player is opened out of sight and closed again.
    private func ask(_ p: NowPlaying.Player, for i: Item) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: p.bundleID) else { return }
        set(i, .asking)
        let wasOpen = Self.isOpen(p.bundleID)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = true
        config.addsToRecentItems = false
        let answer = { (app: NSRunningApplication?) in
            var result: State?
            let end = Date().addingTimeInterval(10)
            // nil: not ready to be asked yet.
            repeat {
                result = Self.playerState(p.bundleID, ask: true)
                if result == nil { Thread.sleep(forTimeInterval: 0.3) }
            } while result == nil && Date() < end
            app?.terminate()
            DispatchQueue.main.async {
                self.set(i, result ?? .ask)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        if wasOpen { DispatchQueue.global().async { answer(nil) }; return }
        NSWorkspace.shared.openApplication(at: url, configuration: config) { app, _ in
            DispatchQueue.global().async { answer(app) }
        }
    }

    /// nil if the app isn't open: macOS can then wait forever instead of answering.
    /// Never call this on the main thread. With `ask`, it waits for the person to answer.
    static func playerState(_ bundleID: String, ask: Bool) -> State? {
        guard isOpen(bundleID) else { return nil }
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return nil }
        let status = withExtendedLifetime(target) {
            AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask)
        }
        switch Int(status) {
        case 0: return .granted
        case Int(errAEEventNotPermitted): return .denied
        case -1744: return .ask // errAEEventWouldRequireUserConsent
        default: return nil
        }
    }
}
