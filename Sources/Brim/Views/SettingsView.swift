import AppKit
import SwiftUI

/// The pages in the Settings sidebar.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, notch, tabs, commands, music, sound, haptics, pomodoro, clipboard, faceUnlock, updates
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .notch: return "Notch"
        case .tabs: return "Tabs"
        case .commands: return "Command Bar"
        case .music: return "Music"
        case .sound: return "Sound"
        case .haptics: return "Haptics"
        case .pomodoro: return "Pomodoro"
        case .clipboard: return "Clipboard"
        case .faceUnlock: return "Face Unlock"
        case .updates: return "Updates"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .notch: return "rectangle.topthird.inset.filled"
        case .tabs: return "square.grid.2x2.fill"
        case .commands: return "command"
        case .music: return "music.note"
        case .sound: return "speaker.wave.2.fill"
        case .haptics: return "hand.tap.fill"
        case .pomodoro: return "timer"
        case .clipboard: return "doc.on.clipboard.fill"
        case .faceUnlock: return "faceid"
        case .updates: return "arrow.down.circle.fill"
        }
    }

    /// Icon tile colour, like System Settings.
    var tint: Color {
        switch self {
        case .general: return .gray
        case .notch: return .black
        case .tabs: return .blue
        case .commands: return .teal
        case .music: return .cyan
        case .sound: return .pink
        case .haptics: return .purple
        case .pomodoro: return .red
        case .clipboard: return .orange
        case .faceUnlock: return .green
        case .updates: return .indigo
        }
    }
}

final class SettingsNav: ObservableObject {
    @Published var page: SettingsPage? = .general
}

/// Coloured rounded tile with a white symbol, as in System Settings' sidebar.
struct SettingsIcon: View {
    var page: SettingsPage
    var size: CGFloat = 20
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(page.tint.gradient)
            .overlay(Image(systemName: page.symbol)
                .font(.system(size: size * 0.55, weight: .semibold))
                .foregroundColor(.white))
            .frame(width: size, height: size)
    }
}

struct SettingsView: View {
    @StateObject private var nav = SettingsNav()
    @ObservedObject var updates = UpdateChecker.shared
    var startPage: SettingsPage = .general

    private var pages: [SettingsPage] {
        SettingsPage.allCases.filter { $0 != .updates || updates.isConfigured }
    }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $nav.page) {
                ForEach(pages) { p in
                    HStack(spacing: 8) {
                        SettingsIcon(page: p)
                        Text(p.title)
                    }
                    .padding(.vertical, 1)
                    .tag(p)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 190)
            Divider()
            SettingsDetail(page: nav.page ?? .general)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 520)
        .onAppear { if nav.page == .general { nav.page = startPage } }
        // The window's title names the page, as in System Settings.
        .onReceive(nav.$page) { p in SettingsWindowController.shared.window?.title = p?.title ?? "Brim Settings" }
    }
}

/// One page's controls.
struct SettingsDetail: View {
    var page: SettingsPage
    @ObservedObject var settings = Settings.shared
    @ObservedObject var updates = UpdateChecker.shared
    @ObservedObject var apps = AppVolumes.shared
    @ObservedObject var keys = LevelKeys.shared

    var body: some View {
        Form {
            switch page {
            case .general: general
            case .notch: notch
            case .tabs: tabs
            case .commands: commands
            case .music: music
            case .sound: sound
            case .haptics: haptics
            case .pomodoro: pomodoro
            case .clipboard: clipboard
            case .faceUnlock: faceUnlock
            case .updates: updatesPage
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.autoCheckUpdates) { on in if on { updates.startAutomaticChecks() } }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Pages

    @ViewBuilder private var general: some View {
        Section {
            Toggle("Launch Brim at login", isOn: Binding(get: { settings.launchAtLogin },
                                                         set: { settings.launchAtLogin = $0 }))
        }
        Section {
            LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
            HStack {
                note("Puts every setting back the way it was when you installed Brim. Face unlock is not changed.")
                Spacer()
                Button("Reset to Defaults…") { confirmReset() }
            }
        } header: { Text("About") }
    }

    @ViewBuilder private var notch: some View {
        Section {
            HStack(spacing: 10) {
                ForEach(Settings.PanelSize.allCases) { s in
                    SizeChoice(size: s, selected: settings.panelSize == s) { settings.panelSize = s }
                }
            }
            .padding(.vertical, 4)
            note("How big the notch gets when you move the pointer to it. Compact shows music with a timer or mirror; Standard shows music with the camera mirror.")
            if settings.panelSize == .small {
                Picker("Next to music in Compact", selection: $settings.compactCard) {
                    ForEach(Settings.CompactCard.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        } header: { Text("Size when open") }

        Section {
            HStack(spacing: 6) {
                ForEach(Settings.IslandStyle.allCases) { s in
                    StyleChoice(style: s, selected: settings.islandStyle == s) { settings.islandStyle = s }
                }
            }
            .padding(.vertical, 4)
            note((NotchGeometry.preferredScreen().map { NotchGeometry(screen: $0).hasNotch } ?? false)
                 ? "This Mac has a notch, so Brim uses that. Your choice here is for when Brim is on a screen without one, like a monitor with the lid closed."
                 : "How Brim looks at the top of the screen while it's closed. Point at the top centre to open it. Small indent and Hidden grow by themselves when music plays or a timer runs.")
        } header: { Text("Style without a notch") }

        Section {
            Picker("Open delay", selection: $settings.openDelay) {
                ForEach(Settings.OpenDelay.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            note("A short delay stops the notch opening when you only pass by on the way to the menu bar.")
            Picker("When it opens, show", selection: $settings.startTab) {
                ForEach(Settings.StartTab.allCases) { Text($0.rawValue).tag($0) }
            }
        } header: { Text("Opening") }

        Section {
            Toggle(isOn: $settings.showPet) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Brick, the notch pet")
                    Text("Joins in with music, the charger and every finished focus session.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            Toggle("Now playing", isOn: $settings.activityMusic)
            Toggle("Focus, timer and stopwatch", isOn: $settings.activityPomodoro)
            Toggle("Charger connected", isOn: $settings.activityCharging)
            Toggle(isOn: $settings.activityEvents) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next event")
                    Text("Counts down the last 10 minutes, with a Join button when you open it.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .disabled(!settings.showCalendar)
        } header: { Text("Live activities in the closed notch") }

        Section {
            Toggle(isOn: $settings.showLevels) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show volume and brightness in the notch")
                    Text("Replaces macOS's own display when you press the keys. Turn it off to get that one back.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .onChange(of: settings.showLevels) { on in if on && !keys.isAllowed { keys.ask() } }
            if settings.showLevels {
                LabeledContent("Accessibility") {
                    if keys.isAllowed { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundColor(.green) } else { Button("Allow…") { keys.ask() } }
                }
                if !keys.isAllowed {
                    note("macOS keeps showing its own until you allow this. Brim then answers the volume, mute and brightness keys. It never sees what you type.")
                }
            }
        } header: { Text("Volume and brightness keys") }
        // Notices the switch being flipped in System Settings.
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in keys.recheck() }

        Section {
            Toggle("Battery low or fully charged", isOn: $settings.popupBattery)
            Toggle("Headphones connected", isOn: $settings.popupHeadphones)
        } header: { Text("Pop-ups in the closed notch") } footer: {
            note("They show for a moment, then the notch goes back to normal.")
        }
    }

    @ViewBuilder private var tabs: some View {
        Section {
            tabToggle(.calendar, $settings.showCalendar)
            tabToggle(.timer, $settings.showTimer, detail: "Focus sessions, a timer, a stopwatch and your week")
            tabToggle(.system, $settings.showSystem, detail: "CPU, GPU and memory, with a graph of the last minute")
            tabToggle(.sound, $settings.showSound, detail: "Output, microphone and each app's volume")
            tabToggle(.clipboard, $settings.showClipboard)
            tabToggle(.shelf, $settings.showShelf)
            tabToggle(.ai, $settings.showAI)
            tabToggle(.drives, $settings.showDrives, detail: "Only appears while a drive or disk image is connected")
        } header: { Text("Tabs in the notch") } footer: {
            note("Turning tabs off makes the notch narrower.")
        }
        Section {
            WeatherSettings(settings: settings, weather: Weather.shared)
        } header: { Text("Calendar tab") } footer: {
            note("While weather is on, Brim asks open-meteo.com, a free weather service, for your city's forecast when you open the Calendar tab. It sends the city's position, rounded to about a kilometer, and nothing else. Searching sends the name you type. Brim never asks where your Mac is, and sends nothing at all while this is off.")
        }
        Section {
            Toggle(isOn: $settings.showKeepAwake) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Show the Keep Mac Awake switch")
                    Text("Stops your Mac going to sleep by itself. The screen still can.").font(.caption).foregroundColor(.secondary)
                }
            }
            .disabled(!settings.showSystem)
        } header: { Text("System tab") } footer: {
            note("Hiding the switch, or the System tab, lets your Mac sleep as usual. Closing a MacBook's lid still puts it to sleep.")
        }
    }

    private func tabToggle(_ tab: NotchTab, _ on: Binding<Bool>, detail: String? = nil) -> some View {
        Toggle(isOn: on) {
            HStack(spacing: 8) {
                Image(systemName: tab.symbol).frame(width: 18).foregroundColor(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tab.title)
                    if let detail { Text(detail).font(.caption).foregroundColor(.secondary) }
                }
            }
        }
    }

    @ViewBuilder private var commands: some View {
        Section {
            Picker("Open with", selection: $settings.commandKey) {
                ForEach(HotKey.Choice.allCases) { Text($0.rawValue).tag($0) }
            }
            note("Works in any app. Press it, type a few letters, press Return. Press it again or Esc to close. If nothing happens, another app uses the same keys: pick different ones.")
        } header: { Text("Keyboard shortcut") }
        Section {
            ForEach([("tea 4 min", "Starts a timer called Tea"), ("15% of 80", "Works it out; Return copies it"), ("10 km in miles", "Turns one unit into another"),
                     ("awake 2 hours", "Keeps your Mac from sleeping"), ("note Buy milk", "Jots it down on the Clipboard tab"), ("cal", "Goes to the Calendar tab"),
                     ("safari", "Opens an app"), ("a word you copied", "Finds it in your clipboard history")], id: \.0) { ex in
                LabeledContent(ex.0, value: ex.1)
            }
        } header: { Text("Things to type") }
    }

    @ViewBuilder private var music: some View {
        Section {
            Toggle(isOn: Binding(get: { settings.lyrics == .on }, set: { settings.lyrics = $0 ? .on : .off })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lyrics")
                    Text("Click the song's cover in the notch to turn it over and read along. Click a line to jump to it.").font(.caption).foregroundColor(.secondary)
                }
            }
            Toggle(isOn: $settings.lyricsWhenClosed) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Also under the closed notch")
                    Text("Just the line being sung.").font(.caption).foregroundColor(.secondary)
                }
            }
            .disabled(settings.lyrics != .on)
        } header: { Text("Lyrics") } footer: {
            note("While this is on, Brim looks up the song you're reading along with at lrclib.net, a free lyrics library. It sends the song's name, artist, album and length. Nothing else is sent, and nothing at all while this is off.")
        }
        Section {
            note("Swipe the cover with two fingers to skip a song. Drag the line under the song to move through it. Right-click the song for shuffle, repeat and favorites.")
        } header: { Text("Good to know") }
    }

    @ViewBuilder private var sound: some View {
        Section {
            Toggle(isOn: $settings.appVolumes) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Volume for each app")
                    Text("Turn one app down without touching the rest, from the Sound tab.").font(.caption).foregroundColor(.secondary)
                }
            }
            .disabled(!AppVolumes.isSupported)
            .onChange(of: settings.appVolumes) { on in if on { apps.requestAccess() } }
            if !AppVolumes.isSupported {
                note("Needs macOS 14.4 or later.")
            } else if settings.appVolumes {
                LabeledContent("System Audio Recording") {
                    switch apps.access {
                    case .granted: Label("Allowed", systemImage: "checkmark.circle.fill").foregroundColor(.green)
                    case .denied: Button("Open Privacy Settings") { apps.openPrivacySettings() }
                    default: Button("Allow…") { apps.requestAccess() }
                    }
                }
                if !apps.gains.isEmpty {
                    HStack {
                        note("\(apps.gains.count) app\(apps.gains.count == 1 ? " is" : "s are") turned down.")
                        Spacer()
                        Button("Put All Back to 100%") { apps.resetAll() }
                    }
                }
            }
        } header: { Text("App volumes") } footer: {
            note("Apps left at 100% are never touched. For an app you turn down, Brim plays its sound through your speakers at the level you choose. The sound is never recorded, saved or sent, and if Brim quits every app plays at full volume again. While an app is turned down, macOS shows a purple recording dot in the menu bar.")
        }
        .onAppear { apps.recheckAccess() }
    }

    @ViewBuilder private var haptics: some View {
        Section {
            Picker("Strength", selection: $settings.hapticStrength) {
                ForEach(Settings.HapticStrength.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                note("Felt on the trackpad when the pointer reaches the notch and it opens.")
                Spacer()
                Button("Try It") { Haptic.preview() }
                    .disabled(settings.hapticStrength == .off)
            }
            Toggle("Tick for each day when swiping the calendar", isOn: $settings.hapticOnScroll)
                .disabled(settings.hapticStrength == .off)
            Toggle("Also pulse when a Pomodoro phase ends", isOn: $settings.hapticOnPomodoro)
                .disabled(settings.hapticStrength == .off)
        } header: { Text("Haptic feedback") }
    }

    @ViewBuilder private var pomodoro: some View {
        Section {
            Stepper("Focus: \(settings.focusMinutes) min", value: $settings.focusMinutes, in: 5...90, step: 5)
            Stepper("Short break: \(settings.shortBreakMinutes) min", value: $settings.shortBreakMinutes, in: 1...30)
            Stepper("Long break: \(settings.longBreakMinutes) min", value: $settings.longBreakMinutes, in: 5...60, step: 5)
            Stepper("Long break after \(settings.sessionsBeforeLongBreak) focus sessions",
                    value: $settings.sessionsBeforeLongBreak, in: 2...8)
        } header: { Text("Lengths") }
        Section {
            Toggle("Start the next phase automatically", isOn: $settings.autoStartNext)
            Toggle("Play a sound when a phase ends", isOn: $settings.pomodoroSound)
        } header: { Text("When a phase ends") }
    }

    @ViewBuilder private var clipboard: some View {
        Section {
            Picker("Keep", selection: $settings.clipboardLimit) {
                Text("20 items").tag(20)
                Text("40 items").tag(40)
                Text("100 items").tag(100)
            }
        } header: { Text("Clipboard history") } footer: {
            note("History stays in memory only and is never saved to disk. Passwords from password managers are skipped.")
        }
        Section {
            Toggle("Show the line for notes", isOn: $settings.showNotes)
        } header: { Text("Notes and pins") } footer: {
            note("Point at something you copied and press the pin to keep it. Notes and pins are saved on this Mac until you remove them.")
        }
    }

    @ViewBuilder private var faceUnlock: some View {
        Section {
            HStack {
                note("Unlock your Mac by looking at it. Your face never leaves this Mac. Off until you set it up.")
                Spacer()
                Button("Open Face Unlock…") { FaceSetupWindowController.shared.show() }
            }
        } header: { Text("Face unlock (beta)") }
    }

    @ViewBuilder private var updatesPage: some View {
        Section {
            HStack {
                Text(updateStatus).foregroundColor(.secondary)
                Spacer()
                if updates.availableVersion != nil {
                    Button("Install and Restart") { updates.install() }
                } else {
                    Button("Check Now") { updates.check() }
                        .disabled(updates.state == .checking || updates.state == .downloading || updates.state == .installing)
                }
            }
            Toggle("Check for updates automatically", isOn: $settings.autoCheckUpdates)
        } header: { Text("Updates") } footer: {
            note("Brim only installs updates signed with its own key.")
        }
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "Reset all settings?"
        alert.informativeText = "Every setting goes back to how it was when you installed Brim. Face unlock is not changed."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { settings.resetToDefaults() }
    }

    private var updateStatus: String {
        switch updates.state {
        case .idle: return "You have Brim \(updates.currentVersion)."
        case .checking: return "Checking…"
        case .upToDate: return "Brim \(updates.currentVersion) is the newest version."
        case .available(let v): return "Brim \(v) is available (you have \(updates.currentVersion))."
        case .downloading: return "Downloading the update…"
        case .installing: return "Installing…"
        case .failed(let m): return m
        }
    }
}

/// A picture to click, with a name and a line under it.
private struct ChoiceTile<Preview: View>: View {
    var title: String
    var detail: String
    var selected: Bool
    var height: CGFloat = 62
    var action: () -> Void
    @ViewBuilder var preview: Preview

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.62), Color(red: 0.62, green: 0.46, blue: 0.6)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    preview
                }
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize()
                    Text(detail).font(.system(size: 10)).foregroundColor(.secondary)
                        .lineLimit(1).fixedSize()
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.12) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One of the looks for a screen without a notch, hanging in a little menu bar.
private struct StyleChoice: View {
    var style: Settings.IslandStyle
    var selected: Bool
    var action: () -> Void

    var body: some View {
        ChoiceTile(title: style.rawValue, detail: style.detail, selected: selected, height: 46, action: action) {
            Rectangle().fill(Color.white.opacity(0.3)).frame(height: 13)
            switch style {
            case .halfPill: NotchShape(topRadius: 0, bottomRadius: 6).fill(Color.black).frame(width: 44, height: 13)
            case .pill: Capsule().fill(Color.black).frame(width: 40, height: 10).padding(.top, 1.5)
            case .notch: NotchShape(topRadius: 3, bottomRadius: 4).fill(Color.black).frame(width: 56, height: 13)
            case .indent: NotchShape(topRadius: 3, bottomRadius: 2).fill(Color.black).frame(width: 32, height: 5)
            case .hidden: Capsule().strokeBorder(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])).frame(width: 40, height: 10).padding(.top, 1.5)
            }
        }
    }
}

/// One of the two sizes, with a little picture of the open notch.
private struct SizeChoice: View {
    var size: Settings.PanelSize
    var selected: Bool
    var action: () -> Void

    /// The open panel's proportions at each size, scaled down.
    private var preview: CGSize {
        size == .small ? CGSize(width: 62, height: 18) : CGSize(width: 70, height: 20)
    }

    var body: some View {
        ChoiceTile(title: size.rawValue, detail: size.detail, selected: selected, action: action) {
            NotchShape(topRadius: 2, bottomRadius: 5)
                .fill(Color.black)
                .frame(width: preview.width, height: preview.height)
                .overlay(alignment: .top) {
                    // Hints of the cards inside.
                    HStack(spacing: 3) {
                        ForEach(0..<2, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 1.5).fill(Color.white.opacity(0.22))
                        }
                    }
                    .frame(height: preview.height - 10)
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                }
        }
    }
}

/// The Settings window (one, reused).
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private(set) var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Brim Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView())
            w.contentMinSize = NSSize(width: 680, height: 520)
            w.center()
            w.setFrameAutosaveName("BrimSettings")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Weather on or off, and the city it's for.
private struct WeatherSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var weather: Weather
    @StateObject private var typed = TypedText()

    var body: some View {
        Toggle(isOn: $settings.weather) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Weather")
                Text("The forecast for the day you're looking at, under the week.").font(.caption).foregroundColor(.secondary)
            }
        }
        if settings.weather {
            if let c = settings.weatherCity {
                HStack {
                    Text("City")
                    Spacer()
                    Text(c.full).foregroundColor(.secondary)
                    Button("Change") { settings.weatherCity = nil; weather.forgetSearch() }
                }
            } else {
                HStack {
                    TextField("City", text: $typed.text, prompt: Text("Type a city")).onSubmit { weather.search(typed.text) }
                    Button("Find") { weather.search(typed.text) }.disabled(weather.isSearching || typed.text.trimmingCharacters(in: .whitespaces).count < 2)
                }
                if weather.failed {
                    Text("Couldn't reach open-meteo.com. Check your internet and try again.").font(.caption).foregroundColor(.secondary)
                } else if let all = weather.found {
                    if all.isEmpty { Text("No city found with that name.").font(.caption).foregroundColor(.secondary) }
                    ForEach(all) { c in
                        Button { settings.weatherCity = c; typed.text = ""; weather.forgetSearch() } label: {
                            HStack { Text(c.name); Text(c.region).foregroundColor(.secondary); Spacer() }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Link("Weather data by Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!).font(.caption)
        }
    }
}

private final class TypedText: ObservableObject { @Published var text = "" }
